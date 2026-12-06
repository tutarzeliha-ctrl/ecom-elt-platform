# ecom-elt-platform

Personal portfolio project: an ELT platform on Google Cloud, with infrastructure defined in Terraform. Source data is the public `bigquery-public-data.thelook_ecommerce` dataset.

## Status

**v0.1, done (6 Dec 2026): infrastructure foundation (Terraform)**

- APIs: BigQuery, IAM, Resource Manager, Billing Budgets, Service Usage
- BigQuery datasets `raw`, `staging`, `marts`, and `ci` (CI tables expire after 1 day)
- Service account `dbt-runner`: may run jobs, read `raw`, write `staging` / `marts` / `ci` only
- Monthly budget with alerts at 50%, 90% and 100% (alerts only; a budget does not stop spending)

## Verification (v0.1)

Run on 6 December 2026, from Windows with google provider 7.46.2.

- `terraform plan`: 16 to add, 0 to change, 0 to destroy. The plan was saved (`-out tfplan`) and that exact plan applied: 16 added, 0 changed, 0 destroyed.
- **Least privilege, tested with the service account's own identity** (`scripts/verify_least_privilege.ps1`, via service account impersonation). Creating an empty table as `dbt-runner`:

| Dataset | Result |
|---|---|
| `raw` | denied (HTTP 403) |
| `ci` | created |

The test table in `ci` expires with the dataset's 1-day default.

- The first attempt returned **401** for both datasets. Cause: the token request ran before the temporary `serviceAccountTokenCreator` grant had propagated, so the calls were sent without a token. 401 means "not authenticated", not "not allowed", so that run said nothing about the dataset permissions. The script now stops when it gets no token. The grant was removed again after the test.

Not verified yet: writes to `staging` and `marts` (same role as `ci`), the budget alert e-mails, and a full `terraform destroy` (planned for v0.4).

## v0.2, done (6 Dec 2026): load, partitioning, dbt on BigQuery

**Load (6 Dec 2026).** `scripts/load_raw.ps1` copies four tables from `thelook_ecommerce` into `raw`, running as `raw-loader`, the only identity that can write `raw`. Every row gets a `_loaded_at` timestamp; thelook is regenerated daily, so counts differ between loads.

| Table | Rows | Billed for the load |
|---|---|---|
| `raw.orders` | 125,112 | 10.0 MB |
| `raw.order_items` | 181,579 | 13.0 MB |
| `raw.users` | 100,000 | 19.0 MB |
| `raw.products` | 29,120 | 10.0 MB |

Two loads billed exactly 10.0 MB: BigQuery bills at least 10 MB per table read, so these were most likely smaller than the minimum.

**Partitioning, measured** (`scripts/measure_partitioning.ps1`, dry runs as `dbt-runner`). The same query (items and revenue by status) on `order_items`:

| Query | Bytes processed |
|---|---|
| Public table, one month (not partitioned) | 4,765,637 (4.5 MB) |
| Raw copy, all months | 3,313,005 (3.2 MB) |
| Raw copy, one month (partition pruning) | 81,872 (0.1 MB) |

- One month on the partitioned copy scans **58× less** than the same query on the unpartitioned table.
- The unfiltered query scans *less* than the filtered one on the public table: the filter makes BigQuery read the `created_at` column too. The difference, 1,452,632 bytes, is exactly 181,579 rows × 8 bytes per timestamp.
- At this size every query is still billed at the 10 MB minimum, so the saving here is a proof of pruning, not a cost saving. It becomes money once tables grow past that floor.
- Monthly, not daily, partitions: daily partitions would hold a few hundred rows each, and one job can create at most 4,000 partitions.

**dbt on BigQuery** (`dbt/`, run as `dbt-runner` through impersonation; 1 GB `maximum_bytes_billed` per query).

- Staging: 4 views over `raw`. Names, e-mail and street address stay in `raw`.
- Mart: `fct_order_items`, one row per order item with product cost and gross margin. Incremental with `insert_overwrite` on monthly partitions: each run replaces the latest month plus one month of lookback, so a re-run gives the same table.
- Tests: 23, including two reconciliations: `orders.num_of_item` equals the rows in `order_items` for every order, and the mart holds exactly the rows and revenue of staging.
- `dbt build`: PASS=28, ERROR=0 (5 models, 23 tests).

| `fct_order_items` run | Result |
|---|---|
| First run (full build) | 181.6k rows, 11.0 MiB processed |
| Second run (incremental, two monthly partitions) | 2.9 MiB processed |

The incremental figure includes reading the full `products` table on every run, and at this size every query is still billed at the 10 MB minimum.

**Mutation test: does the reconciliation test catch a real bug?** The incremental filter is cut to the first day of a month because `insert_overwrite` replaces a partition with exactly the rows selected; a filter starting mid-month would delete the first days of that month. To check the test, that truncation was removed on purpose:

| Step | Result |
|---|---|
| Broken model, incremental run | succeeded (`OK`, 2.7 MiB processed) |
| Reconciliation test | **FAIL** (1 result row: mart and staging differ) |
| Restored model, `--full-refresh`, tests | PASS (5 of 5) |

The run itself reported success; only the reconciliation test showed the data was wrong. The number of lost rows was not recorded.

**Pinned versions.** An unpinned `pip install dbt-bigquery` resolved a pre-release dbt-core 1.13, which left behind a `dbt-state` plugin that tried to open a browser login on every run. `requirements.txt` now pins dbt-core 1.12.8 and dbt-bigquery 1.12.5.

## Decisions

- **BigQuery location `US`.** The source dataset is in `US`, and one query can only use datasets in one location.
- **Least privilege per dataset.** dbt can read `raw` but not change it; write access is granted per dataset, not project-wide.
- **Separate loader identity (v0.2).** `raw-loader` writes `raw` and nothing else; dbt reads `raw` and cannot change it.
- **Local runs use the pipeline identities.** The developer impersonates `raw-loader` / `dbt-runner` (grant defined in Terraform), so a local run has exactly the pipeline's permissions.
- **Local Terraform state in v0.1.** A GCS backend needs a bucket that exists before it can hold state; it comes in a later release.

## Run

```bash
cd infra
cp terraform.tfvars.example terraform.tfvars   # fill in billing_account_id and developer_email
terraform init
terraform plan -out tfplan
terraform apply tfplan
```

Then, from the repository root in PowerShell (wait a few minutes after the first apply for the impersonation grants to propagate):

```powershell
.\scripts\load_raw.ps1                # CREATE OR REPLACE: reloads raw from the public dataset
.\scripts\measure_partitioning.ps1    # dry runs only, free
```

dbt (from the repository root):

```powershell
python -m venv .venv; .\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
cd dbt
dbt build --profiles-dir .
```

## Roadmap

- v0.2 (done): load into partitioned `raw`, dbt staging → incremental mart, partition pruning and incremental scans measured, mutation-tested reconciliation
- v0.3: GitHub Actions with slim CI and keyless auth (Workload Identity Federation)
- v0.4: query cost limits, measured spend, tested `terraform destroy`
