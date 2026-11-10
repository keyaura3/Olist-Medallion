# Loads .env into the environment for every target.
ifneq (,$(wildcard .env))
include .env
export
endif

DBT = cd dbt && dbt
DBT_FLAGS = --profiles-dir .

.PHONY: help install keys data batches load-initial load-incremental deps build test docs sentiment dry-run clean

help:            ## Show targets
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-18s %s\n", $$1, $$2}'

install:         ## Create venv deps (run inside an activated venv)
	pip install -r requirements.txt

keys:            ## Generate RSA key pair for OLIST_SVC
	bash scripts/gen_keypair.sh

data:            ## Download Olist from Kaggle into data/source
	bash scripts/download_data.sh

batches:         ## Split source into incremental drops
	python ingestion/prepare_batches.py

dry-run:         ## Print ingestion SQL for batch_01 without connecting
	python ingestion/load.py --batch batch_01 --dry-run

load-initial:    ## Load batch_01 into RAW
	python ingestion/load.py --batch batch_01

load-incremental: ## Load batch_02 into RAW
	python ingestion/load.py --batch batch_02

deps:            ## Install dbt packages
	$(DBT) deps $(DBT_FLAGS)

build: deps      ## dbt build (models + tests)
	$(DBT) build $(DBT_FLAGS)

test:            ## dbt tests only
	$(DBT) test $(DBT_FLAGS)

sentiment:       ## Build Cortex sentiment model (uses credits)
	$(DBT) build $(DBT_FLAGS) --select review_sentiment --vars '{enable_cortex: true}'

docs:            ## Generate and serve dbt docs
	$(DBT) docs generate $(DBT_FLAGS) && dbt docs serve $(DBT_FLAGS)

clean:           ## Remove dbt artifacts
	$(DBT) clean $(DBT_FLAGS)
