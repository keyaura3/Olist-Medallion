# Architecture and design decisions

## Layers

| Layer | Schema | Built by | Materialization | Contract |
|---|---|---|---|---|
| Landing | `@RAW.LANDING` stage | `load.py` (PUT) | gzip files under `<table>/<batch>/` | immutable files |
| Bronze | `RAW` | `load.py` (COPY INTO) | append-only tables | every column `VARCHAR` + `_source_file`, `_source_row_number`, `_loaded_at` |
| Silver | `SILVER` | dbt | incremental `MERGE` (reference tables: `table`) | typed, one row per business key, tested |
| Gold | `GOLD` | dbt | `table` (Cortex model: incremental) | business grain, documented, PII-masked |

## Ingestion

**Why a config file?** Real ingestion frameworks are metadata-driven. Onboarding
a new feed should mean writing config, not code. `config.yml` drives table DDL,
COPY column mapping, and the batch splitter.

**Incremental by design.** Files are staged under a per-batch prefix, and
`COPY INTO` always points at the table's whole prefix. Snowflake keeps 64 days
of load metadata per table and skips files it has already loaded, so:
- re-running a load is idempotent (no duplicate rows)
- a new drop only loads the new files
- nothing has to track state in Python

**Lineage at the row level.** `_source_file` and `_source_row_number` let any
silver or gold row be traced to the exact line of the exact file it came from.
`_LOAD_AUDIT` records per-file status, rows parsed, rows loaded, and the first error.

**Error policy.** `on_error = abort_statement`: a malformed file fails loudly
rather than loading partially. Because bronze is all VARCHAR, "malformed" only
means structurally broken (for example, a wrong column count), not a bad value.

**Simulating arrival.** The Kaggle data is a static snapshot. `prepare_batches.py`
splits orders by purchase date, and child tables (items, payments, reviews,
customers) follow their parent order into the same batch, so referential
integrity holds within each drop. Reference data (products, sellers,
geolocation, translations) arrives in batch 1.

## Silver

- **Dedup rule:** latest `_loaded_at` wins, with ties broken by file and row number. A
  re-delivered record corrects the old one (upsert semantics).
- **Incremental filter:** read only bronze rows newer than `max(_loaded_at)`
  in the target. `assert_bronze_row_counts_flow_to_silver` guards against this
  filter silently dropping data.
- **Grain fixes found in profiling:**
  - `order_reviews.review_id` isn't unique. The grain is `(review_id, order_id)`.
  - `customer_id` is per order. The real person is `customer_unique_id`.
  - `geolocation` has about 1M GPS samples. They're collapsed to one row per zip prefix using the
    median, after dropping points outside Brazil.
  - Product headers are misspelled in the source (`lenght`) and renamed in silver.
  - Review text has embedded newlines, which are normalized so downstream LLM calls get clean input.

## Gold

A Kimball-style star schema: `fct_orders` (order grain) and `fct_order_items`
(item grain) joined to `dim_customers`, `dim_products`, `dim_sellers`. There are two
derived products:
- `fct_order_lifecycle`: built from the event feed to show event-driven modeling.
- `mart_seller_performance`: a seller scorecard with segmenting.

## Security model

```
ACCOUNTADMIN
 └─ SYSADMIN ── owns WH, DB, schemas, policies
     ├─ OLIST_LOADER       RAW: create/insert          (service user)
     ├─ OLIST_TRANSFORMER  RAW: select; SILVER/GOLD: create; sees PII   (service user)
     └─ OLIST_PII_READER   = OLIST_ANALYST + sees PII
          └─ OLIST_ANALYST GOLD: select; PII masked
```

- Service user `OLIST_SVC` (`type = service`) authenticates with an RSA key pair.
  No passwords exist in scripts or CI.
- Masking policies live in `GOVERNANCE` and are attached by dbt post-hooks, so
  they're reapplied on every rebuild and can't be forgotten.
- `MASK_PII_HASH` returns SHA-256 for non-privileged roles. It's deterministic, so
  analysts can still join `fct_orders.customer_unique_id` to `dim_customers`
  and count distinct customers.

## AI layer

`review_sentiment` calls `SNOWFLAKE.CORTEX.TRANSLATE` (pt → en) and then
`SNOWFLAKE.CORTEX.SENTIMENT`. Cortex runs inside Snowflake's security boundary,
so review text isn't sent to an outside API. It's incremental (each review is
scored once) and capped by `cortex_review_limit` per run. The
`is_score_text_mismatch` flag finds reviews where the star rating and the text
disagree, which is useful for review-quality or fraud workflows.

## What I'd change for production

- Use Snowpipe auto-ingest from cloud storage instead of local PUT.
- Use dynamic tables or streams + tasks for lower latency in silver.
- Use an orchestrator (Airflow/Dagster/dbt Cloud) with slim CI (`state:modified+`).
- Add row access policies for seller-level multi-tenancy, and tag-based masking.
- Add data contracts (`contract: enforced`) on gold models consumed by BI.
