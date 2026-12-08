-- Run only in a new SQL file, with all statements in order.
USE WAREHOUSE SKYPOINTS_WH;
USE SCHEMA SKYPOINTS_DB.MIGRATION_TEST;

-- Input payload keys are canonicalized by src.ingestion.canonical, values preserved as strings.
-- Set batch dates explicitly from the source manifest. Run for one batch at a time.
SET batch_date = '2024-01-16';
SET as_of_date = '2024-01-16';
CREATE OR REPLACE TEMP TABLE parsed_batch AS
WITH base AS (
  SELECT raw_id,source,feed_date,
    NULLIF(TRIM(payload:member_id::STRING),'') member_id,
    NULLIF(TRIM(payload:name::STRING),'') name,
    UPPER(COALESCE(NULLIF(TRIM(payload:country::STRING),''),source)) country_raw,
    NULLIF(TRIM(payload:enrollment::STRING),'') e,
    NULLIF(TRIM(payload:flight::STRING),'') f,
    NULLIF(TRIM(payload:dob::STRING),'') d,
    NULLIF(TRIM(payload:tier::STRING),'') tier,
    NULLIF(TRIM(payload:active::STRING),'') active,
    NULLIF(TRIM(payload:agent::STRING),'') agent,
    NULLIF(TRIM(payload:state::STRING),'') state,
    NULLIF(TRIM(payload:postcode::STRING),'') postcode,
    NULLIF(TRIM(payload:individual::STRING),'') individual
  FROM SKYPOINTS_DB.MIGRATION_TEST.raw_members WHERE feed_date=TO_DATE($batch_date)
  QUALIFY ROW_NUMBER() OVER(PARTITION BY raw_id ORDER BY ingested_at DESC)=1
), dates AS (
  SELECT b.*,
    CASE country_raw WHEN 'AU' THEN 'AUS' WHEN 'AUSTRALIA' THEN 'AUS' WHEN 'US' THEN 'USA'
      WHEN 'IN' THEN 'IND' WHEN 'INDIA' THEN 'IND' WHEN 'PHIL' THEN 'PHL' WHEN 'CA' THEN 'CAN' ELSE country_raw END country,
    CASE source WHEN 'USA' THEN TRY_TO_DATE(LPAD(e,8,'0'),'MMDDYYYY') WHEN 'IND' THEN TRY_TO_DATE(e,'DD/MM/YYYY')
      WHEN 'AUS' THEN TRY_TO_DATE(e,'YYYY-MM-DD') WHEN 'GLOBAL' THEN TRY_TO_DATE(e,'YYYYMMDD') END enrollment,
    CASE source WHEN 'USA' THEN TRY_TO_DATE(LPAD(f,8,'0'),'MMDDYYYY') WHEN 'IND' THEN TRY_TO_DATE(f,'DD/MM/YYYY')
      WHEN 'AUS' THEN TRY_TO_DATE(f,'YYYY-MM-DD') WHEN 'GLOBAL' THEN TRY_TO_DATE(f,'YYYYMMDD') END flight_parsed,
    CASE source WHEN 'USA' THEN TRY_TO_DATE(LPAD(d,8,'0'),'MMDDYYYY') WHEN 'IND' THEN TRY_TO_DATE(d,'DD/MM/YYYY')
      WHEN 'AUS' THEN TRY_TO_DATE(d,'YYYY-MM-DD') WHEN 'GLOBAL' THEN TRY_TO_DATE(d,'MMDDYYYY') END dob_parsed
  FROM base b
), cleaned AS (
  SELECT t.*,COALESCE(i.member_key,IFF(t.source='GLOBAL',t.member_id,t.source||':'||t.member_id)) member_key,
    IFF(flight_parsed BETWEEN enrollment AND TO_DATE($as_of_date),flight_parsed,NULL) flight,
    IFF(dob_parsed<=LEAST(enrollment,TO_DATE($as_of_date)),dob_parsed,NULL) dob
  FROM dates t LEFT JOIN SKYPOINTS_DB.MIGRATION_TEST.identity_map i ON i.source=t.source AND i.member_id=t.member_id
)
SELECT *,ARRAY_CONSTRUCT_COMPACT(
  IFF(member_id IS NULL OR UPPER(member_id) IN ('NULL','NONE','N/A') OR LENGTH(member_id)>18,'member_id:INVALID',NULL),
  IFF(name IS NULL OR UPPER(name) IN ('NULL','NONE','N/A') OR LENGTH(name)>255,'name:INVALID',NULL),
  IFF(enrollment IS NULL OR enrollment>TO_DATE($as_of_date),'enrollment:INVALID',NULL),
  IFF(country NOT IN ('IND','USA','AUS','PHL','CAN') OR country IS NULL,'country:INVALID',NULL)) errors,
  ARRAY_CONSTRUCT_COMPACT(
  IFF(f IS NOT NULL AND UPPER(f) NOT IN ('NULL','NONE','N/A') AND flight IS NULL,'flight:INVALID',NULL),
  IFF(d IS NOT NULL AND UPPER(d) NOT IN ('NULL','NONE','N/A') AND dob IS NULL,'dob:INVALID',NULL),
  IFF(tier IS NOT NULL AND tier NOT IN ('PLT','GLD','SLV'),'tier:UNKNOWN_CODE',NULL),
  IFF(active IS NOT NULL AND active NOT IN ('A','I'),'active:UNKNOWN_CODE',NULL),
  IFF(LENGTH(agent)>255,'agent:TOO_LONG',NULL),IFF(LENGTH(state)>5,'state:TOO_LONG',NULL),
  IFF(LENGTH(postcode)>5 OR NOT REGEXP_LIKE(postcode,'[0-9]+'),'postcode:INVALID',NULL)) warnings
FROM cleaned;
BEGIN TRANSACTION;
DELETE FROM SKYPOINTS_DB.MIGRATION_TEST.quality_issues WHERE raw_id IN (SELECT raw_id FROM parsed_batch)
  AND issue NOT LIKE '%CONFLICTING_LATEST_VERSION';
INSERT INTO SKYPOINTS_DB.MIGRATION_TEST.quality_issues(raw_id,severity,issue)
SELECT p.raw_id,'ERROR',x.value::STRING FROM parsed_batch p,LATERAL FLATTEN(INPUT=>p.errors) x
UNION ALL
SELECT p.raw_id,'WARNING',x.value::STRING FROM parsed_batch p,LATERAL FLATTEN(INPUT=>p.warnings) x;
MERGE INTO SKYPOINTS_DB.MIGRATION_TEST.staging_members t USING (
  SELECT raw_id,member_key,member_id,name,country,enrollment,flight,dob,LEFT(tier,5) tier,
    IFF(active IN ('A','I'),active,NULL) active,IFF(LENGTH(agent)<=255,agent,NULL) agent,
    IFF(LENGTH(state)<=5,state,NULL) state,IFF(LENGTH(postcode)<=5,postcode,NULL) postcode,individual,feed_date,
    DATEDIFF(year,dob,TO_DATE($as_of_date)) - IFF(TO_CHAR(TO_DATE($as_of_date),'MMDD')<TO_CHAR(dob,'MMDD'),1,0) age,
    DATEDIFF(day,flight,TO_DATE($as_of_date))>90 stale_member,
    SHA2(TO_JSON(ARRAY_CONSTRUCT(member_key,member_id,name,country,enrollment,flight,dob,tier,active,agent,state,postcode,individual,feed_date)),256) fingerprint
  FROM parsed_batch WHERE ARRAY_SIZE(errors)=0
) s ON t.raw_id=s.raw_id
WHEN NOT MATCHED THEN INSERT (raw_id,member_key,member_id,name,country,enrollment,flight,dob,tier,active,agent,state,postcode,individual,feed_date,age,stale_member,fingerprint)
VALUES (s.raw_id,s.member_key,s.member_id,s.name,s.country,s.enrollment,s.flight,s.dob,s.tier,s.active,s.agent,s.state,s.postcode,s.individual,s.feed_date,s.age,s.stale_member,s.fingerprint);
COMMIT;

-- Affected keys only: latest valid version across all prior feeds, not just today.
-- Serialize writer tasks; run validation after routing. DDL outside transaction.
CREATE OR REPLACE TEMP TABLE affected_keys AS
SELECT DISTINCT member_key FROM SKYPOINTS_DB.MIGRATION_TEST.staging_members WHERE feed_date=TO_DATE($batch_date);
CREATE OR REPLACE TEMP TABLE latest_candidates AS
SELECT s.* FROM SKYPOINTS_DB.MIGRATION_TEST.staging_members s JOIN affected_keys a USING(member_key)
QUALIFY feed_date=MAX(feed_date) OVER(PARTITION BY member_key);
CREATE OR REPLACE TEMP TABLE conflicts AS
SELECT member_key FROM latest_candidates GROUP BY member_key HAVING COUNT(DISTINCT fingerprint)>1;
CREATE OR REPLACE TEMP TABLE winners AS
SELECT l.member_key,l.member_id,l.name,l.country,l.enrollment,l.flight,l.dob,l.tier,l.active,l.agent,l.state,l.postcode,l.individual,l.feed_date,
 DATEDIFF(year,l.dob,TO_DATE($as_of_date))-IFF(TO_CHAR(TO_DATE($as_of_date),'MMDD')<TO_CHAR(l.dob,'MMDD'),1,0) age,
 DATEDIFF(day,l.flight,TO_DATE($as_of_date))>90 stale_member
FROM latest_candidates l LEFT JOIN conflicts c ON c.member_key=l.member_key WHERE c.member_key IS NULL
QUALIFY ROW_NUMBER() OVER(PARTITION BY l.member_key ORDER BY l.raw_id)=1;
BEGIN TRANSACTION;
DELETE FROM SKYPOINTS_DB.MIGRATION_TEST.quality_issues WHERE issue='member_key:CONFLICTING_LATEST_VERSION' AND raw_id IN (SELECT raw_id FROM latest_candidates);
INSERT INTO SKYPOINTS_DB.MIGRATION_TEST.quality_issues(raw_id,severity,issue)
SELECT l.raw_id,'ERROR','member_key:CONFLICTING_LATEST_VERSION' FROM latest_candidates l JOIN conflicts c USING(member_key);
DELETE FROM SKYPOINTS_DB.MIGRATION_TEST.current_members WHERE member_key IN (SELECT member_key FROM affected_keys);
INSERT INTO SKYPOINTS_DB.MIGRATION_TEST.current_members SELECT * FROM winners;
DELETE FROM SKYPOINTS_DB.MIGRATION_TEST.table_india WHERE member_key IN (SELECT member_key FROM affected_keys);
DELETE FROM SKYPOINTS_DB.MIGRATION_TEST.table_usa WHERE member_key IN (SELECT member_key FROM affected_keys);
DELETE FROM SKYPOINTS_DB.MIGRATION_TEST.table_australia WHERE member_key IN (SELECT member_key FROM affected_keys);
DELETE FROM SKYPOINTS_DB.MIGRATION_TEST.table_philippines WHERE member_key IN (SELECT member_key FROM affected_keys);
DELETE FROM SKYPOINTS_DB.MIGRATION_TEST.table_canada WHERE member_key IN (SELECT member_key FROM affected_keys);
INSERT INTO SKYPOINTS_DB.MIGRATION_TEST.table_india SELECT * FROM winners WHERE country='IND';
INSERT INTO SKYPOINTS_DB.MIGRATION_TEST.table_usa SELECT * FROM winners WHERE country='USA';
INSERT INTO SKYPOINTS_DB.MIGRATION_TEST.table_australia SELECT * FROM winners WHERE country='AUS';
INSERT INTO SKYPOINTS_DB.MIGRATION_TEST.table_philippines SELECT * FROM winners WHERE country='PHL';
INSERT INTO SKYPOINTS_DB.MIGRATION_TEST.table_canada SELECT * FROM winners WHERE country='CAN';
COMMIT;
-- Current age/staleness of untouched members changes over time. Prefer the following
-- live view for reporting, or schedule a separate snapshot refresh of physical tables.
CREATE OR REPLACE VIEW SKYPOINTS_DB.MIGRATION_TEST.member_profile_live AS
SELECT m.* EXCLUDE(age,stale_member),
 DATEDIFF(year,dob,CURRENT_DATE())-IFF(TO_CHAR(CURRENT_DATE(),'MMDD')<TO_CHAR(dob,'MMDD'),1,0) age,
 DATEDIFF(day,flight,CURRENT_DATE())>90 stale_member FROM SKYPOINTS_DB.MIGRATION_TEST.current_members m;

-- Check migration and original baseline.
SELECT
  (SELECT COUNT(*) FROM SKYPOINTS_DB.MIGRATION_TEST.RAW_MEMBERS WHERE payload:member_id::STRING='223457') AS RAW_VERSIONS,
  (SELECT COUNT(*) FROM SKYPOINTS_DB.MIGRATION_TEST.STAGING_MEMBERS WHERE member_key='223457') AS STAGING_VERSIONS,
  (SELECT COUNT(*) FROM SKYPOINTS_DB.MIGRATION_TEST.TABLE_USA WHERE member_key='223457') AS USA_COUNT,
  (SELECT COUNT(*) FROM SKYPOINTS_DB.MIGRATION_TEST.TABLE_INDIA WHERE member_key='223457') AS INDIA_COUNT,
  (SELECT MAX(country) FROM SKYPOINTS_DB.MIGRATION_TEST.CURRENT_MEMBERS WHERE member_key='223457') AS LATEST_COUNTRY,
  (SELECT MAX(feed_date) FROM SKYPOINTS_DB.MIGRATION_TEST.CURRENT_MEMBERS WHERE member_key='223457') AS LATEST_FEED_DATE,
  (SELECT COUNT(*) FROM SKYPOINTS_DB.MIGRATION_TEST.CURRENT_MEMBERS) AS TOTAL_CURRENT_MEMBERS,
  (SELECT MAX(country) FROM SKYPOINTS_DB.ETL.CURRENT_MEMBERS WHERE member_key='223457') AS ORIGINAL_COUNTRY;
