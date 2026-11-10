{{
  config(
    post_hook=["{{ apply_masking_policy('customer_unique_id', 'MASK_PII_HASH') }}"]
  )
}}

-- Grain: one row per order, with value, payment, delivery and review metrics.

with orders as (
    select * from {{ ref('stg_orders') }}
),

items as (
    select
        order_id,
        count(*)                       as item_count,
        count(distinct seller_id)      as seller_count,
        sum(price)                     as items_value,
        sum(freight_value)             as freight_value
    from {{ ref('stg_order_items') }}
    group by order_id
),

payments as (
    select
        order_id,
        sum(payment_value)                         as payment_total,
        max(payment_installments)                  as max_installments,
        listagg(distinct payment_type, ',')
            within group (order by payment_type)   as payment_types
    from {{ ref('stg_order_payments') }}
    group by order_id
),

reviews as (
    -- an order can have more than one review; keep the latest
    select order_id, review_score, review_comment_message is not null as has_review_comment
    from {{ ref('stg_order_reviews') }}
    qualify row_number() over (partition by order_id order by review_created_at desc) = 1
)

select
    o.order_id,
    c.customer_unique_id,
    c.customer_state,
    o.order_status,
    o.order_purchased_at,
    o.order_purchased_at::date                                         as order_date,
    o.order_approved_at,
    o.order_delivered_carrier_at,
    o.order_delivered_customer_at,
    o.order_estimated_delivery_at,

    coalesce(i.item_count, 0)                                          as item_count,
    coalesce(i.seller_count, 0)                                        as seller_count,
    coalesce(i.items_value, 0)                                         as items_value,
    coalesce(i.freight_value, 0)                                       as freight_value,
    coalesce(i.items_value, 0) + coalesce(i.freight_value, 0)          as order_value,
    p.payment_total,
    p.payment_types,
    p.max_installments,

    datediff('hour', o.order_purchased_at, o.order_approved_at)        as hours_to_approve,
    datediff('day', o.order_purchased_at, o.order_delivered_customer_at) as days_to_deliver,
    datediff('day', o.order_estimated_delivery_at, o.order_delivered_customer_at) as days_vs_estimate,
    o.order_delivered_customer_at > o.order_estimated_delivery_at      as is_delivered_late,

    r.review_score,
    r.has_review_comment
from orders o
left join {{ ref('stg_customers') }} c on c.customer_id = o.customer_id
left join items    i on i.order_id = o.order_id
left join payments p on p.order_id = o.order_id
left join reviews  r on r.order_id = o.order_id
