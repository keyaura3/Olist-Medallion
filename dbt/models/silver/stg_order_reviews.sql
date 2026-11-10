{{
  config(
    materialized='incremental',
    unique_key='review_key',
    incremental_strategy='merge',
    on_schema_change='append_new_columns'
  )
}}

-- review_id alone is not unique in Olist (one review can cover several
-- orders), so the grain is (review_id, order_id).

with source as (
    select * from {{ source('raw', 'order_reviews') }}
    {{ incremental_filter() }}
),

deduped as (
    select *
    from source
    qualify row_number() over (
        partition by review_id, order_id
        order by try_to_timestamp_ntz(review_answer_timestamp) desc nulls last,
                 _loaded_at desc, _source_row_number desc
    ) = 1
)

select
    {{ dbt_utils.generate_surrogate_key(['review_id', 'order_id']) }} as review_key,
    review_id,
    order_id,
    try_to_number(review_score)::int                         as review_score,
    nullif(trim(review_comment_title), '')                   as review_comment_title,
    -- collapse embedded newlines so downstream tools/LLMs get clean text
    nullif(trim(regexp_replace(review_comment_message, '[\\r\\n]+', ' ')), '') as review_comment_message,
    try_to_timestamp_ntz(review_creation_date)               as review_created_at,
    try_to_timestamp_ntz(review_answer_timestamp)            as review_answered_at,
    _source_file,
    _loaded_at
from deduped
