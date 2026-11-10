-- =============================================================================
-- 01_service_user.sql
-- Service user for the loader and dbt, using key-pair auth (no passwords,
-- no MFA prompts in scripts/CI).
--
-- 1. Run:  bash scripts/gen_keypair.sh
-- 2. Paste the printed public key body (no BEGIN/END lines) below.
-- 3. Run this file as ACCOUNTADMIN or USERADMIN + SECURITYADMIN.
-- =============================================================================

use role useradmin;

create user if not exists OLIST_SVC
  type              = service
  default_role      = OLIST_TRANSFORMER
  default_warehouse = OLIST_WH
  comment           = 'Olist pipeline: ingestion + dbt (key-pair auth)';

alter user OLIST_SVC set rsa_public_key = '<PASTE_PUBLIC_KEY_BODY_HERE>';

use role securityadmin;
grant role OLIST_LOADER      to user OLIST_SVC;
grant role OLIST_TRANSFORMER to user OLIST_SVC;

-- Verify: RSA_PUBLIC_KEY_FP should be populated
describe user OLIST_SVC;
