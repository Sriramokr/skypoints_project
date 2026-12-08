-- Input payload keys are canonicalized by src.ingestion.canonical, values preserved as strings.
-- Set batch dates explicitly from the source manifest. Run for one batch at a time.
SET batch_date = '2024-01-15';
SET as_of_date = '2024-01-15';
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
  FROM raw_members WHERE feed_date=TO_DATE($batch_date)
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
  FROM dates t LEFT JOIN identity_map i ON i.source=t.source AND i.member_id=t.member_id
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
DELETE FROM quality_issues WHERE raw_id IN (SELECT raw_id FROM parsed_batch)
  AND issue NOT LIKE '%CONFLICTING_LATEST_VERSION';
INSERT INTO quality_issues(raw_id,severity,issue)
SELECT p.raw_id,'ERROR',x.value::STRING FROM parsed_batch p,LATERAL FLATTEN(INPUT=>p.errors) x
UNION ALL
SELECT p.raw_id,'WARNING',x.value::STRING FROM parsed_batch p,LATERAL FLATTEN(INPUT=>p.warnings) x;
MERGE INTO staging_members t USING (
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
