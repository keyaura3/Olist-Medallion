-- Handy queries for the walkthrough. `dbt compile` renders these into
-- target/compiled/... with real table names; or paste into Snowsight.

-- 1. Ingestion audit: what landed, from which file, when
select table_name, batch, count(*) as files, sum(rows_loaded) as rows_loaded, max(loaded_at) as last_load
from {{ source('raw', '_load_audit') }}
group by 1, 2
order by 1, 2;

-- 2. Revenue and late-delivery rate by month
select date_trunc('month', order_date) as month,
       count(*) as orders,
       sum(order_value) as revenue,
       round(avg(iff(is_delivered_late, 1, 0)), 3) as late_rate,
       round(avg(review_score), 2) as avg_review
from {{ ref('fct_orders') }}
where order_status = 'delivered'
group by 1
order by 1;

-- 3. Does lateness drive bad reviews?
select is_delivered_late, count(*) as orders, round(avg(review_score), 2) as avg_review
from {{ ref('fct_orders') }}
where order_status = 'delivered' and review_score is not null
group by 1;

-- 4. Top categories by revenue
select p.product_category, count(*) as items, sum(f.price) as revenue
from {{ ref('fct_order_items') }} f
join {{ ref('dim_products') }} p using (product_id)
group by 1
order by revenue desc
limit 10;

-- 5. Masking demo: run once as OLIST_ANALYST, once as OLIST_PII_READER
select customer_unique_id, customer_city, customer_zip_code_prefix, customer_state, lifetime_value
from {{ ref('dim_customers') }}
order by lifetime_value desc
limit 5;

-- 6. Event feed: how many duplicate deliveries did dedup absorb?
select sum(raw_event_deliveries) as raw, sum(unique_events) as unique_events,
       sum(duplicate_deliveries_removed) as duplicates_removed
from {{ ref('fct_order_lifecycle') }};
