-- Gold: fct_order_items, the same model as dbt/models/marts/fct_order_items.sql,
-- then the same 6-value reconciliation as bi/powerbi/reconciliation.sql.

-- 1. Build ---------------------------------------------------------------------
-- BigQuery partitions the mart by month and clusters it by (item_status, product_id).
-- At 181k rows Delta does not need partitions; liquid clustering on the same two
-- columns gives the file skipping that the filters and joins use.
CREATE OR REPLACE TABLE workspace.ecom.gold_fct_order_items
CLUSTER BY (item_status, product_id)
AS
SELECT
    i.order_item_id,
    i.order_id,
    i.user_id,
    i.product_id,
    p.category,
    p.department,
    i.item_status,
    i.created_at,
    i.sale_price,
    p.cost                  AS product_cost,
    i.sale_price - p.cost   AS gross_margin
FROM workspace.ecom.silver_order_items AS i
LEFT JOIN workspace.ecom.silver_products AS p
    ON i.product_id = p.product_id;

-- 2. Reconciliation -------------------------------------------------------------
-- Status rules (same as the MetricFlow metrics and the Power BI DAX measures):
--   cancelled: excluded everywhere
--   returned:  in gross revenue, orders and AOV; not in net revenue or gross margin
-- Must match the same query on BigQuery marts.fct_order_items.
SELECT
    COUNT(*) AS row_count,
    ROUND(SUM(IF(item_status NOT IN ('cancelled', 'returned'), sale_price, 0)), 2) AS net_revenue,
    ROUND(SUM(IF(item_status != 'cancelled', sale_price, 0)), 2) AS gross_revenue,
    COUNT(DISTINCT IF(item_status != 'cancelled', order_id, NULL)) AS orders,
    ROUND(try_divide(SUM(IF(item_status != 'cancelled', sale_price, 0)),
                     COUNT(DISTINCT IF(item_status != 'cancelled', order_id, NULL))), 2) AS aov,
    ROUND(try_divide(SUM(IF(item_status NOT IN ('cancelled', 'returned'), gross_margin, 0)),
                     SUM(IF(item_status NOT IN ('cancelled', 'returned'), sale_price, 0))), 4) AS gross_margin_pct,
    COUNT_IF(product_cost IS NULL) AS missing_product_cost
FROM workspace.ecom.gold_fct_order_items;

-- 3. Recovery drill: a bad DELETE, caught by the reconciliation, undone with time travel.
-- Run on 19 Dec 2026. Results are in the comments.
--
-- DELETE FROM workspace.ecom.gold_fct_order_items WHERE item_status = 'returned';
--   -> 18,047 rows deleted (version 1)
-- Reconciliation after the delete:
--   row_count 162,971 | net_revenue 8,110,180.8 (unchanged) | gross_revenue 8,110,180.8
--   orders 93,921 | aov 86.35 | gross_margin_pct 0.5188 (unchanged)
--   Net revenue and margin did not move, because returned items are not in them.
--   Row count, gross revenue and orders caught it; AOV moved only 0.07 and looked plausible.
--
-- DESCRIBE HISTORY workspace.ecom.gold_fct_order_items;   -- version 0 = the build
-- RESTORE TABLE workspace.ecom.gold_fct_order_items TO VERSION AS OF 0;
--   -> 1 file removed, 1 file restored
-- Reconciliation after the restore: 6 of 6 values back to the BigQuery values.
