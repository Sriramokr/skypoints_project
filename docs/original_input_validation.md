# Original input validation

The supplied AUS.xlsx, USA(in).csv and IND.xlsx were processed in a fresh local SQLite database, together with the existing global and redemption examples. The reporting and feed date remains 2024-01-15 for comparison; it is not the actual delivery date.

| Metric | Reconstructed demo | Actual files + global example |
|---|---:|---:|
| Raw members | 14 | 14 |
| Valid staging versions | 12 | 13 |
| Current members | 12 | 13 |
| Australia | 3 | 3 |
| USA | 4 | 4 |
| India | 3 | 4 |
| Philippines | 1 | 1 |
| Canada | 1 | 1 |
| Redemption transactions | 2 | 2 |
| Python quality errors | 2 | 1 |
| Python quality warnings | 8 | 0 |

The original country files supply nine rows; eight are accepted. The remaining error is an invalid mandatory Australian enrollment date. Previously unreadable screenshot dates are now available in the actual Excel files. Missing optional DOB remains null. The source-specific ID policy is unchanged; a verified identity crosswalk is needed to link country-local identifiers.

Two compatibility fixes were made: mapping `Individual or Corporate` to `individual`, and exporting Excel typed dates in the source-specific format expected by Snowflake. The 11 existing and 3 new regression tests passed locally (14 passed). The original-file Snowflake run is still pending. The previous live Snowflake demo and synthetic migration test were on reconstructed inputs; do not combine their metrics with the original-file results.

Keep actual files and derived member-level exports private unless the data owner authorizes publication. Run locally with the files under ignored `data/private/` and a fresh database, e.g.:

```bash
python -m src.pipeline --member AUS=data/private/AUS.xlsx --member 'USA=data/private/USA(in).csv' --member IND=data/private/IND.xlsx --member GLOBAL=data/demo/global.psv --redemption data/demo/redemption.json --feed-date 2024-01-15 --as-of 2024-01-15 --db output/original/skypoints.sqlite --output output/original
```
