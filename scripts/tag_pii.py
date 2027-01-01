"""v0.9: set the direct-PII policy tag on raw.users, then check it.

The column list is not repeated here: it is read from dbt/models/staging/_sources.yml
(columns with config.meta.pii = direct), so the dbt inventory stays the only list.

load_raw.ps1 recreates raw.users (CREATE OR REPLACE), which drops policy tags, so this
runs after every load. It exits with an error if, afterwards, the tagged columns are not
exactly the direct columns of the inventory.

Runs with your own Google login (application-default credentials), not as a pipeline
identity: raw-loader and dbt-runner are not allowed to change policy tags.

Usage (from the repo root):
  python scripts/tag_pii.py --policy-tag (terraform -chdir=infra output -raw direct_pii_policy_tag)
"""

import argparse
import sys
from pathlib import Path

import yaml
from google.cloud import bigquery

PROJECT = "ecom-elt-platform"
TABLE = f"{PROJECT}.raw.users"
SOURCES = Path(__file__).resolve().parent.parent / "dbt" / "models" / "staging" / "_sources.yml"


def direct_columns(sources_file: Path, table_name: str = "users") -> set[str]:
    doc = yaml.safe_load(sources_file.read_text(encoding="utf-8"))
    for source in doc["sources"]:
        for table in source.get("tables", []):
            if table["name"] != table_name:
                continue
            cols = set()
            for col in table.get("columns", []):
                meta = (col.get("config") or {}).get("meta") or col.get("meta") or {}
                if meta.get("pii") == "direct":
                    cols.add(col["name"])
            return cols
    raise SystemExit(f"{table_name} not found in {sources_file}")


def with_tags(schema: list, columns: set[str], tag: str) -> list:
    out = []
    for field in schema:
        api = field.to_api_repr()
        if field.name in columns:
            api["policyTags"] = {"names": [tag]}
        out.append(bigquery.SchemaField.from_api_repr(api))
    return out


def tagged_columns(schema: list, tag: str) -> set[str]:
    return {f.name for f in schema if f.policy_tags is not None and tag in (f.policy_tags.names or [])}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--policy-tag", required=True, help="terraform output direct_pii_policy_tag")
    args = parser.parse_args()

    wanted = direct_columns(SOURCES)
    client = bigquery.Client(project=PROJECT)
    table = client.get_table(TABLE)

    missing = wanted - {f.name for f in table.schema}
    if missing:
        print(f"ERROR: inventory lists columns that raw.users does not have: {sorted(missing)}")
        return 1

    table.schema = with_tags(table.schema, wanted, args.policy_tag)
    client.update_table(table, ["schema"])

    # Check what BigQuery now reports, not what was sent.
    actual = tagged_columns(client.get_table(TABLE).schema, args.policy_tag)
    if actual != wanted:
        print(f"ERROR: tagged {sorted(actual)}, expected {sorted(wanted)}")
        return 1
    print(f"OK: {len(actual)} direct PII column(s) tagged in raw.users: {', '.join(sorted(actual))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
