{{
  config(
    post_hook=[
      "{{ apply_masking_policy('customer_unique_id', 'MASK_PII_HASH') }}",
      "{{ apply_masking_policy('customer_zip_code_prefix', 'MASK_PII_STRING') }}",
      "{{ apply_masking_policy('customer_city', 'MASK_PII_STRING') }}"
    ]
  )
}}

-- Grain: one row per real person (customer_unique_id). Olist issues a new
-- customer_id per order, so we roll those up and keep the latest address.

with customers as (
    select * from {{ ref('stg_customers') }}
),

orders as (
    select order_id, customer_id, order_purchased_at, order_status
    from {{ ref('stg_orders') }}
),

payments as (
    select order_id, sum(payment_value) as order_payment_total
    from {{ ref('stg_order_payments') }}
    group by order_id
),

customer_orders as (
    select
        c.customer_unique_id,
        c.customer_zip_code_prefix,
        c.customer_city,
        c.customer_state,
        o.order_id,
        o.order_purchased_at,
        o.order_status,
        p.order_payment_total
    from customers c
    join orders o on o.customer_id = c.customer_id
    left join payments p on p.order_id = o.order_id
),

latest_address as (
    select customer_unique_id, customer_zip_code_prefix, customer_city, customer_state
    from customer_orders
    qualify row_number() over (partition by customer_unique_id order by order_purchased_at desc) = 1
)

select
    a.customer_unique_id,
    a.customer_zip_code_prefix,
    a.customer_city,
    a.customer_state,
    min(co.order_purchased_at)                                        as first_order_at,
    max(co.order_purchased_at)                                        as last_order_at,
    count(distinct co.order_id)                                       as total_orders,
    count(distinct iff(co.order_status = 'delivered', co.order_id, null)) as delivered_orders,
    coalesce(sum(co.order_payment_total), 0)                          as lifetime_value,
    count(distinct co.order_id) > 1                                   as is_repeat_customer
from latest_address a
join customer_orders co using (customer_unique_id)
group by 1, 2, 3, 4
