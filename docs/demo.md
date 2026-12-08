# Interview demonstration

1. Explain why the raw layer preserves original fields and delivery metadata.
2. Run `python -m pytest -q` and explain tests for exact 90-day boundary, birthday, invalid dates, cross-country movement and late arrival.
3. Run `python -m src.pipeline --demo` and inspect `output/current_members.csv` and each country table. Explain why repeated local IDs are not merged without evidence.
4. Open `output/quality_issues.csv`: invalid Australian enrollment and unreadable Indian enrollment are errors; unreadable optional dates are warnings. Actual spreadsheet values must be checked.
5. Open `output/redemptions.csv`; two transactions for Elena are flattened (12,000 completed miles, 5,000 pending miles). Only completed should be counted as finalized redemptions.
6. Rerun the demo to show idempotent raw/member/redemption counts. Use `python -m pytest -q -k country_migration` to show the synthetic migration scenario, including late and conflicting versions.
7. Walk through the Snowflake scripts, explain transaction boundaries, and identify the production scale gaps rather than presenting SQLite as a production warehouse.

# Suggested genuine commit sequence

The project was generated as a working draft; there is no existing Git history. As you review and modify it, make real commits reflecting work done. Examples: `docs: confirm source contracts and identity decisions`, `feat: adapt original source headers`, `test: validate actual source dates and migrations`, `feat: verify Snowflake staging and routing`, `docs: record verified demo results`. Do not manufacture or backdate commits.
