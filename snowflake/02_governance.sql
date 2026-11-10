-- =============================================================================
-- 02_governance.sql
-- Column-level security with dynamic masking policies.
--
-- Design:
--   * MASK_PII_STRING : full redaction for direct PII (city, zip prefix)
--   * MASK_PII_HASH   : deterministic SHA-256 for identifiers. Analysts can
--                       still COUNT DISTINCT and JOIN on customer_unique_id
--                       across tables without ever seeing the real value.
--   * Unmasked only when OLIST_TRANSFORMER or OLIST_PII_READER is in session.
--
-- dbt attaches these policies via a post-hook (macros/apply_masking_policy.sql)
-- so they survive every rebuild. Run this file once before `dbt build`.
-- =============================================================================

use role sysadmin;
use schema OLIST.GOVERNANCE;

create masking policy if not exists MASK_PII_STRING as (val string)
returns string ->
  case
    when is_role_in_session('OLIST_TRANSFORMER') or is_role_in_session('OLIST_PII_READER')
      then val
    when val is null then null
    else '***MASKED***'
  end
  comment = 'Redacts direct PII for roles without PII access';

create masking policy if not exists MASK_PII_HASH as (val string)
returns string ->
  case
    when is_role_in_session('OLIST_TRANSFORMER') or is_role_in_session('OLIST_PII_READER')
      then val
    when val is null then null
    else sha2(val, 256)
  end
  comment = 'Pseudonymizes identifiers; preserves joinability';

-- dbt (OLIST_TRANSFORMER) needs APPLY to attach the policies to its tables.
use role securityadmin;
grant apply on masking policy OLIST.GOVERNANCE.MASK_PII_STRING to role OLIST_TRANSFORMER;
grant apply on masking policy OLIST.GOVERNANCE.MASK_PII_HASH   to role OLIST_TRANSFORMER;

-- -----------------------------------------------------------------------------
-- Demo (after dbt build):
--   use role OLIST_ANALYST;
--   select customer_unique_id, customer_city, customer_zip_code_prefix
--   from OLIST.GOLD.DIM_CUSTOMERS limit 5;          -- hashed / masked
--
--   use role OLIST_PII_READER;   -- inherits OLIST_ANALYST
--   ... same query -> real values
--
-- Audit which columns are protected:
--   select * from table(OLIST.information_schema.policy_references(
--     ref_entity_name => 'OLIST.GOLD.DIM_CUSTOMERS', ref_entity_domain => 'table'));
-- -----------------------------------------------------------------------------
