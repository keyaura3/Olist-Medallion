{{
  config(
    materialized='incremental',
    unique_key='order_id',
    incremental_strategy='merge',
    on_schema_change='append_new_columns'
  )
}}

with source as (
    select * from {{ source('raw', 'orders') }}
    {{ incremental_filter() }}
),

deduped as (
    -- Latest version of each order wins if a later file re-delivers it.
    select *
    from source
    qualify row_number() over (
        partition by order_id
        order by _loaded_at desc, _source_file desc, _source_row_number desc
    ) = 1
)

select
    order_id,
    customer_id,
    lower(trim(order_status))                              as order_status,
    try_to_timestamp_ntz(order_purchase_timestamp)         as order_purchased_at,
    try_to_timestamp_ntz(order_approved_at)                as order_approved_at,
    try_to_timestamp_ntz(order_delivered_carrier_date)     as order_delivered_carrier_at,
    try_to_timestamp_ntz(order_delivered_customer_date)    as order_delivered_customer_at,
    try_to_timestamp_ntz(order_estimated_delivery_date)    as order_estimated_delivery_at,
    _source_file,
    _loaded_at
from deduped
