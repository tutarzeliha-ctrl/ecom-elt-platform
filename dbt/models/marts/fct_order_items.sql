{#
  One row per order item, with product cost and gross margin.

  Incremental, insert_overwrite: each run REPLACES whole monthly partitions instead of
  merging row by row, so re-running is idempotent (same input -> same table).
  raw is reloaded in full, so recent rows can change (status, returns): every run
  rebuilds the latest month plus `lookback_months` before it.
  The filter is cut to the first day of a month on purpose: insert_overwrite replaces
  a partition with exactly the rows selected, so a filter starting mid-month would
  silently delete the first days of that month.
#}
{{ config(
    materialized = 'incremental',
    incremental_strategy = 'insert_overwrite',
    partition_by = {'field': 'created_at', 'data_type': 'timestamp', 'granularity': 'month'},
    cluster_by = ['item_status', 'product_id'],
    on_schema_change = 'fail'
) }}

with items as (
    select *
    from {{ ref('stg_order_items') }}
    {% if is_incremental() %}
    where created_at >= timestamp(
        date_trunc(date_sub(date(_dbt_max_partition), interval {{ var('lookback_months', 1) }} month), month)
    )
    {% endif %}
),

products as (
    select product_id, category, department, cost
    from {{ ref('stg_products') }}
)

select
    i.order_item_id,
    i.order_id,
    i.user_id,
    i.product_id,
    p.category,
    p.department,
    i.item_status,
    i.created_at,
    i.sale_price,
    p.cost                    as product_cost,
    i.sale_price - p.cost     as gross_margin
from items i
left join products p using (product_id)
