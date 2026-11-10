{{
  config(
    materialized='incremental',
    unique_key='order_item_key',
    incremental_strategy='merge',
    on_schema_change='append_new_columns'
  )
}}

with source as (
    select * from {{ source('raw', 'order_items') }}
    {{ incremental_filter() }}
),

deduped as (
    select *
    from source
    qualify row_number() over (
        partition by order_id, order_item_id
        order by _loaded_at desc, _source_file desc, _source_row_number desc
    ) = 1
)

select
    {{ dbt_utils.generate_surrogate_key(['order_id', 'order_item_id']) }} as order_item_key,
    order_id,
    try_to_number(order_item_id)::int             as order_item_id,
    product_id,
    seller_id,
    try_to_timestamp_ntz(shipping_limit_date)     as shipping_limit_at,
    try_to_decimal(price, 12, 2)                  as price,
    try_to_decimal(freight_value, 12, 2)          as freight_value,
    _source_file,
    _loaded_at
from deduped
