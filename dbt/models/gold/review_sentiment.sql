{{
  config(
    materialized='incremental',
    unique_key='review_key',
    enabled=var('enable_cortex')
  )
}}

-- AI layer: Snowflake Cortex runs inside Snowflake, so review text never
-- leaves the platform. Reviews are Portuguese, so translate first, then
-- score sentiment (-1 to 1). Incremental + a per-run limit keep credits low:
--   dbt build --select review_sentiment --vars '{enable_cortex: true, cortex_review_limit: 2000}'

with to_score as (
    select review_key, review_id, order_id, review_score, review_created_at, review_comment_message
    from {{ ref('stg_order_reviews') }}
    where review_comment_message is not null
      and length(review_comment_message) >= 4
    {% if is_incremental() %}
      and review_key not in (select review_key from {{ this }})
    {% endif %}
    order by review_created_at desc
    limit {{ var('cortex_review_limit') }}
),

translated as (
    select
        *,
        snowflake.cortex.translate(review_comment_message, 'pt', 'en') as review_comment_en
    from to_score
),

scored as (
    select
        *,
        snowflake.cortex.sentiment(review_comment_en) as sentiment_score
    from translated
)

select
    review_key,
    review_id,
    order_id,
    review_score,
    review_created_at,
    review_comment_message,
    review_comment_en,
    sentiment_score,
    case
        when sentiment_score >= 0.3  then 'positive'
        when sentiment_score <= -0.3 then 'negative'
        else 'neutral'
    end                                            as sentiment_label,
    -- stars and text disagree: worth a human look
    (review_score >= 4 and sentiment_score <= -0.3)
      or (review_score <= 2 and sentiment_score >= 0.3) as is_score_text_mismatch,
    current_timestamp()                            as scored_at
from scored
