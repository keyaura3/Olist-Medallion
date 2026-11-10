{{ config(materialized='table') }}

-- Raw geolocation has ~1M GPS samples with many rows per zip prefix.
-- Collapse to one row per prefix: median coordinates (robust to outliers)
-- and the most common city/state spelling.

with source as (
    select
        lpad(trim(geolocation_zip_code_prefix), 5, '0')  as zip_code_prefix,
        try_to_double(geolocation_lat)                   as lat,
        try_to_double(geolocation_lng)                   as lng,
        lower(trim(geolocation_city))                    as city,
        upper(trim(geolocation_state))                   as state
    from {{ source('raw', 'geolocation') }}
    -- drop points outside Brazil's bounding box (known bad samples)
    where try_to_double(geolocation_lat) between -34 and 6
      and try_to_double(geolocation_lng) between -74 and -34
)

select
    zip_code_prefix,
    median(lat)        as latitude,
    median(lng)        as longitude,
    mode(city)         as city,
    mode(state)        as state,
    count(*)           as sample_count
from source
group by zip_code_prefix
