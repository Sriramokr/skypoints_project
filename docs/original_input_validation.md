# Original input validation

The original `AUS.xlsx`, `USA(in).csv` and `IND.xlsx` files were processed with the global and redemption examples in a separate local SQLite database and in Snowflake's `SKYPOINTS_DB.ORIGINAL_TEST` schema. Both runs used January 15, 2024 as the comparison feed and reporting date; it is not the actual file delivery date.

## Results

| Metric | Reconstructed demo (Python) | Original files + examples (Python) | Original files + examples (Snowflake) |
|---|---:|---:|---:|
| Raw member records | 14 | 14 | 14 |
| Valid staging records | 12 | 13 | 13 |
| Current members | 12 | 13 | 13 |
| Australia | 3 | 3 | 3 |
| USA | 4 | 4 | 4 |
| India | 3 | 4 | 4 |
| Philippines | 1 | 1 | 1 |
| Canada | 1 | 1 | 1* |
| Redemption transactions | 2 | 2 | 2 |
| Quality errors | 2 | 1 | 1 |
| Quality warnings | 8 | 0 | 2 |

*The Canada cell in the Snowflake country result was obscured; one is the expected value, consistent with the current-member total and the other visible country counts.

The original country files contain nine records, of which eight are accepted. The remaining record has an invalid mandatory Australian enrollment date (`2021-13-13`). Dates that were unreadable in the initial previews are available in the original files. A missing optional DOB remains null. Country-local identity keys are unchanged.

Snowflake reported one `enrollment:INVALID` error, one `dob:INVALID` warning and one `flight:INVALID` warning. Python reported one error and no warnings. This difference reflects nonidentical validation behavior; the implementations have matching aggregate member and transaction counts but full validation parity has not been established.

## Compatibility changes

- Map the Indian `Individual or Corporate` header to the canonical `individual` field.
- Export typed Excel dates using the source-specific format expected by the Snowflake parser.
- Add three regression tests to the existing 11-test suite.

The complete suite passed in Codespaces (14 tests, 0.15 seconds). The original-input Snowflake run produced zero duplicate current members, zero duplicate transaction keys and zero unmatched redemption transactions.

## Reproduction

The original files belong under the ignored `data/private/` directory. From the repository root:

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

For Snowflake, use the same input paths with `src.export_landing`, upload the output JSONL files into a separate stage under `ORIGINAL_TEST`, then follow the warehouse execution sequence in the README. Only authorized data should be transferred to or retained in a cloud account.
