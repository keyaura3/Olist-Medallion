{{ config(materialized='table') }}

with source as (
    select *
    from {{ source('raw', 'sellers') }}
    qualify row_number() over (
        partition by seller_id
        order by _loaded_at desc, _source_row_number desc
    ) = 1
)

select
    seller_id,
    lpad(trim(seller_zip_code_prefix), 5, '0')   as seller_zip_code_prefix,
    lower(trim(seller_city))                     as seller_city,
    upper(trim(seller_state))                    as seller_state,
    _loaded_at
from source
