-- Reference full-history redemption transformation; production should limit to affected transaction keys.
CREATE OR REPLACE TEMP TABLE parsed_redemptions AS
SELECT r.raw_id, TRIM(r.payload:member_id::STRING) member_key,
 TRY_TO_DATE(r.payload:feed_date::STRING,'YYYYMMDD') feed_date,
 TRIM(f.value:txn_id::STRING) txn_id, TRY_TO_DATE(f.value:txn_date::STRING,'YYYYMMDD') txn_date,
 TRIM(f.value:partner::STRING) partner, TRY_TO_NUMBER(f.value:miles_redeemed::STRING) miles_redeemed,
 f.value:status::STRING status,
 REGEXP_LIKE(f.value:miles_redeemed::STRING,'[0-9]+') miles_valid
FROM raw_redemptions r,LATERAL FLATTEN(INPUT=>r.payload:redemptions,OUTER=>TRUE) f;
CREATE OR REPLACE TEMP TABLE valid_redemptions AS
SELECT *, SHA2(TO_JSON(ARRAY_CONSTRUCT(txn_date,partner,miles_redeemed,status)),256) fingerprint
FROM parsed_redemptions WHERE NULLIF(member_key,'') IS NOT NULL AND NULLIF(txn_id,'') IS NOT NULL
 AND NULLIF(partner,'') IS NOT NULL AND txn_date<=feed_date AND feed_date<=TO_DATE($as_of_date)
 AND miles_valid AND miles_redeemed>=0 AND status IN ('COMPLETED','PENDING','CANCELLED','FAILED');
CREATE OR REPLACE TEMP TABLE latest_redemptions AS
SELECT * FROM valid_redemptions QUALIFY feed_date=MAX(feed_date) OVER(PARTITION BY member_key,txn_id);
CREATE OR REPLACE TEMP TABLE redemption_conflicts AS
SELECT member_key,txn_id FROM latest_redemptions GROUP BY member_key,txn_id HAVING COUNT(DISTINCT fingerprint)>1;
BEGIN TRANSACTION;
DELETE FROM quality_issues WHERE issue LIKE 'redemption:%';
INSERT INTO quality_issues(raw_id,severity,issue)
SELECT DISTINCT p.raw_id,'ERROR','redemption:INVALID_TRANSACTION' FROM parsed_redemptions p
WHERE NOT COALESCE(NULLIF(member_key,'') IS NOT NULL AND NULLIF(txn_id,'') IS NOT NULL
 AND NULLIF(partner,'') IS NOT NULL AND txn_date<=feed_date AND feed_date<=TO_DATE($as_of_date)
 AND miles_valid AND miles_redeemed>=0 AND status IN ('COMPLETED','PENDING','CANCELLED','FAILED'),FALSE);
INSERT INTO quality_issues(raw_id,severity,issue)
SELECT DISTINCT l.raw_id,'ERROR','redemption:CONFLICTING_LATEST_VERSION' FROM latest_redemptions l JOIN redemption_conflicts c USING(member_key,txn_id);
DELETE FROM redemptions;
INSERT INTO redemptions
SELECT l.member_key,l.txn_id,l.txn_date,l.partner,l.miles_redeemed,l.status,l.feed_date FROM latest_redemptions l
LEFT JOIN redemption_conflicts c ON c.member_key=l.member_key AND c.txn_id=l.txn_id WHERE c.member_key IS NULL
QUALIFY ROW_NUMBER() OVER(PARTITION BY l.member_key,l.txn_id ORDER BY l.raw_id)=1;
INSERT INTO quality_issues(raw_id,severity,issue)
SELECT SHA2(r.member_key||'|'||r.txn_id,256),'WARNING','redemption:UNMATCHED_MEMBER' FROM redemptions r
LEFT JOIN current_members m ON r.member_key=m.member_key WHERE m.member_key IS NULL;
COMMIT;
CREATE OR REPLACE VIEW redemption_with_profile AS
SELECT r.*,m.name,m.country,m.tier FROM redemptions r LEFT JOIN current_members m ON r.member_key=m.member_key;
