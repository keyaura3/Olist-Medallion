{{
  config(
    materialized='incremental',
    unique_key='payment_key',
    incremental_strategy='merge',
    on_schema_change='append_new_columns'
  )
}}

with source as (
    select * from {{ source('raw', 'order_payments') }}
    {{ incremental_filter() }}
),

deduped as (
    select *
    from source
    qualify row_number() over (
        partition by order_id, payment_sequential
        order by _loaded_at desc, _source_file desc, _source_row_number desc
    ) = 1
)

select
    {{ dbt_utils.generate_surrogate_key(['order_id', 'payment_sequential']) }} as payment_key,
    order_id,
    try_to_number(payment_sequential)::int        as payment_sequential,
    lower(trim(payment_type))                     as payment_type,
    try_to_number(payment_installments)::int      as payment_installments,
    try_to_decimal(payment_value, 12, 2)          as payment_value,
    _source_file,
    _loaded_at
from deduped
