"""Export the four raw thelook tables from BigQuery to local Parquet files.

First step of the Databricks port: the same raw data that feeds the BigQuery mart is
loaded into Delta tables, so both platforms can be reconciled on one snapshot.

- Runs AS dbt-runner (impersonation through your application-default login), like dbt,
  so it has exactly the pipeline's read access to raw.
- Uses the table read API (list_rows), not a query: no query job, no bytes billed.
- Writes to databricks/export/, which is git-ignored. The row counts it prints are the
  snapshot that the Databricks bronze tables must match.
- v0.9: columns with a policy tag (the direct PII of raw.users) are not exported.
  dbt-runner may not read them, and no Databricks model uses them. The skipped columns
  are read from the table's schema, so a newly tagged column is skipped too.

Usage (from the repo root, in the venv):
    pip install -r databricks/requirements.txt
    python databricks/export_raw.py
"""

from datetime import datetime, timezone
from pathlib import Path

import google.auth
import pyarrow.parquet as pq
from google.auth import impersonated_credentials
from google.cloud import bigquery

PROJECT = "ecom-elt-platform"
RUNNER = f"dbt-runner@{PROJECT}.iam.gserviceaccount.com"
TABLES = ["orders", "order_items", "products", "users"]
OUT = Path(__file__).parent / "export"


def client() -> bigquery.Client:
    source, _ = google.auth.default()
    creds = impersonated_credentials.Credentials(
        source_credentials=source,
        target_principal=RUNNER,
        target_scopes=["https://www.googleapis.com/auth/cloud-platform"],
    )
    return bigquery.Client(project=PROJECT, credentials=creds)


def readable(schema: list) -> tuple[list, list[str]]:
    """Columns without a policy tag, and the names of the tagged ones."""
    keep = [f for f in schema if not (f.policy_tags and f.policy_tags.names)]
    skipped = [f.name for f in schema if f not in keep]
    return keep, skipped


def main() -> None:
    bq = client()
    OUT.mkdir(exist_ok=True)
    print(f"snapshot at {datetime.now(timezone.utc):%Y-%m-%d %H:%M} UTC")
    for name in TABLES:
        table = bq.get_table(f"{PROJECT}.raw.{name}")
        fields, skipped = readable(table.schema)
        arrow = bq.list_rows(table, selected_fields=fields).to_arrow(
            create_bqstorage_client=False)
        path = OUT / f"{name}.parquet"
        pq.write_table(arrow, path)
        if arrow.num_rows != table.num_rows:
            raise SystemExit(f"{name}: wrote {arrow.num_rows} rows, table has {table.num_rows}")
        note = f"  skipped (policy tag): {', '.join(skipped)}" if skipped else ""
        print(f"{name:12s} {arrow.num_rows:>9,d} rows  {path.stat().st_size / 1e6:6.1f} MB"
              f"  -> {path.name}{note}")


if __name__ == "__main__":
    main()
