"""Export leakage-safe training data for the return-prediction model.

Only columns known at order time are exported. item_status is used
only to build the target (is_returned) and to keep items whose outcome
is final (complete or returned). Status values are compared in lower
case, because the source stores them in lower case.
"""

import os
from pathlib import Path

from google.cloud import bigquery

PROJECT = os.environ.get("GCP_PROJECT", "ecom-elt-platform")
OUTPUT = Path(__file__).parent / "data" / "training.csv"
MAX_BYTES = 100 * 1024 * 1024  # 100 MB safety cap per query

STATUS_SQL = f"""
SELECT item_status, COUNT(*) AS n
FROM `{PROJECT}.marts.fct_order_items`
GROUP BY item_status
ORDER BY n DESC
"""

TRAINING_SQL = f"""
SELECT
  order_item_id,
  category,
  department,
  sale_price,
  product_cost,
  created_at,
  IF(LOWER(item_status) = 'returned', 1, 0) AS is_returned
FROM `{PROJECT}.marts.fct_order_items`
WHERE LOWER(item_status) IN ('complete', 'returned')
"""


def run(client: bigquery.Client, sql: str):
    config = bigquery.QueryJobConfig(maximum_bytes_billed=MAX_BYTES)
    return client.query(sql, job_config=config).to_dataframe(
        create_bqstorage_client=False
    )


def main() -> None:
    client = bigquery.Client(project=PROJECT)

    print("Status counts in fct_order_items:")
    print(run(client, STATUS_SQL).to_string(index=False))

    df = run(client, TRAINING_SQL)
    if df.empty:
        raise SystemExit("No training rows. Check the status filter.")

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    df.to_csv(OUTPUT, index=False)

    print(f"\nRows exported: {len(df):,}")
    print(f"Return rate: {df['is_returned'].mean():.2%}")
    print(f"Date range: {df['created_at'].min()} -> {df['created_at'].max()}")
    print(f"Saved to: {OUTPUT}")


if __name__ == "__main__":
    main()