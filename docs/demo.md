# Execution and migration guide

## Local demonstration

From the repository root, install the dependencies and run:

```bash
python -m pytest tests/ -q
python -m src.pipeline --demo
```

The bundled demo yields 14 raw rows, 12 valid staging/current members and two redemption transactions. Check the current member and country CSV exports in `output/`. Re-running the same input should leave the row counts unchanged. The demo includes two invalid enrollment values and unreadable optional dates; the original-file results are documented separately.

The Python tests cover source parsing, member identity, age and staleness boundaries, repeat processing, late arrivals, conflicting versions, migration and original file compatibility. The local migration test can be run separately:

```bash
python -m pytest -q -k country_migration
```

## Snowflake demonstration

Follow the Snowflake execution sequence in the README to load the bundled data into `SKYPOINTS_DB.ETL`. The baseline test date is `2024-01-15`. The warehouse demo produced 12 current members and two flattened transactions. `REDEMPTION_WITH_PROFILE` joins those transactions to the current member profile. The sample contains 12,000 completed miles and 5,000 pending miles; pending transactions are not finalized redemptions.

## Country migration test

The test simulates a later global member profile changing country from USA to India while retaining its identity. A separate clone protects the baseline data. The included `sql/migration_validation.sql` processes the later batch and checks the result.

Use a fresh `MIGRATION_TEST` schema name for the following setup (the bundled script expects that name). If the schema already exists, use an isolated test database or arrange a fresh clone and adapt the qualified names; do not overwrite existing data unintentionally.

```sql
CREATE SCHEMA SKYPOINTS_DB.MIGRATION_TEST CLONE SKYPOINTS_DB.ETL;
```

Insert a synthetic update into the cloned raw member table, retaining the source `GLOBAL` and the original member identity. The following example creates the required test input from the baseline row:

```sql
INSERT INTO SKYPOINTS_DB.MIGRATION_TEST.RAW_MEMBERS
    (raw_id, source, source_file, row_number, feed_date, payload, original)
SELECT SHA2(raw_id || ':migration:2024-01-16', 256),
       source, 'synthetic_migration_20240116', 1,
       DATE '2024-01-16',
       OBJECT_INSERT(payload::OBJECT, 'country', 'IND', TRUE),
       OBJECT_CONSTRUCT('test_case', 'USA to IND', 'baseline_raw_id', raw_id)
FROM SKYPOINTS_DB.ETL.RAW_MEMBERS
WHERE source = 'GLOBAL'
  AND payload:member_id::STRING = '223457'
  AND feed_date = DATE '2024-01-15'
QUALIFY ROW_NUMBER() OVER (ORDER BY raw_id) = 1;
```

Run `sql/migration_validation.sql` in a single session. It uses `batch_date` and `as_of_date` of `2024-01-16`. The migration was verified with the following results:

| Check | Result |
|---|---:|
| Raw versions for test member | 2 |
| Staging versions for test member | 2 |
| USA country-table rows for test member | 0 |
| India country-table rows for test member | 1 |
| Latest country | IND |
| Latest feed date | 2024-01-16 |
| Total current members | 12 |
| Baseline country | USA |

The SQL setup example above documents how to construct the same test scenario; the exact example statement has not been independently re-executed. The recorded migration outcome is from the live test performed during the assessment.

## Original-input run

Use the original country files and the existing global/redemption examples in a fresh local database and in `SKYPOINTS_DB.ORIGINAL_TEST`. The original-input test used the same comparison date as the baseline. See [Original input validation](original_input_validation.md) for results and known validation differences.
