{#
  v0.9: runs at the end of every dbt run/build (on-run-end in dbt_project.yml).
  Reads the column names tagged meta.pii = direct in the sources, then checks the
  columns of every model this invocation built. If a built model has a direct PII
  column, the command fails. It checks only what this run built, so a CI run
  checks the models changed in the pull request, and production checks everything.
  Limit: it matches column names; a direct column renamed in SQL (email AS contact)
  is not caught.
#}
{% macro check_no_direct_pii(results) %}
    {% if not execute %}
        {% do return('') %}
    {% endif %}

    {% set direct = [] %}
    {% for src in graph.sources.values() %}
        {% for col in src.columns.values() %}
            {% set meta = col.get('meta') or {} %}
            {% set config_meta = (col.get('config') or {}).get('meta') or {} %}
            {% if meta.get('pii') == 'direct' or config_meta.get('pii') == 'direct' %}
                {% do direct.append(col.name | lower) %}
            {% endif %}
        {% endfor %}
    {% endfor %}

    {% set leaks = [] %}
    {% set checked = [] %}
    {% for res in results %}
        {% set node = res.node %}
        {% if node.resource_type == 'model' and res.status == 'success' and node.config.materialized != 'ephemeral' %}
            {% set rel = adapter.get_relation(database=node.database, schema=node.schema, identifier=node.alias) %}
            {% if rel is not none %}
                {% do checked.append(node.name) %}
                {% for c in adapter.get_columns_in_relation(rel) %}
                    {% if c.name | lower in direct %}
                        {% do leaks.append(node.name ~ '.' ~ c.name) %}
                    {% endif %}
                {% endfor %}
            {% endif %}
        {% endif %}
    {% endfor %}

    {% if leaks %}
        {{ exceptions.raise_compiler_error("Direct PII outside raw: " ~ (leaks | join(', '))) }}
    {% endif %}
    {{ log("PII check: " ~ (checked | length) ~ " model(s) checked against " ~ (direct | length) ~ " direct PII column name(s), none found", info=True) }}
    {% do return('') %}
{% endmacro %}
