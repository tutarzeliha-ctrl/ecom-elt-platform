-- Silver: the same rules as the dbt staging models, kept up to date with MERGE.
-- Run the sections in order. Section 2 (MERGE) is the part that runs on every load.

-- 1. Tables (run once) -------------------------------------------------------
-- silver_order_items: created empty, with the column types of the select below.
CREATE TABLE IF NOT EXISTS workspace.ecom.silver_order_items AS
SELECT
    id                   AS order_item_id,
    order_id,
    user_id,
    product_id,
    lower(status)        AS item_status,     -- same as stg_order_items
    sale_price,
    created_at,
    shipped_at,
    delivered_at,
    returned_at,
    current_timestamp()  AS _updated_at
FROM workspace.ecom.bronze_order_items
WHERE false;

-- The status rule as a Delta CHECK constraint: a write with an unknown status fails,
-- so a bad row never lands in silver (dbt's accepted_values test checks after the build).
ALTER TABLE workspace.ecom.silver_order_items DROP CONSTRAINT IF EXISTS valid_item_status;
ALTER TABLE workspace.ecom.silver_order_items ADD CONSTRAINT valid_item_status
    CHECK (item_status IN ('processing', 'shipped', 'complete', 'cancelled', 'returned'));

-- silver_products: a small dimension, so a full rebuild is simpler than a MERGE.
CREATE OR REPLACE TABLE workspace.ecom.silver_products AS
SELECT
    id            AS product_id,
    name          AS product_name,
    trim(brand)   AS brand,                  -- same as stg_products
    category,
    department,
    cost,
    retail_price
FROM workspace.ecom.bronze_products;

-- 2. Load (run on every new bronze) ------------------------------------------
-- Inserts new items, updates items whose status, price or dates changed, and deletes
-- items that left the source (thelook rewrites past rows, so items can disappear).
-- Unchanged rows are not touched, so a second run with the same input changes 0 rows.
MERGE INTO workspace.ecom.silver_order_items AS t
USING (
    SELECT
        id             AS order_item_id,
        order_id,
        user_id,
        product_id,
        lower(status)  AS item_status,
        sale_price,
        created_at,
        shipped_at,
        delivered_at,
        returned_at
    FROM workspace.ecom.bronze_order_items
) AS s
ON t.order_item_id = s.order_item_id
WHEN MATCHED AND NOT (
        t.item_status  <=> s.item_status
    AND t.sale_price   <=> s.sale_price
    AND t.shipped_at   <=> s.shipped_at
    AND t.delivered_at <=> s.delivered_at
    AND t.returned_at  <=> s.returned_at
) THEN UPDATE SET
    t.item_status  = s.item_status,
    t.sale_price   = s.sale_price,
    t.shipped_at   = s.shipped_at,
    t.delivered_at = s.delivered_at,
    t.returned_at  = s.returned_at,
    t._updated_at  = current_timestamp()
WHEN NOT MATCHED THEN INSERT
    (order_item_id, order_id, user_id, product_id, item_status, sale_price,
     created_at, shipped_at, delivered_at, returned_at, _updated_at)
VALUES
    (s.order_item_id, s.order_id, s.user_id, s.product_id, s.item_status, s.sale_price,
     s.created_at, s.shipped_at, s.delivered_at, s.returned_at, current_timestamp())
WHEN NOT MATCHED BY SOURCE THEN DELETE;

-- 3. Checks (all four problem columns must be 0) ------------------------------
SELECT
    COUNT(*)                                           AS rows_n,
    COUNT(*) - COUNT(DISTINCT order_item_id)           AS duplicate_ids,
    COUNT_IF(order_item_id IS NULL)                    AS null_ids,
    COUNT_IF(item_status NOT IN ('processing', 'shipped', 'complete', 'cancelled', 'returned'))
                                                       AS bad_status,
    (SELECT COUNT(*) FROM workspace.ecom.silver_products) AS products_n
FROM workspace.ecom.silver_order_items;
