# SkyPoints | Data engineering assessment

A batch-oriented member-profile and mileage-redemption pipeline for a global airline loyalty program. This repository provides a runnable Python/SQLite reference implementation and a Snowflake SQL deployment blueprint. The reference implementation is for local verification, not a claim of billion-row performance.

## Local Execution and Testing

Python 3.10+ is required to execute the local ETL pipeline and automated tests. The bundled demonstration dataset allows execution without external services or Snowflake credentials. Run the following commands from the repository root:

```bash
python -m venv .venv
# Windows PowerShell: .venv\Scripts\Activate.ps1
# macOS/Linux: source .venv/bin/activate
python -m pip install -r requirements.txt
python -m pytest -q
python -m src.pipeline --demo
```

The demo uses `2024-01-15` for feed/as-of dates (chosen to match the example redemption feed), not the actual unknown delivery date. Inspect `output/` for CSV exports and a SQLite database. To replay, rerun the command; totals remain unchanged. Use a fresh database for an unrelated demo or changes to the identity policy.

### Original input files

The supplied materials were screenshots, not the binary XLSX/CSV files. `data/demo/AUS.csv`, `USA.csv` and `IND.csv` are **reconstructions** of visible cells; hashes represent unreadable cells. Do not interpret them as literal original values. `global.psv` and `redemption.json` reproduce the assessment examples. Do not publish employer-provided data without permission; replace these demo inputs with fabricated examples if required by confidentiality terms.

When originals are available, put them under ignored `data/private/`, verify exact headers/date formats, and run (replace dates with actual delivery and reporting dates):

```bash
python -m src.pipeline --member AUS=data/private/AUS.xlsx --member USA=data/private/USA.csv --member IND=data/private/IND.csv --feed-date 2024-01-15 --as-of 2024-01-15 --db output/original.sqlite --output output/original
```

Optional `--member GLOBAL=path.psv`, `--redemption path.json` (or JSONL) and `--identity-map mapping.csv` can be added. Mapping CSV fields: `source,member_id,member_key`. Use a reliable master identity crosswalk; never infer identity from matching names. A new mapping version requires deliberate historical reprocessing into a fresh database.

## Verified demo results

| Metric | Count |
|---|---:|
| Raw member records | 14 |
| Valid staging versions | 12 |
| Current members | 12 |
| Australia | 3 |
| USA | 4 |
| India | 3 |
| Philippines | 1 |
| Canada | 1 |
| Flattened transactions | 2 |
| Quality issues | 10 (2 errors, 8 warnings) |

The total includes five global sample records plus nine country sample records. Two rows fail mandatory enrollment date validation. The original data may give different totals. The tests exercise cross-country migration with an explicitly shared identity, late delivery, conflicting versions, replay, date parsing, age and stale boundaries. See `docs/design.md` and `docs/demo.md`.

## Snowflake deployment (requires a Snowflake account)

1. Select the intended database/schema and warehouse. Execute `sql/01_create_tables.sql`.
2. Export canonical raw envelopes locally:

```bash
python -m src.export_landing --feed-date 2024-01-15 --member AUS=data/demo/AUS.csv --member USA=data/demo/USA.csv --member IND=data/demo/IND.csv --member GLOBAL=data/demo/global.psv --redemption data/demo/redemption.json
```

3. Configure a stage/file format; upload generated JSONL to the separate members and redemptions stage paths, then execute the COPY statements in `sql/00_bulk_load_example.sql`. Supply an actual manifest date for each batch. If a load fails, investigate and retain the rejected file. Check uniqueness in the identity crosswalk before continuing.
4. Execute `02_staging_load.sql` through `05_data_validation.sql` in numerical order within the same session (session variables set in 02). For subsequent batches, repeat load and transformations with updated variables. Use a single authorized writer. Review all quality errors and the zero-row assertions; do not mark a batch complete until the checks pass.
5. Query `redemption_with_profile` and `member_profile_live` for demonstration. The physical country tables reflect their last materialized age/stale values; the live view recalculates them daily.

## Live Snowflake Validation

Successfully tested the ETL pipeline in a live Snowflake trial environment on December 9, 2026.

| Validation | Result |
|---|---|
| Snowflake tables created | 12 |
| Raw member records | 14 |
| Valid staging records | 12 |
| Current members | 12 |
| Flattened redemption transactions | 2 |
| Duplicate member keys | 0 |
| Data quality errors | 2 |
| Data quality warnings | 9 |
| Member profile and redemption join | Passed |
| Latest-record-wins migration | Passed |
| Migration consistency validation | Passed |

### Country Migration Test

A newer member record was introduced in an isolated test schema to simulate migration from USA to India.

- Old country record removed successfully.
- Latest country record retained successfully.
- Total current members remained unchanged at 12.
- Original ETL member country remained unchanged.

### Data Quality Observations

Snowflake detected 2 invalid enrollment dates, 5 invalid DOB warnings and 4 flight-date warnings. The additional warning compared with Python relates to different handling of an invalid enrollment date.

### Verification Boundary

Live Snowflake testing has been completed using both reconstructed demo datasets and the original source files. Full SQL/Python validation parity, production orchestration, identity governance, incremental redemption processing and billion-record performance testing remain pending.

## Repository map

- `src/`: ingestion, validation, transformation, CLI and Snowflake landing export.
- `sql/`: warehouse DDL, loading, transformation, JSON flattening and checks.
- `tests/`: repeatable local automated tests.
- `data/demo/`: screenshot transcriptions and assessment examples.
- `docs/`: assumptions, architecture, demo and AI-use notes.

## Submission

Review and run everything yourself. Do not claim the SQL was deployed or the actual source files were processed unless you do so. Use real incremental commits while reviewing/adjusting the solution; no fabricated commit history. Create a public repository only after confirming sample-data publication is allowed. Submit the actual repository URL to the recruiter.

## Final Original Dataset Validation

Successfully tested the original source files using Python and live Snowflake on December 9, 2026.

| Validation | Result |
|---|---|
| Automated tests | 14/14 passed |
| Raw member records | 14 |
| Valid staging records | 13 |
| Current members | 13 |
| Rejected records | 1 |
| Redemption transactions | 2 |
| Data quality errors | 1 |
| Data quality warnings | 2 |
| Duplicate members | 0 |
| Duplicate transactions | 0 |
| Unmatched redemptions | 0 |
| Country migration test | Passed |

### Data Quality Findings

One invalid enrollment date resulted in record rejection.
Snowflake reported two additional warnings compared
with Python.

### Migration Test Reproduction

1. Complete the baseline ETL demo.
2. Clone ETL into MIGRATION_TEST.
3. Insert a synthetic newer version of member 223457
   with country IND, feed date 2024-01-16 and a
   distinct raw identifier.
4. Execute sql/migration_validation.sql.
5. Verify USA count is 0, India count is 1 for
   this member, and total current members remain 12.

### Testing Scope

Original country files were processed alongside
the global sample records and sample redemption feed
in a separate ORIGINAL_TEST schema.

Production-scale performance has not been tested.
Original source files are excluded from the repository.
