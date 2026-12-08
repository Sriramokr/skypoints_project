# SkyPoints | Airline Loyalty Data Pipeline

SkyPoints is a batch ETL pipeline for processing airline loyalty member profiles and mileage-redemption transactions across Australia, the USA, India, the Philippines and Canada. It standardizes country-specific feeds, validates records, maintains the latest member profile and routes members to the appropriate country tables.

The project includes a Python/SQLite implementation for local testing and a Snowflake SQL implementation for warehouse processing. Both were tested with the assessment inputs.

## Architecture

```mermaid
flowchart LR
    A[Member feeds] --> B[Raw landing]
    B --> C[Validated staging]
    C --> D[Current members]
    D --> E[Country tables]
    C --> Q[Data quality issues]
    R[Redemption JSON] --> F[Flattened transactions]
    F --> G[Redemptions with member profile]
    D --> G
```

See [Architecture and design](docs/design.md) for source contracts, identity resolution, batch processing and the proposed production architecture.

## Local execution

Requirements: Python 3.10 or later. The bundled demonstration data can be processed without a Snowflake account.

```bash
python -m venv .venv
# Linux/macOS: source .venv/bin/activate
# Windows PowerShell: .venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
python -m pytest tests/ -q
python -m src.pipeline --demo
```

The pipeline writes CSV outputs and a SQLite database to `output/`. Re-running the same demo does not increase the member or transaction counts. A separate database should be used for a different input dataset or identity mapping.

## Source data

| Source | Original format | Date convention used |
|---|---|---|
| Australia | XLSX | YYYY-MM-DD |
| USA | CSV | MMDDYYYY (leading month zero may be omitted) |
| India | XLSX | DD/MM/YYYY |
| Global example | Pipe-delimited | YYYYMMDD; DOB: MMDDYYYY |
| Redemption example | JSON | Transaction and feed dates from the example |

The bundled country fixtures in `data/demo/` were reconstructed from the initial spreadsheet previews. Unreadable dates are represented by hashes in those fixtures only. The original country files were subsequently obtained and tested separately. The global and redemption fixtures come from the assessment examples.

The original files and derived member-level exports are excluded from version control. The `data/private/` and `output/` directories are ignored by Git. Assessment data is subject to the data owner's publication and processing permissions.

### Run with original files

Place `AUS.xlsx`, `USA(in).csv` and `IND.xlsx` under `data/private/`. Use a fresh output database for the first run. The following Bash command reproduces the original-input test using the global and redemption examples as well:

```bash
python -m src.pipeline \
  --member AUS=data/private/AUS.xlsx \
  --member 'USA=data/private/USA(in).csv' \
  --member IND=data/private/IND.xlsx \
  --member GLOBAL=data/demo/global.psv \
  --redemption data/demo/redemption.json \
  --feed-date 2024-01-15 --as-of 2024-01-15 \
  --db output/original/skypoints.sqlite --output output/original
```

The test uses January 15, 2024 as its feed and reporting date to align with the assessment example. In production, feed dates must come from the delivery manifest.

An optional `--identity-map mapping.csv` accepts `source,member_id,member_key` columns for trusted cross-source identity mapping. Country-local IDs are kept separate unless a trusted mapping establishes a shared identity.

## Snowflake execution

1. Create or select a database, schema and warehouse. The assessment uses `SKYPOINTS_DB`, `SKYPOINTS_WH` and separate schemas `ETL` (demo), `ORIGINAL_TEST` (original inputs) and `MIGRATION_TEST` (migration scenario).
2. Execute `sql/01_create_tables.sql` in the selected schema.
3. Export the source data into canonical JSONL. For the bundled demo:

```bash
python -m src.export_landing \
  --feed-date 2024-01-15 \
  --member AUS=data/demo/AUS.csv \
  --member USA=data/demo/USA.csv \
  --member IND=data/demo/IND.csv \
  --member GLOBAL=data/demo/global.psv \
  --redemption data/demo/redemption.json \
  --output output/landing
```

   For the original-input run, substitute the three paths under `data/private/` from the local execution command. Export into a separate directory to avoid mixing batches.
4. Create the stage and JSON file format using the first two statements in `sql/00_bulk_load_example.sql`. Upload `members.jsonl` to `members/` and `redemptions.jsonl` to `redemptions/` in the named stage. Execute the remaining COPY statements after upload. Use only the selected batch's files.
5. Execute `sql/02_staging_load.sql`, `sql/03_country_load.sql`, `sql/04_json_flatten.sql` and `sql/05_data_validation.sql` in order, in the same session. Set `batch_date` and `as_of_date` to the relevant test or manifest date. Review quality findings and integrity assertions.
6. Query `member_profile_live` and `redemption_with_profile` for reporting. The live profile view recalculates age and stale-member status; physical country tables retain the values from their last refresh.

## Validation results

Execution and verification completed on December 9, 2026. The original-input run includes nine rows from the original country files, five global example rows and the sample redemption feed.

| Metric | Demo (Python) | Original inputs (Python) | Original inputs (Snowflake) |
|---|---:|---:|---:|
| Raw member records | 14 | 14 | 14 |
| Valid staging records | 12 | 13 | 13 |
| Current members | 12 | 13 | 13 |
| Rejected member records | 2 | 1 | 1 |
| Australia | 3 | 3 | 3 |
| USA | 4 | 4 | 4 |
| India | 3 | 4 | 4 |
| Philippines | 1 | 1 | 1 |
| Canada | 1 | 1 | 1* |
| Redemption transactions | 2 | 2 | 2 |
| Data quality errors | 2 | 1 | 1 |
| Data quality warnings | 8 | 0 | 2 |

*Canada's Snowflake count is consistent with the expected distribution and total; the individual cell was obscured in the captured result. The other country counts and the current-member total were visible.

The original data contains one invalid mandatory enrollment date. That record is rejected. Snowflake also logs DOB and flight-date warnings; Python and Snowflake do not have identical optional-field validation behavior. The reconstructed demo has additional unreadable dates; it is a separate test dataset. The Snowflake demo returned 12 current members, two transactions and 11 quality findings (two errors and nine warnings).

### Automated tests and integrity checks

- Python: 14 tests passed in GitHub Codespaces, including three regression tests for original-file compatibility.
- Snowflake original-input run: zero duplicate current members, zero duplicate redemption transactions and zero unmatched redemptions.
- Snowflake migration scenario: the latest valid profile moved from USA to India; the old country row was removed and the total current-member count remained 12. The baseline schema was unchanged.

See [Original input validation](docs/original_input_validation.md) and [Execution and migration guide](docs/demo.md) for further details.

## Repository structure

| Path | Purpose |
|---|---|
| `src/` | File ingestion, normalization, ETL and landing export |
| `sql/` | Warehouse DDL, loading, transformations and validation |
| `tests/` | Automated tests for business rules and file formats |
| `data/demo/` | Demonstration fixtures |
| `docs/` | Architecture, execution notes, test results and AI usage |

## Scope and limitations

The implementation has been tested on the assessment-sized datasets in Python and a live Snowflake trial environment. The design for billion-record workloads is a proposal, not a measured performance result. Production orchestration, load testing, identity crosswalk governance, incremental redemption processing and full Python/Snowflake validation parity remain future work. Date-format and identity assumptions require confirmation against production source contracts.

AI assistance was used during development and testing; details are recorded in [AI usage](docs/ai_usage.md).
