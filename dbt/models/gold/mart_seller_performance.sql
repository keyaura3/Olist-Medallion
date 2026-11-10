-- One row per seller: volume, revenue, delivery reliability, satisfaction.
-- Ranked within state so account teams can spot top/at-risk sellers.

with items as (
    select seller_id, order_id, price, freight_value
    from {{ ref('fct_order_items') }}
    where order_status not in ('canceled', 'unavailable')
),

orders as (
    select order_id, is_delivered_late, days_to_deliver, review_score, order_status
    from {{ ref('fct_orders') }}
),

seller_orders as (
    select
        i.seller_id,
        count(distinct i.order_id)                       as orders,
        count(*)                                         as items_sold,
        sum(i.price)                                     as gross_revenue,
        sum(i.freight_value)                             as freight_charged,
        avg(i.price)                                     as avg_item_price
    from items i
    group by i.seller_id
),

seller_quality as (
    select
        i.seller_id,
        avg(o.review_score)                                                    as avg_review_score,
        avg(iff(o.is_delivered_late, 1, 0))                                    as late_delivery_rate,
        avg(o.days_to_deliver)                                                 as avg_days_to_deliver,
        count(distinct iff(o.review_score <= 2, o.order_id, null))             as low_score_orders
    from (select distinct seller_id, order_id from items) i
    join orders o on o.order_id = i.order_id
    where o.order_status = 'delivered'
    group by i.seller_id
)

select
    s.seller_id,
    s.seller_state,
    s.seller_city,
    so.orders,
    so.items_sold,
    so.gross_revenue,
    so.freight_charged,
    so.avg_item_price,
    round(sq.avg_review_score, 2)          as avg_review_score,
    round(sq.late_delivery_rate, 4)        as late_delivery_rate,
    round(sq.avg_days_to_deliver, 1)       as avg_days_to_deliver,
    sq.low_score_orders,
    rank() over (partition by s.seller_state order by so.gross_revenue desc) as revenue_rank_in_state,
    case
        when so.orders >= 20 and sq.avg_review_score < 3.5 then 'at_risk'
        when so.orders >= 50 and sq.avg_review_score >= 4.3 and sq.late_delivery_rate < 0.05 then 'top_performer'
        else 'standard'
    end                                    as seller_segment
from {{ ref('dim_sellers') }} s
join seller_orders so    on so.seller_id = s.seller_id
left join seller_quality sq on sq.seller_id = s.seller_id
