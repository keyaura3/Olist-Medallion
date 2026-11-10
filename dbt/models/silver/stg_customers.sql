{{
  config(
    materialized='incremental',
    unique_key='customer_id',
    incremental_strategy='merge',
    on_schema_change='append_new_columns',
    post_hook=[
      "{{ apply_masking_policy('customer_unique_id', 'MASK_PII_HASH') }}",
      "{{ apply_masking_policy('customer_zip_code_prefix', 'MASK_PII_STRING') }}",
      "{{ apply_masking_policy('customer_city', 'MASK_PII_STRING') }}"
    ]
  )
}}

with source as (
    select * from {{ source('raw', 'customers') }}
    {{ incremental_filter() }}
),

deduped as (
    select *
    from source
    qualify row_number() over (
        partition by customer_id
        order by _loaded_at desc, _source_file desc, _source_row_number desc
    ) = 1
)

select
    customer_id,
    customer_unique_id,
    -- keep as text: zip prefixes have meaningful leading zeros (e.g. 01037)
    lpad(trim(customer_zip_code_prefix), 5, '0')   as customer_zip_code_prefix,
    lower(trim(customer_city))                     as customer_city,
    upper(trim(customer_state))                    as customer_state,
    _source_file,
    _loaded_at
from deduped
