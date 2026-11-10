-- Payments should roughly equal items + freight. Olist has a small number of
-- legitimate mismatches (vouchers, installment interest), so this WARNS
-- instead of failing: it's a signal to investigate, not a broken pipeline.
{{ config(severity='warn', warn_if='>100') }}

select
    order_id,
    order_value,
    payment_total,
    payment_total - order_value as difference
from {{ ref('fct_orders') }}
where order_status = 'delivered'
  and payment_total is not null
  and abs(payment_total - order_value) > 1.00
