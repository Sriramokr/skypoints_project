-- Affected keys only: latest valid version across all prior feeds, not just today.
-- Serialize writer tasks; run validation after routing. DDL outside transaction.
CREATE OR REPLACE TEMP TABLE affected_keys AS
SELECT DISTINCT member_key FROM staging_members WHERE feed_date=TO_DATE($batch_date);
CREATE OR REPLACE TEMP TABLE latest_candidates AS
SELECT s.* FROM staging_members s JOIN affected_keys a USING(member_key)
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
DELETE FROM quality_issues WHERE issue='member_key:CONFLICTING_LATEST_VERSION' AND raw_id IN (SELECT raw_id FROM latest_candidates);
INSERT INTO quality_issues(raw_id,severity,issue)
SELECT l.raw_id,'ERROR','member_key:CONFLICTING_LATEST_VERSION' FROM latest_candidates l JOIN conflicts c USING(member_key);
DELETE FROM current_members WHERE member_key IN (SELECT member_key FROM affected_keys);
INSERT INTO current_members SELECT * FROM winners;
DELETE FROM table_india WHERE member_key IN (SELECT member_key FROM affected_keys);
DELETE FROM table_usa WHERE member_key IN (SELECT member_key FROM affected_keys);
DELETE FROM table_australia WHERE member_key IN (SELECT member_key FROM affected_keys);
DELETE FROM table_philippines WHERE member_key IN (SELECT member_key FROM affected_keys);
DELETE FROM table_canada WHERE member_key IN (SELECT member_key FROM affected_keys);
INSERT INTO table_india SELECT * FROM winners WHERE country='IND';
INSERT INTO table_usa SELECT * FROM winners WHERE country='USA';
INSERT INTO table_australia SELECT * FROM winners WHERE country='AUS';
INSERT INTO table_philippines SELECT * FROM winners WHERE country='PHL';
INSERT INTO table_canada SELECT * FROM winners WHERE country='CAN';
COMMIT;
-- Current age/staleness of untouched members changes over time. Prefer the following
-- live view for reporting, or schedule a separate snapshot refresh of physical tables.
CREATE OR REPLACE VIEW member_profile_live AS
SELECT m.* EXCLUDE(age,stale_member),
 DATEDIFF(year,dob,CURRENT_DATE())-IFF(TO_CHAR(CURRENT_DATE(),'MMDD')<TO_CHAR(dob,'MMDD'),1,0) age,
 DATEDIFF(day,flight,CURRENT_DATE())>90 stale_member FROM current_members m;
