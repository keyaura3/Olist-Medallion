{#
  Use the custom schema name as-is (SILVER, GOLD) instead of dbt's default
  "<target_schema>_<custom_schema>". In the CI target, suffix with _CI so
  pull-request builds are isolated from dev.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- elif target.name == 'ci' -%}
        {{ custom_schema_name | trim | upper }}_CI
    {%- else -%}
        {{ custom_schema_name | trim | upper }}
    {%- endif -%}
{%- endmacro %}
