# AI workflow log

How I used Claude Code on this project. Keep entries short and honest. The
corrections are the most interesting part for a reviewer.

| Date | Task | What I delegated | What I reviewed / decided | Where I corrected the AI |
|---|---|---|---|---|
| YYYY-MM-DD | Initial scaffold | Repo structure, dbt skeleton, loader, setup SQL | Chose dataset, layers, role model, masking approach | e.g. column-level `expression_is_true` rendered invalid SQL; moved it to a model-level test |
| | | | | |

## Things I verified myself
- [x] Row counts: source CSVs vs `RAW.*` vs `SILVER.*`
- [x] Re-running `load.py` loads 0 new rows
- [x] Masking works as OLIST_ANALYST and is off for OLIST_PII_READER
- [x] Spot-checked 10 Cortex translations for quality
