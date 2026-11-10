# 10-minute demo walkthrough

**Before the call:** load `batch_01`, run `dbt build`, and have `dbt docs serve`
open. Keep `batch_02` unloaded so you can show an incremental run live.

| Time | Show | Say |
|---|---|---|
| 0:00 | README diagram | The problem: raw files arrive over time, and the business needs trusted, governed tables plus AI on top. Here's the flow. |
| 1:00 | `ingestion/config.yml`, then `load.py --dry-run` | Ingestion is metadata-driven. Adding a feed means adding config. This is the exact SQL it runs. |
| 2:30 | Snowsight: `select * from RAW.ORDERS limit 5` and `RAW._LOAD_AUDIT` | Bronze is untouched VARCHAR plus file, row, and time lineage. Every load is audited. |
| 3:30 | **Live:** `load.py --batch batch_02`, then `dbt build` | Only the new files load, and silver MERGEs only new rows. Re-run the load and you get "no new files," so it's idempotent. |
| 5:00 | dbt docs lineage graph | Bronze → silver → gold. Show `stg_order_reviews` and explain the grain fix from profiling. |
| 6:00 | `dbt build` test output | 76 tests. Explain the warns: real source quirks get thresholds instead of being hidden. |
| 7:00 | Masking demo (`analyses/demo_queries.sql` #5) as ANALYST, then PII_READER | Same query, different role. IDs are hashed but still joinable. Policies are applied by dbt, so they can't drift. |
| 8:00 | `review_sentiment` | Cortex translates and scores reviews inside Snowflake. Show a mismatch row (5 stars, negative text). |
| 9:00 | `CLAUDE.md` + `docs/ai-workflow-log.md` | How I used Claude Code: what I delegated, what I reviewed, and where I corrected it. |
| 9:30 | README "Scaling this up" | Snowpipe, dynamic tables, orchestration, row access policies. |

**Likely questions**
- *Why not load with dbt seeds?* Seeds are for small static reference data. Real ingestion needs staging, file-level idempotency, and auditing.
- *How do you handle late or corrected data?* Re-delivered keys MERGE in silver, and the latest `_loaded_at` wins.
- *Schema drift?* Bronze is VARCHAR and config-driven. Silver uses `on_schema_change: append_new_columns`.
- *Cost control?* XS warehouse with 60s auto-suspend, incremental silver, and Cortex behind a flag with a row cap.
