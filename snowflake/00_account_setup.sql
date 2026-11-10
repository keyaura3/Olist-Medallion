-- =============================================================================
-- 00_account_setup.sql
-- One-time setup: compute, storage layout (medallion schemas), and RBAC.
-- Run in a Snowsight worksheet as a user with ACCOUNTADMIN (trial default).
-- Idempotent: safe to re-run.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Compute + storage (SYSADMIN owns objects)
-- -----------------------------------------------------------------------------
use role sysadmin;

create warehouse if not exists OLIST_WH
  warehouse_size      = 'XSMALL'
  auto_suspend        = 60          -- seconds; keeps trial credits safe
  auto_resume         = true
  initially_suspended = true
  comment             = 'Olist medallion pipeline: ingestion + dbt';

create database if not exists OLIST comment = 'Olist e-commerce medallion lakehouse demo';

create schema if not exists OLIST.RAW        comment = 'BRONZE: data exactly as landed + load metadata';
create schema if not exists OLIST.SILVER     comment = 'SILVER: cleaned, typed, deduplicated, tested';
create schema if not exists OLIST.GOLD       comment = 'GOLD: business-ready facts, dimensions, marts';
create schema if not exists OLIST.GOVERNANCE comment = 'Masking policies and other governance objects';

-- -----------------------------------------------------------------------------
-- 2. Functional roles (least privilege, one role per job)
--    OLIST_LOADER       -> lands files into RAW (ingestion service)
--    OLIST_TRANSFORMER  -> reads RAW, builds SILVER/GOLD (dbt)
--    OLIST_ANALYST      -> reads GOLD only; PII is masked
--    OLIST_PII_READER   -> optional add-on role that unmasks PII
-- -----------------------------------------------------------------------------
use role securityadmin;

create role if not exists OLIST_LOADER      comment = 'Writes to OLIST.RAW';
create role if not exists OLIST_TRANSFORMER comment = 'dbt: reads RAW, writes SILVER/GOLD';
create role if not exists OLIST_ANALYST     comment = 'Reads GOLD; PII masked';
create role if not exists OLIST_PII_READER  comment = 'Sees unmasked PII when active';

-- PII_READER = everything an analyst has, plus unmasked PII.
grant role OLIST_ANALYST to role OLIST_PII_READER;

-- Roll custom roles up to SYSADMIN so admins can manage what they create.
grant role OLIST_LOADER      to role sysadmin;
grant role OLIST_TRANSFORMER to role sysadmin;
grant role OLIST_PII_READER  to role sysadmin;

-- Let your own login user switch into each role for demos.
-- (current_user() can't be used in GRANT, so replace <YOUR_USER> once.)
-- grant role OLIST_LOADER      to user <YOUR_USER>;
-- grant role OLIST_TRANSFORMER to user <YOUR_USER>;
-- grant role OLIST_ANALYST     to user <YOUR_USER>;
-- grant role OLIST_PII_READER  to user <YOUR_USER>;

-- Warehouse
grant usage on warehouse OLIST_WH to role OLIST_LOADER;
grant usage on warehouse OLIST_WH to role OLIST_TRANSFORMER;
grant usage on warehouse OLIST_WH to role OLIST_ANALYST;

-- Database
grant usage on database OLIST to role OLIST_LOADER;
grant usage on database OLIST to role OLIST_TRANSFORMER;
grant usage on database OLIST to role OLIST_ANALYST;
grant create schema on database OLIST to role OLIST_TRANSFORMER;  -- CI schemas

-- LOADER: owns ingestion objects in RAW
grant usage, create table, create stage, create file format
  on schema OLIST.RAW to role OLIST_LOADER;

-- TRANSFORMER: read RAW, build SILVER + GOLD
grant usage on schema OLIST.RAW to role OLIST_TRANSFORMER;
grant select on all tables    in schema OLIST.RAW to role OLIST_TRANSFORMER;
grant select on future tables in schema OLIST.RAW to role OLIST_TRANSFORMER;
grant usage, create table, create view on schema OLIST.SILVER to role OLIST_TRANSFORMER;
grant usage, create table, create view on schema OLIST.GOLD   to role OLIST_TRANSFORMER;
grant usage on schema OLIST.GOVERNANCE to role OLIST_TRANSFORMER;

-- ANALYST: GOLD only
grant usage on schema OLIST.GOLD to role OLIST_ANALYST;
grant select on all tables    in schema OLIST.GOLD to role OLIST_ANALYST;
grant select on future tables in schema OLIST.GOLD to role OLIST_ANALYST;
grant select on all views     in schema OLIST.GOLD to role OLIST_ANALYST;
grant select on future views  in schema OLIST.GOLD to role OLIST_ANALYST;

-- -----------------------------------------------------------------------------
-- 3. Optional: Cortex AI (used by gold.review_sentiment when enabled).
--    If your trial region doesn't host the model, allow cross-region calls:
-- -----------------------------------------------------------------------------
-- use role accountadmin;
-- alter account set cortex_enabled_cross_region = 'ANY_REGION';
