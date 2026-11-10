{{
  config(
    materialized='incremental',
    unique_key='event_id',
    incremental_strategy='merge',
    on_schema_change='append_new_columns'
  )
}}

-- Semi-structured -> relational. Events arrive at-least-once, so we
-- deduplicate on event_id (the source's idempotency key).

with source as (
    select * from {{ source('raw', 'order_events') }}
    {{ incremental_filter() }}
),

parsed as (
    select
        payload:event_id::string                          as event_id,
        payload:event_type::string                        as event_type,
        try_to_timestamp_ntz(payload:event_ts::string)    as event_at,
        payload:order_id::string                          as order_id,
        payload:source_system::string                     as source_system,
        payload:schema_version::int                       as schema_version,
        payload:payload:sequence::int                     as event_sequence,
        payload:payload:order_status_at_extract::string   as order_status_at_extract,
        payload:payload:customer_id::string               as customer_id,
        payload                                           as raw_payload,  -- keep for replay/debugging
        _source_file,
        _source_row_number,
        _loaded_at
    from source
)

select * exclude (_source_row_number)
from parsed
qualify row_number() over (
    partition by event_id
    order by _loaded_at, _source_file, _source_row_number
) = 1
