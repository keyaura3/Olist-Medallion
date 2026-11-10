# Olist Medallion Lakehouse on Snowflake + dbt

An end-to-end data platform on the [Olist Brazilian e-commerce dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce)
(~100K orders, 9 related tables). Raw files are ingested incrementally into
Snowflake, refined through a **bronze → silver → gold** medallion architecture
in dbt, protected with role-based access and dynamic PII masking, and enriched
with **Snowflake Cortex** sentiment analysis on customer reviews.

Built with Claude Code. See [`CLAUDE.md`](CLAUDE.md) for the conventions the AI
followed and [`docs/ai-workflow-log.md`](docs/ai-workflow-log.md) for how the
work was split between me and the tool.

```mermaid
flowchart LR
    subgraph Sources
        CSV[9 Olist CSVs]
        JSON[Order events<br/>NDJSON, at-least-once]
    end
    subgraph Ingestion["Ingestion (Python, config-driven)"]
        PREP[prepare_batches.py<br/>split into drops]
        LOAD[load.py<br/>PUT + COPY INTO]
    end
    subgraph Snowflake
        STAGE[(@RAW.LANDING<br/>internal stage)]
        BRONZE[(BRONZE · RAW<br/>VARCHAR as landed<br/>+ file/row/time metadata)]
        AUDIT[(RAW._LOAD_AUDIT)]
        SILVER[(SILVER<br/>typed · deduped · tested<br/>incremental MERGE)]
        GOLD[(GOLD<br/>facts · dims · marts)]
        CORTEX{{Cortex<br/>translate + sentiment}}
        GOV[[GOVERNANCE<br/>masking policies]]
    end
    CSV --> PREP --> LOAD --> STAGE --> BRONZE
    JSON --> PREP
    LOAD --> AUDIT
    BRONZE -- dbt --> SILVER -- dbt --> GOLD
    SILVER --> CORTEX --> GOLD
    GOV -. applied by dbt post-hooks .-> SILVER & GOLD
```

## What it demonstrates

| Area | How |
|---|---|
| **Ingestion** | Metadata-driven loader (one YAML config). Internal stage + `COPY INTO` with file name, row number and load time captured per row. Snowflake load metadata makes re-runs idempotent and every run incremental. Per-file results go to `RAW._LOAD_AUDIT`. |
| **Incremental arrival** | The static dataset is split into time-based drops (`batch_01`, `batch_02`, …) so you can watch a second day of data flow through every layer. |
| **Semi-structured data** | A generated JSON order-event feed lands in a `VARIANT` column, is flattened in silver, and is deduplicated on `event_id` (≈1% duplicates on purpose). |
| **Medallion in dbt** | Bronze = untyped sources with freshness checks. Silver = typed, cleaned, deduplicated incremental `MERGE` models. Gold = star schema (`fct_orders`, `fct_order_items`, `dim_*`) plus `mart_seller_performance`. |
| **Data quality** | 76 dbt tests: unique, not_null, relationships, accepted values/ranges, plus custom tests for reconciliation, completeness (bronze → silver) and timestamp sanity. Known source quirks are `warn`, not `error`. |
| **Governance** | Least-privilege roles (loader / transformer / analyst / PII reader), key-pair service user, and dynamic masking: IDs are SHA-256 hashed (still joinable) and city/zip are redacted for analysts. |
| **AI** | `review_sentiment` translates Portuguese reviews and scores sentiment with Cortex inside Snowflake, so text never leaves the platform. It's incremental with a per-run limit to control credits, and flags reviews where stars and text disagree. |
| **CI** | GitHub Action runs `dbt build` into isolated `*_CI` schemas on every push/PR. |

## Quickstart

**Prereqs:** Snowflake account (trial works), Python 3.10+, `openssl`, a Kaggle account.

```bash
# 0. Python env
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt

# 1. Snowflake objects: run in a Snowsight worksheet, in order
#    snowflake/00_account_setup.sql
bash scripts/gen_keypair.sh          # prints a public key
#    snowflake/01_service_user.sql   (paste the key)
#    snowflake/02_governance.sql

# 2. Config
cp .env.example .env                 # fill in account identifier + key path

# 3. Data
bash scripts/download_data.sh        # or download the zip manually into data/source/
python ingestion/prepare_batches.py  # -> data/landing/batch_01, batch_02

# 4. Initial load + transform
python ingestion/load.py --batch batch_01
cd dbt && dbt deps && dbt build && cd ..

# 5. Incremental drop: only new files and rows are processed
python ingestion/load.py --batch batch_02
cd dbt && dbt build && cd ..

# 6. Optional AI layer (uses Cortex credits)
cd dbt && dbt build --select review_sentiment --vars '{enable_cortex: true}'
```

Or use `make` (see `make help`). Run dbt with `--profiles-dir .` from `dbt/`
(the Makefile does this), or set `DBT_PROFILES_DIR`.

## Project layout

```
├── CLAUDE.md                     # conventions for Claude Code
├── ingestion/
│   ├── config.yml                # tables, columns, formats, batching (single source of truth)
│   ├── prepare_batches.py        # split source into incremental drops + generate JSON events
│   └── load.py                   # PUT → COPY INTO → audit, key-pair auth, --dry-run
├── snowflake/                    # one-time account setup, service user, masking policies
├── dbt/
│   ├── models/bronze/            # sources (RAW) + freshness
│   ├── models/silver/            # stg_* incremental models
│   ├── models/gold/              # facts, dims, marts, Cortex sentiment
│   ├── macros/                   # schema naming, masking post-hook, incremental filter
│   ├── tests/                    # custom data tests
│   └── analyses/demo_queries.sql # walkthrough queries
├── docs/                         # architecture decisions, demo script, AI workflow log
└── .github/workflows/dbt-ci.yml
```

## Gold layer

| Model | Grain | Use |
|---|---|---|
| `fct_orders` | order | revenue, payments, delivery SLA, review score |
| `fct_order_items` | item sold | product and seller analysis |
| `fct_order_lifecycle` | order (from events) | stage timings, duplicate events absorbed |
| `dim_customers` | real customer (`customer_unique_id`) | lifetime value, repeat behavior (PII masked) |
| `dim_products` | product | English category, dimensions |
| `dim_sellers` | seller | location with coordinates |
| `mart_seller_performance` | seller | revenue rank in state, late rate, `top_performer` / `at_risk` segment |
| `review_sentiment` | review × order | Cortex translation + sentiment, stars-vs-text mismatch flag |

## Design decisions

The short version is below. See [`docs/architecture.md`](docs/architecture.md) for the reasoning.

- **Bronze is all `VARCHAR`.** A bad value in a new file never breaks the load. Typing happens in silver with `try_to_*`, so the raw data is always replayable.
- **Ingestion lives outside dbt.** Loading and transforming are different jobs with different roles. dbt only reads bronze.
- **Silver is incremental `MERGE`, gold is rebuilt.** Silver tables are the large ones, and gold is cheap to rebuild and always consistent.
- **Hashing, not redaction, for IDs.** Analysts can still count unique customers and join facts to dims without seeing real identifiers.
- **Known quirks warn instead of failing.** Olist has a few delivered orders with no delivery date and some payment/value mismatches. These are documented and tracked, and they don't block the pipeline.

## Scaling this up

- Swap manual `load.py` runs for **Snowpipe** (auto-ingest from S3/GCS/Azure) or a scheduled **Task**, keeping the same stage and table design.
- Orchestrate with Airflow, Dagster or dbt Cloud. `dbt build --select state:modified+` in CI.
- Move silver to **dynamic tables** for near-real-time refresh.
- Add **row access policies** (for example, sellers see only their own rows) and **object tagging** for PII classification at scale.
