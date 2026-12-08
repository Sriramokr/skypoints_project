# Architecture and design decisions

```mermaid
flowchart TD
  A[Country feeds CSV / XLSX / pipe] --> B[Immutable landing + source manifest]
  J[Partner JSON feed] --> B
  B --> S[Typed staging + quality checks]
  S --> Q[Quarantine and warnings]
  S --> M[Global identity + latest valid record]
  M --> C[Canonical current members]
  C --> T[Physical country tables]
  B --> R[Flatten redemption events]
  R --> V[Latest transaction versions]
  V --> F[Member redemption join]
  C --> F
```

## Data contracts and assumptions

| Concern | Resolution / open question |
|---|---|
| Global member ID vs name marked key | The assessment dictionary marks Member Name as key, but names are not unique or stable. A global member ID is the preferred key. The production key contract remains a source-owner decision. |
| Repeated country-local IDs | IDs 1–3 appear in multiple source feeds with different names. Use source-scoped IDs unless a trusted identity map proves equivalence. Matching local IDs alone does not establish a shared identity. |
| Country routing | Use explicit country if provided; otherwise infer from the country feed. Normalize AU→AUS, PHIL→PHL, and other aliases. Unsupported or missing countries are quarantined until provisioned. |
| Dates | Global enrollment/flight use YYYYMMDD; global DOB assumed MMDDYYYY (03051985 interpreted March 5, 1985). AUS ISO dates; USA compact MMDDYYYY with leading month zero removed; IND DD/MM/YYYY. Ambiguous date conventions remain subject to the production source contract. USA 1052022 is treated as Jan 5; Oct 5 would also be possible under a different source convention. |
| Postcode | Optional; absent from example header/detail despite dictionary. Header-driven mapping supports it when supplied; store text to retain leading zeros. |
| Individual | India-specific field preserved without equating I/C to active status. |
| Hidden cells | The initial spreadsheet previews contained hidden dates. Demo fixtures preserve these as unreadable placeholders; the original files were later processed separately. |
| Source timestamps | Source examples lack update timestamps. Use manifest feed date as provisional version ordering, never enrollment or flight date. Obtain real event timestamp/sequence for intra-day ordering. |
| Conflicts | Exact duplicate versions collapse. Different payloads for same identity and latest date are quarantined, and ambiguous current records withheld. A subsequent newer valid version can restore membership. |
| Nulls | Mandatory member ID, name and enrollment date must be valid. Country is additionally mandatory for routing. Optional invalid dates become NULL with warning. A missing flight has unknown staleness, not false. |
| Age | Completed years, calculated at as-of date; leap-day birthdays use March 1 in non-leap years. |
| Stale member | Strictly more than 90 calendar days since last flight. Exactly 90 is false. |
| Redemption keys | Assume txn_id unique per globally identified member. Validate against partner transaction contract; include partner namespace if required. Join through global member key and retain unmatched transactions. |
| Bad newer records | Only valid staged records participate in latest-wins; a rejected newer record does not erase the last known valid state. |

## File naming and delivery

Proposed convention: `members_<country>_YYYYMMDD_HHMMSS.<csv|xlsx|psv>` and `redemptions_<partner>_YYYYMMDD_HHMMSS.jsonl.gz`. Delivery manifest includes feed date, event timestamp or monotonic sequence, source, file checksum, record count, schema version and object path. Store raw data in encrypted object storage, partitioned by source and delivery date, immutable according to retention policy. The demo filenames omit delivery date; CLI provides it. Header and date compatibility were tested on the original country files. Production delivery and schema contracts still require confirmation.

## Production at billions of rows/day

At 1 billion records per day the average arrival rate is about 11,574 records/sec, before peak factors; actual byte volume depends on measured record size. Use object-storage landing, compressed parallel files, and Snowflake COPY or Snowpipe with manifest-based idempotency. Avoid single-file bottlenecks, row-by-row inserts and Excel as the production format. Normalize source-specific schemas in parallel before landing, preferably with distributed compute or warehouse SQL. Preserve raw lineage and deterministic version fingerprints. Use affected-key joins against historical versions, or maintain an indexed/clustered current-state lookup plus latest version metadata, so the entire history is not rescanned for every batch. For a migration, atomically delete the previous country membership and insert the latest in the new country table; serialize or partition writes to prevent races. Use a single canonical table and per-country views where physical separation is not mandatory; here physical tables meet the assessment. Add new countries through controlled configuration and DDL, not untrusted dynamic SQL.

For redemptions use LATERAL FLATTEN on VARIANT, persist transaction-level keys, and incrementally MERGE affected transaction keys. The included SQL uses a full refresh for clarity at assessment scale; an incremental transaction strategy is required at production scale. Partition or cluster based on actual query profiles; use Snowflake warehouse scaling and cost controls. Schedule Tasks/Streams or orchestration with retry policy, alerts, audit counts and checkpointing. Acknowledge manifests only after validation and publish. Reconcile raw counts to accepted and rejected rows, uniqueness, country exclusivity, nulls, referential integrity and duplicate/replay counts. Track freshness, error rates and warehouse cost. For daily changing age/stale metrics, use live views or scheduled snapshot refresh. Protect DOB and member IDs using least-privilege roles, masking, encryption and retention controls.

## Trade-offs and limitations

The reference implementation favors repeatable, inspectable correctness over throughput: SQLite is single-node, refreshes all current records and redemptions, and keeps structured issue history. Production needs incremental affected-key redemption processing and load/operational tests. The demonstration fixtures are reconstructed from the initial previews, and the original country files have since been tested in Python and a live Snowflake trial account. Aggregate member and transaction counts agree for the original-input run. Optional-field quality results differ, so complete SQL/Python validation parity is not established. Production-scale throughput and operational behavior have not been measured. Treat input as append-only daily profile events, not full snapshots implying deletions. If a source contract includes deletions/tombstones, add explicit handling before deployment.
