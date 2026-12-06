{#
  Use the schema set in dbt_project.yml as the BigQuery dataset name as is
  (staging, marts), instead of dbt's default "<target>_<schema>".
  dbt-runner cannot create datasets, only write the ones Terraform created.
  Exception: the ci target writes everything into its own dataset.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none or target.name == 'ci' -%}
        {{ target.dataset }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
