# SkyPoints – Data Engineering Assessment

A data pipeline to process member profiles from multiple countries and mileage redemption transactions. The project uses Python for file ingestion and Snowflake SQL for data transformation and reporting.

## Tech Stack

Python, SQL, Snowflake, SQLite, Pytest

## Data Flow

```mermaid
flowchart LR
    A[Source files] --> B[Raw tables]
    B --> C[Staging]
    C --> D[Current members]
    D --> E[Country tables]
    C --> Q[Quality issues]
    J[Redemption JSON] --> R[Redemptions]
    R --> V[Redemptions with profile]
    D --> V
```

Refer to [Architecture and Design](docs/design.md) for the pipeline architecture, data flow and transformation logic.

## Implementation

- Read CSV, Excel, pipe-delimited and JSON files.
- Standardize columns, country codes and date formats.
- Calculate age and flag members whose last flight was more than 90 days ago.
- Keep the latest valid member record and update the country tables when a member moves.
- Flatten redemption transactions and join them with member profiles.
- Check mandatory fields, duplicate keys and unmatched transactions.

## Local Execution

Run the following commands to set up and execute the pipeline.

```bash
python -m pip install -r requirements.txt
python -m pytest tests/ -q
python -m src.pipeline --demo
```

CSV results and the SQLite database are saved in `output/`.

## Input Files

| Source | Format |
|---|---|
| Australia | XLSX |
| USA | CSV |
| India | XLSX |
| Global members | Pipe-delimited |
| Redemptions | JSON |

The bundled country samples were transcribed from spreadsheet previews. The original files were tested separately and are not committed to the repository. Place the original files in `data/private/` to reproduce that run.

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

January 15, 2024 is the test feed and reporting date, not the actual delivery date. Country-local IDs remain separate unless a trusted identity map links them. Use only data approved for processing and publication.

## Snowflake Execution

The pipeline was tested using `SKYPOINTS_DB` and `SKYPOINTS_WH`, with separate schemas for the demo (`ETL`), original data (`ORIGINAL_TEST`) and country migration (`MIGRATION_TEST`).

1. Select the database, warehouse and target schema.

2. Execute `sql/01_create_tables.sql` to create the tables.

3. Export the source files to JSONL:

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

   For the original dataset, use the original file paths under `data/private/` and a separate output directory.

4. Create the stage and JSON file format using the first two statements in `sql/00_bulk_load_example.sql`.

   - Upload `members.jsonl` to `members/`.
   - Upload `redemptions.jsonl` to `redemptions/`.
   - Execute the remaining COPY statements using only the selected batch's files.

5. Run the SQL scripts in the following order:

   - `sql/02_staging_load.sql`
   - `sql/03_country_load.sql`
   - `sql/04_json_flatten.sql`
   - `sql/05_data_validation.sql`

   Use the same session and set `batch_date` and `as_of_date` for the batch. Review the data quality and integrity checks.

6. Query the reporting views:

   - `member_profile_live`
   - `redemption_with_profile`

   The live profile view recalculates age and stale member status. Country tables retain the values from their last refresh.

## Test Results

Original country files and assessment examples were tested in Python and Snowflake on December 9, 2026.

| Metric | Python | Snowflake |
|---|---:|---:|
| Raw member records | 14 | 14 |
| Valid staging records | 13 | 13 |
| Current members | 13 | 13 |
| Rejected member records | 1 | 1 |
| Redemption transactions | 2 | 2 |
| Data quality errors | 1 | 1 |
| Data quality warnings | 0 | 2 |

All 14 Python tests passed. The Snowflake integrity checks returned zero duplicate members, duplicate transactions and unmatched redemptions.

The rejected record has an invalid enrollment date. Snowflake also recorded one DOB warning and one flight-date warning. Optional-field validation differs between the two implementations.

### Country Migration

A separate test moved a member from USA to India using a newer feed date. The USA row was removed, the India row was created and the total member count remained 12. The baseline data was unchanged.

## Project Structure

```text
skypoints_project/
├── src/            # Python pipeline
├── sql/            # Snowflake scripts
├── tests/          # Automated tests
├── data/demo/      # Sample inputs
├── docs/           # Design and test notes
├── requirements.txt
└── README.md
```

## Future Improvements

- Schedule batches and add monitoring.
- Process redemption updates incrementally.
- Align Python and Snowflake validation rules.
- Test performance with larger datasets.
- Confirm production identity and source delivery rules.

Production-scale performance has not been measured.
