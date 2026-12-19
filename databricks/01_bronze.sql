-- Bronze: the raw Parquet files as Delta tables, one per source table.
-- No cleaning here. Two load columns are added:
--   _source_file  which file each row came from
--   _ingested_at  when it was loaded
-- CREATE OR REPLACE makes a re-run replace the table, not append to it.

CREATE OR REPLACE TABLE workspace.ecom.bronze_orders AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM read_files('/Volumes/workspace/ecom/raw_files/orders.parquet', format => 'parquet');

CREATE OR REPLACE TABLE workspace.ecom.bronze_order_items AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM read_files('/Volumes/workspace/ecom/raw_files/order_items.parquet', format => 'parquet');

CREATE OR REPLACE TABLE workspace.ecom.bronze_products AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM read_files('/Volumes/workspace/ecom/raw_files/products.parquet', format => 'parquet');

CREATE OR REPLACE TABLE workspace.ecom.bronze_users AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM read_files('/Volumes/workspace/ecom/raw_files/users.parquet', format => 'parquet');

-- Check: must equal the same query on BigQuery raw (19 Dec 2026 snapshot:
-- order_items 181,018 / orders 125,277 / products 29,120 / users 100,000 -> 4 of 4 matched).
SELECT 'orders' AS t, COUNT(*) AS n FROM workspace.ecom.bronze_orders
UNION ALL SELECT 'order_items', COUNT(*) FROM workspace.ecom.bronze_order_items
UNION ALL SELECT 'products', COUNT(*) FROM workspace.ecom.bronze_products
UNION ALL SELECT 'users', COUNT(*) FROM workspace.ecom.bronze_users
ORDER BY t;
