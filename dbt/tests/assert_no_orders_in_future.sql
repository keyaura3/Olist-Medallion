-- Guardrail against bad timestamps sneaking through a new drop.
select order_id, order_purchased_at
from {{ ref('stg_orders') }}
where order_purchased_at > current_timestamp()
