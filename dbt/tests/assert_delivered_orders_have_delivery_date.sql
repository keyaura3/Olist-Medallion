-- A 'delivered' order should have a customer delivery timestamp.
-- The source has a handful of exceptions, so allow a small tolerance.
{{ config(severity='warn', warn_if='>20', error_if='>500') }}

select order_id
from {{ ref('fct_orders') }}
where order_status = 'delivered'
  and order_delivered_customer_at is null
