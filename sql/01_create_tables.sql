-- Snowflake; run in an explicitly selected database/schema with a dedicated role.
-- Raw metadata must come from the delivery manifest; never substitute flight date.
CREATE TABLE IF NOT EXISTS raw_members (
    raw_id VARCHAR NOT NULL, source VARCHAR NOT NULL, source_file VARCHAR NOT NULL,
    row_number NUMBER NOT NULL, feed_date DATE NOT NULL, payload VARIANT NOT NULL, original VARIANT,
    ingested_at TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);
CREATE TABLE IF NOT EXISTS raw_redemptions (
    raw_id VARCHAR NOT NULL, payload VARIANT NOT NULL, ingested_at TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);
CREATE TABLE IF NOT EXISTS identity_map (source VARCHAR NOT NULL, member_id VARCHAR NOT NULL, member_key VARCHAR NOT NULL);
CREATE TABLE IF NOT EXISTS quality_issues (raw_id VARCHAR, severity VARCHAR, issue VARCHAR, detected_at TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP());
CREATE TABLE IF NOT EXISTS staging_members (
    raw_id VARCHAR NOT NULL, member_key VARCHAR NOT NULL, member_id VARCHAR(18) NOT NULL,
    name VARCHAR(255) NOT NULL, country VARCHAR(5) NOT NULL, enrollment DATE NOT NULL,
    flight DATE, dob DATE, tier VARCHAR(5), active VARCHAR(1), agent VARCHAR(255), state VARCHAR(5),
    postcode VARCHAR(5), individual VARCHAR, feed_date DATE NOT NULL, age NUMBER, stale_member BOOLEAN,
    fingerprint VARCHAR NOT NULL
);
CREATE TABLE IF NOT EXISTS current_members (
    member_key VARCHAR NOT NULL PRIMARY KEY, member_id VARCHAR(18) NOT NULL, name VARCHAR(255) NOT NULL,
    country VARCHAR(5) NOT NULL, enrollment DATE NOT NULL, flight DATE, dob DATE, tier VARCHAR(5),
    active VARCHAR(1), agent VARCHAR(255), state VARCHAR(5), postcode VARCHAR(5), individual VARCHAR,
    feed_date DATE NOT NULL, age NUMBER, stale_member BOOLEAN
);
CREATE TABLE IF NOT EXISTS table_india LIKE current_members;
CREATE TABLE IF NOT EXISTS table_usa LIKE current_members;
CREATE TABLE IF NOT EXISTS table_australia LIKE current_members;
CREATE TABLE IF NOT EXISTS table_philippines LIKE current_members;
CREATE TABLE IF NOT EXISTS table_canada LIKE current_members;
CREATE TABLE IF NOT EXISTS redemptions (
    member_key VARCHAR NOT NULL, txn_id VARCHAR NOT NULL, txn_date DATE NOT NULL, partner VARCHAR NOT NULL,
    miles_redeemed NUMBER(38,0) NOT NULL, status VARCHAR NOT NULL, feed_date DATE NOT NULL,
    PRIMARY KEY(member_key,txn_id)
);
-- Snowflake standard table primary keys are informational. Run assertions in 05.
