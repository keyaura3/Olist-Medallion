{{ config(materialized='table') }}

-- Reference snapshot: small, so a full rebuild is simpler than incremental.

with source as (
    select *
    from {{ source('raw', 'products') }}
    qualify row_number() over (
        partition by product_id
        order by _loaded_at desc, _source_row_number desc
    ) = 1
)

select
    product_id,
    nullif(trim(product_category_name), '')               as product_category_name,
    -- fix misspelled source headers ("lenght")
    try_to_number(product_name_lenght)::int               as product_name_length,
    try_to_number(product_description_lenght)::int        as product_description_length,
    try_to_number(product_photos_qty)::int                as product_photos_qty,
    try_to_number(product_weight_g)::int                  as product_weight_g,
    try_to_number(product_length_cm)::int                 as product_length_cm,
    try_to_number(product_height_cm)::int                 as product_height_cm,
    try_to_number(product_width_cm)::int                  as product_width_cm,
    _loaded_at
from source
