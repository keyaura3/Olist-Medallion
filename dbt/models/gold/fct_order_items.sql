{{
  config(
    post_hook=["{{ apply_masking_policy('customer_unique_id', 'MASK_PII_HASH') }}"]
  )
}}

-- Grain: one row per item sold. The main table for product/seller analysis.

select
    i.order_item_key,
    i.order_id,
    i.order_item_id,
    i.product_id,
    i.seller_id,
    c.customer_unique_id,
    o.order_status,
    o.order_purchased_at,
    o.order_purchased_at::date            as order_date,
    i.shipping_limit_at,
    i.price,
    i.freight_value,
    i.price + i.freight_value             as item_total
from {{ ref('stg_order_items') }} i
join {{ ref('stg_orders') }} o       on o.order_id = i.order_id
left join {{ ref('stg_customers') }} c on c.customer_id = o.customer_id
