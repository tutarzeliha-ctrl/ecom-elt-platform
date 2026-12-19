-- Databricks port of ecom-elt-platform: schema and volume (run once).
-- Everything lives under workspace.ecom so it does not mix with other work in the workspace.
CREATE SCHEMA IF NOT EXISTS workspace.ecom
  COMMENT 'Databricks port of ecom-elt-platform (bronze/silver/gold)';

-- Upload the four files from databricks/export/ (written by export_raw.py) into this volume.
CREATE VOLUME IF NOT EXISTS workspace.ecom.raw_files
  COMMENT 'Parquet exports of BigQuery raw, from databricks/export_raw.py';
