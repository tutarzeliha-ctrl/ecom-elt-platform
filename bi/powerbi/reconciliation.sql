-- Reconciliation for the Power BI dashboard (bi/powerbi/ecom_dashboard.pbix).
-- Same table and the same status rules as the DAX measures and the MetricFlow metrics:
--   cancelled: excluded everywhere
--   returned:  in gross revenue, orders and AOV; not in net revenue or gross margin
-- Compare with the report after a refresh, with no slicer selected.
SELECT
  COUNT(*) AS row_count,
  ROUND(SUM(IF(item_status NOT IN ('cancelled', 'returned'), sale_price, 0)), 2) AS net_revenue,
  ROUND(SUM(IF(item_status != 'cancelled', sale_price, 0)), 2) AS gross_revenue,
  COUNT(DISTINCT IF(item_status != 'cancelled', order_id, NULL)) AS orders,
  ROUND(SAFE_DIVIDE(SUM(IF(item_status != 'cancelled', sale_price, 0)),
                    COUNT(DISTINCT IF(item_status != 'cancelled', order_id, NULL))), 2) AS aov,
  ROUND(SAFE_DIVIDE(SUM(IF(item_status NOT IN ('cancelled', 'returned'), gross_margin, 0)),
                    SUM(IF(item_status NOT IN ('cancelled', 'returned'), sale_price, 0))), 4) AS gross_margin_pct
FROM `ecom-elt-platform.marts.fct_order_items`;
