-- Create objects after 01_create_tables.sql; use a named external stage in production.
CREATE STAGE IF NOT EXISTS skypoints_landing;
CREATE FILE FORMAT IF NOT EXISTS skypoints_json TYPE=JSON;
-- Run PUT commands using SnowSQL/Snowflake CLI, not the browser worksheet.
-- PUT file://<absolute-path>/members.jsonl @skypoints_landing/members/ AUTO_COMPRESS=TRUE;
-- PUT file://<absolute-path>/redemptions.jsonl @skypoints_landing/redemptions/ AUTO_COMPRESS=TRUE;
COPY INTO raw_members(raw_id,source,source_file,row_number,feed_date,payload,original)
FROM (SELECT $1:raw_id::STRING,$1:source::STRING,$1:source_file::STRING,$1:row_number::NUMBER,
      $1:feed_date::DATE,$1:payload,$1:original FROM @skypoints_landing/members/)
FILE_FORMAT=(FORMAT_NAME='SKYPOINTS_JSON') ON_ERROR=ABORT_STATEMENT;
COPY INTO raw_redemptions(raw_id,payload)
FROM (SELECT $1:raw_id::STRING,$1:payload FROM @skypoints_landing/redemptions/)
FILE_FORMAT=(FORMAT_NAME='SKYPOINTS_JSON') ON_ERROR=ABORT_STATEMENT;
