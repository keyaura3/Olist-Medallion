-- Completeness check: every distinct order key landed in bronze must exist
-- in silver. Catches incremental-filter bugs that silently drop data.
select r.order_id
from (select distinct order_id from {{ source('raw', 'orders') }}) r
left join {{ ref('stg_orders') }} s using (order_id)
where s.order_id is null
