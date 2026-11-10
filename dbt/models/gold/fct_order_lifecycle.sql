-- Built from the semi-structured event feed (not the orders table) to show
-- event-driven modeling: pivot events into one row per order with stage
-- timings, plus how many duplicate deliveries the dedup step absorbed.

with events as (
    select * from {{ ref('stg_order_events') }}
),

raw_counts as (
    -- Intentionally reads bronze: this is a data-quality metric showing how
    -- many redundant deliveries the silver dedup absorbed per order.
    select payload:order_id::string as order_id, count(*) as raw_event_deliveries
    from {{ source('raw', 'order_events') }}
    group by 1
),

pivoted as (
    select
        order_id,
        max(iff(event_type = 'order_placed',      event_at, null)) as placed_at,
        max(iff(event_type = 'payment_approved',  event_at, null)) as approved_at,
        max(iff(event_type = 'handed_to_carrier', event_at, null)) as shipped_at,
        max(iff(event_type = 'delivered',         event_at, null)) as delivered_at,
        max(iff(event_type in ('order_canceled', 'order_unavailable'), event_type, null)) as terminal_event,
        count(*)                                                    as unique_events,
        max_by(event_type, event_sequence)                          as latest_event_type
    from events
    group by order_id
)

select
    p.order_id,
    p.placed_at,
    p.approved_at,
    p.shipped_at,
    p.delivered_at,
    p.latest_event_type,
    p.terminal_event,
    datediff('hour', p.placed_at, p.approved_at)     as hours_placed_to_approved,
    datediff('hour', p.approved_at, p.shipped_at)    as hours_approved_to_shipped,
    datediff('hour', p.shipped_at, p.delivered_at)   as hours_shipped_to_delivered,
    datediff('day',  p.placed_at, p.delivered_at)    as days_placed_to_delivered,
    p.unique_events,
    r.raw_event_deliveries,
    r.raw_event_deliveries - p.unique_events         as duplicate_deliveries_removed
from pivoted p
left join raw_counts r using (order_id)
