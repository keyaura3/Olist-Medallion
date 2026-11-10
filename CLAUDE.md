# CLAUDE.md

Guidance for Claude Code when working in this repo.

## What this project is
An end-to-end ingestion + medallion lakehouse on Snowflake and dbt, using the
Olist e-commerce dataset. It's a portfolio project, so clarity and
explainability matter as much as correctness.

## Layout and ownership
- `ingestion/config.yml` is the single source of truth for source tables and
  columns. To add a source, add a config entry. Don't hardcode table lists in Python.
- `ingestion/` loads into `OLIST.RAW` (bronze). dbt never writes to RAW.
- `dbt/models/silver/` = `stg_*` models; `dbt/models/gold/` = `fct_*`, `dim_*`, `mart_*`.
- `snowflake/*.sql` = one-time account setup. They must stay idempotent (`if not exists`).

## Conventions
- SQL: lowercase keywords, CTEs (`source` → `deduped` → final select), one column per line, trailing commas avoided.
- Bronze columns are VARCHAR. Cast in silver with `try_to_*` so bad values become NULL instead of failing.
- Timestamps: `_at` suffix, `timestamp_ntz` for business times, `timestamp_ltz` for `_loaded_at`.
- Keep zip prefixes as text (leading zeros).
- Every silver model that reads bronze is `incremental` + `merge` with a `unique_key`, uses
  `{{ incremental_filter() }}`, and deduplicates with `qualify row_number()`.
- Surrogate keys: `dbt_utils.generate_surrogate_key`.
- Every model needs a YAML entry with a description and, at minimum, `unique` + `not_null` on its grain.
- Generic test args go under `arguments:` (dbt ≥ 1.10 style).
- PII columns (`customer_unique_id`, `customer_city`, `customer_zip_code_prefix`) must get a
  masking post-hook via `apply_masking_policy` in every model that exposes them.
- Cortex models must stay behind `var('enable_cortex')` with a row limit.

## Commands
```bash
python ingestion/load.py --batch batch_01 --dry-run   # inspect SQL without connecting
cd dbt && dbt build --profiles-dir .                  # models + tests
cd dbt && dbt build --profiles-dir . --select stg_orders+   # one model and downstream
cd dbt && dbt docs generate --profiles-dir . && dbt docs serve --profiles-dir .
```

## Guardrails
- Never commit `.env`, `keys/`, or `data/`.
- Don't use ACCOUNTADMIN in code. Scripts run as OLIST_LOADER / OLIST_TRANSFORMER.
- Don't weaken a failing test to make it pass. If a source quirk is real, set `severity: warn`
  with a threshold and document why in the test file.
- Before finishing a change: `dbt parse` must be clean (no deprecation warnings) and
  `dbt build` must pass on the changed models.
- Log meaningful AI-assisted changes in `docs/ai-workflow-log.md`.
