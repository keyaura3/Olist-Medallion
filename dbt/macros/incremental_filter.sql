{#
  Standard incremental predicate for silver models: only read bronze rows
  that landed after the newest row already in this model.
#}
{% macro incremental_filter(loaded_at_column='_loaded_at') -%}
    {%- if is_incremental() -%}
    where {{ loaded_at_column }} > (
        select coalesce(max({{ loaded_at_column }}), '1900-01-01'::timestamp_ltz) from {{ this }}
    )
    {%- endif -%}
{%- endmacro %}
