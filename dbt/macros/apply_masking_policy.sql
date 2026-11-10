{#
  Attach a Snowflake masking policy (created in snowflake/02_governance.sql)
  to a column. Used as a post-hook so the policy is re-applied after every
  rebuild. FORCE replaces any existing policy without erroring.

  Usage in a model config:
    post_hook=[
      "{{ apply_masking_policy('customer_city', 'MASK_PII_STRING') }}"
    ]
#}
{% macro apply_masking_policy(column_name, policy_name) -%}
    alter table {{ this }} modify column {{ column_name }}
      set masking policy {{ target.database }}.GOVERNANCE.{{ policy_name }} force
{%- endmacro %}
