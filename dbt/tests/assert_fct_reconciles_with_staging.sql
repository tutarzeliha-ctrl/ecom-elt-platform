-- The incremental mart must hold exactly the rows and revenue of staging.
-- Catches lost partitions (a bad incremental filter) and duplicated rows (a bad join).
with stg as (
    select count(*) as rows_n, round(sum(sale_price), 2) as revenue
    from {{ ref('stg_order_items') }}
),
fct as (
    select count(*) as rows_n, round(sum(sale_price), 2) as revenue
    from {{ ref('fct_order_items') }}
)
select
    stg.rows_n  as stg_rows,
    fct.rows_n  as fct_rows,
    stg.revenue as stg_revenue,
    fct.revenue as fct_revenue
from stg cross join fct
where stg.rows_n != fct.rows_n or stg.revenue != fct.revenue
