# ecom-elt-platform

Personal portfolio project: an ELT platform on Google Cloud, with infrastructure defined in Terraform, and the same least-privilege setup on Azure (v0.8). Source data is the public `bigquery-public-data.thelook_ecommerce` dataset.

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

Not verified yet: the budget alert e-mails. Writes to `staging` and `marts` are exercised by every production deploy (v0.3.1); a full `terraform destroy` and rebuild was tested in v0.4.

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

## v0.3, done (6 Dec 2026): keyless CI on GitHub Actions

Every push runs `.github/workflows/ci.yml`:

- **terraform:** `fmt -check`, `init -backend=false`, `validate`. No cloud credentials needed.
- **dbt:** authenticates to Google Cloud **without a key** (Workload Identity Federation), runs `dbt build --target ci`, then runs a least-privilege check.

**Keyless auth.** The workflow presents GitHub's short-lived OIDC token, and Google exchanges it for a short-lived token for `dbt-runner`. No service account key exists anywhere, so there is nothing to store, leak or rotate. The provider only accepts tokens issued for this repository (`attribute_condition`), and the only identity it can act as is `dbt-runner`. Defined in Terraform: 2 APIs, the identity pool, the provider and the binding (5 resources added). The two GitHub values (`GCP_WIF_PROVIDER`, `GCP_DBT_SA`) are repository variables, not secrets: they are addresses, not credentials.

**CI builds into its own dataset.** The `ci` target writes every model into `ci`, whose tables expire after 1 day. Runs share that dataset, so they run one at a time (`concurrency`).

| Run | Result |
|---|---|
| ci #1 | green in 1m 15s; `dbt build` PASS=28, ERROR=0; `ci.fct_order_items` 181.6k rows, 11.0 MiB processed |
| ci #2 | green; least-privilege step: BigQuery answered `Access Denied: Permission bigquery.tables.create denied on dataset ecom-elt-platform:raw` |

**Least privilege, checked on every run.** After the build, CI tries to create a table in `raw` as `dbt-runner`. The step fails the run if the write succeeds, and also if the write fails for any reason other than a permission error, so a broken check cannot pass by accident. If a Terraform change ever widened `dbt-runner`'s access, CI would turn red.

Pull request runs are covered by v0.3.1 below. Pull requests from forks get no OIDC token from GitHub, so they cannot authenticate at all; this is GitHub's documented behaviour, not tested here.

## v0.3.1, done (7 Dec 2026): production deploy and slim CI

Two workflows now:

| Workflow | Trigger | What it does |
|---|---|---|
| `deploy.yml` | push to `main` | terraform checks, `dbt build --target prod` into `staging` and `marts`, then uploads `manifest.json` to a Cloud Storage bucket. The upload only runs if every model and test passed, so slim CI never compares against a broken production state. |
| `ci.yml` | pull request | downloads that manifest and runs `dbt build --select state:modified+ --defer --state prod-state` into `ci` |

`state:modified+` builds only the models changed in the pull request and everything downstream of them. `--defer` resolves every other `ref()` to the production table, so a changed model is tested against production data. Without it, those refs would point at the `ci` dataset: either missing tables (the run fails) or leftover tables from an earlier CI run (the run passes on stale data).

The bucket (`ecom-elt-platform-dbt-artifacts`, us-central1, versioned, public access blocked) and `dbt-runner`'s access to it are defined in Terraform; `dbt-runner` can read and write objects in this one bucket only.

**Measured on pull request #1** (`trim(brand)` in `stg_products`):

| | Nodes run | Models built in `ci` |
|---|---|---|
| Full build (before slim CI) | 28 (5 models, 23 tests) | all 5 |
| Slim CI | **10** (2 models, 8 tests): PASS=10 | `stg_products`, `fct_order_items` |

`stg_orders`, `stg_users` and `stg_order_items` were not built; they were read from production. The selection had been predicted offline against a production manifest before the pull request (with no change: 0 nodes; with this change: the same 10) and the run matched it. The production deploy after merging was green.

At this size the saving is in nodes, not bytes: `fct_order_items` depends on the changed model, so it was rebuilt in full (181.6k rows, 11.0 MiB), and the dbt build took 11.3 s instead of 13.4 s. Slim CI pays off when the project grows and a change touches a small part of the DAG.

Other decisions:
- **`--full-refresh` in CI.** The `ci` dataset is disposable; selected incremental models are rebuilt from scratch instead of being appended to a leftover CI table.
- **Schema changes in production are deliberate.** `fct_order_items` uses `on_schema_change='fail'`; after adding a column, production is rebuilt by starting `deploy` by hand with the `full_refresh` option.
- **No manifest yet → full build.** If the bucket is empty, CI falls back to a full build with a warning instead of failing.
- Changes go through pull requests: `ci.yml` no longer runs on pushes to `main`.

## v0.4 (part 1), done (7 Dec 2026): measured spend and a daily query cap

**What the project has actually been billed for.** `scripts/measure_spend.ps1` reads BigQuery's own job log (`INFORMATION_SCHEMA.JOBS_BY_PROJECT`, last 30 days), grouped by identity:

| Identity | Jobs | Failed | Processed | Billed |
|---|---|---|---|---|
| `dbt-runner` | 328 | 8 | 338.4 MiB | 2,870.0 MiB |
| `raw-loader` | 8 | 0 | 42.4 MiB | 52.0 MiB |
| **Total** | | | | **2,922.0 MiB** = 0.28% of the 1 TiB monthly free tier (USD 0.0174 at list price) |

- Billed is 8.5× processed: BigQuery bills at least 10 MB per query, and most of dbt-runner's jobs are small tests. At this size the cost is driven by the number of queries, not their size, which is where slim CI's 10-of-28 helps.
- raw-loader's 52.0 MiB matches the four load jobs in v0.2 (10 + 13 + 19 + 10).
- dbt-runner's 8 failed jobs are the least-privilege checks: CI tries to write `raw` once per run and must be denied.

**Daily query cap.** `maximum_bytes_billed` stops one large query; a budget only sends e-mails. Neither stops a loop of many small queries. Terraform now sets BigQuery's project-level `QueryUsagePerDay` quota to **10 GiB per day** (`google-beta` provider, `daily_query_quota_gib`). 10 GiB × 31 days stays below the 1 TiB free tier, so the free tier cannot be exceeded by queries.

Verified:
- Cloud Console shows the quota as **10,240 MiB (10 GiB)**: the API value is in MiB.
- Cap tested by lowering it to 0 for a few minutes, then restoring it with `terraform apply`:

| Query, with the cap at 0 | Result |
|---|---|
| `SELECT SUM(sale_price) FROM raw.order_items` (reads data) | **refused**: `Custom quota exceeded: Your usage exceeded the custom quota for QueryUsagePerDay` |
| `SELECT COUNT(*) FROM raw.orders` (answered from table metadata, 0 bytes) | ran: 0 bytes processed, 0 billed |

The cap counts bytes, so it stops every query that reads data; metadata-only queries cost nothing and still run.

Also fixed: `scripts/bq.ps1` showed an empty error message on Windows PowerShell 5.1; it now reads the response body. The quota error above was read with `bq query`, because the script's message was empty at the time.

Pull request #3 changed only Terraform, scripts and docs: slim CI selected **0 nodes** (`state:modified+` matched nothing) and ran no BigQuery models.

## v0.4 (part 2), done (8 Dec 2026): destroy everything, rebuild from code

The question: can the whole platform be deleted and brought back from this repository alone, without editing code?

**Prepared first (PR #4, plan: 0 to add, 4 to change, 0 to destroy):**
- `delete_contents_on_destroy = true` on all four datasets. BigQuery refuses to delete a dataset that still holds tables, so without it `terraform destroy` would have stopped halfway. Every table here is rebuilt from code.
- The Workload Identity Pool ID became a variable (`wif_pool_id`). A deleted pool keeps its ID reserved for 30 days, so the rebuild uses a new one.

**Run:**

| Step | Result | Time |
|---|---|---|
| `terraform plan` before | No changes | |
| `terraform destroy` | 30 destroyed, no errors | 2 min 24 s, including reading the plan and typing `yes` |
| `terraform apply` of a saved plan, `wif_pool_id = "github-v2"` | 30 to add (plan), applied | 44.7 s |
| GitHub variable `GCP_WIF_PROVIDER` updated to the `github-v2` provider | one manual step | |
| `scripts/load_raw.ps1` as `raw-loader` | 4 tables loaded | 52.6 s |
| `deploy` started by hand | green: authenticated keyless through the new pool, `dbt build` PASS=28, manifest published, least-privilege check passed | job 59 s |

`fct_order_items` was rebuilt in production with 181.0k rows and 11.0 MiB processed.

Kept on purpose: the GCP project and billing link, the enabled APIs (`disable_on_destroy = false`, so destroy only stops tracking them), the repository and its variables.

**The infrastructure is reproducible; the data is not, and should not be expected to be.** thelook is regenerated daily, and the reload after the rebuild did not match the load of 6 Dec:

| Table | 6 Dec | 8 Dec (after rebuild) |
|---|---|---|
| `raw.orders` | 125,112 | 125,277 |
| `raw.order_items` | 181,579 | 181,018 |
| `raw.users` | 100,000 | 100,000 |
| `raw.products` | 29,120 | 29,120 |

`order_items` went *down*: the source rewrites past rows, not only appends. So the check after a rebuild is not "same row counts as before" but "the copy matches today's source", which is what the reconciliation tests in `dbt build` verify (both passed).

## v0.5, done (8 Dec 2026): metric layer (MetricFlow)

Every business number is now defined once, in `dbt/models/marts/_semantic.yml`, on top of `fct_order_items`. Anything that reports these numbers (a dashboard, or the assistant planned for Project 5) chooses from these definitions instead of writing its own SQL.

| Metric | Definition |
|---|---|
| `net_revenue` | Sale price of items not cancelled and not returned. The default meaning of "revenue". |
| `gross_revenue` | Sale price of items not cancelled, including later returns |
| `orders` | Distinct orders with at least one item not cancelled |
| `gross_margin` | Sale price minus product cost, same items as `net_revenue` |
| `average_order_value` | `gross_revenue` / `orders`, at order time, before returns |
| `return_rate` | Returned items / items not cancelled |

Status rules: a cancelled item never became a sale, so it is excluded from every metric; a returned item was sold and refunded, so it counts in `gross_revenue` but not in `net_revenue`. A daily time spine (`metricflow_time_spine`, 2018 to 2030) lets every metric be grouped by day, week, month or year.

**Checked against independent SQL.** The metrics were queried through MetricFlow (`mf query`, by year) and compared with SQL written by hand against `raw.order_items`, which does not touch the mart or the metric definitions:

| Year | `net_revenue` | `gross_revenue` | `orders` |
|---|---|---|---|
| 2019 | 59,448.84 | 67,703.39 | 837 |
| 2020 | 213,145.62 | 241,820.45 | 2,796 |
| 2021 | 379,847.53 | 428,698.62 | 4,927 |
| 2022 | 578,858.70 | 651,379.64 | 7,505 |
| 2023 | 832,597.85 | 946,781.63 | 10,996 |
| 2024 | 1,184,587.60 | 1,341,517.61 | 15,538 |
| 2025 | 1,742,840.72 | 1,971,186.11 | 22,807 |
| 2026 | 3,118,853.93 | 3,536,242.31 | 41,186 |

Both sides gave these exact values (MetricFlow's output rounded to two decimals): 24 of 24 match. Because the two paths share nothing, the match checks the mart and the metric definitions at once. `gross_margin`, `average_order_value` and `return_rate` were compiled and validated but not yet compared with independent SQL.

**CI checks the definitions before building.** Every pull request runs `dbt parse`, `mf validate-configs --skip-dw` and `mf query --explain` for all six metrics, with no warehouse queries. Both are needed: with a dimension name misspelled on purpose inside a metric filter (`item_statuss`), `mf validate-configs` reported 0 errors, while compiling the metric failed with exit code 1. `mf` also reads the semantic manifest written by `dbt parse`; without the parse it checks the previous version.

**Measured on pull request #6:** the metric step passed (8 metrics, 1 semantic model, 0 errors), and slim CI built 3 nodes: the time spine (4.7k rows, 0 bytes processed, because `generate_date_array` reads no table) and its 2 tests. `fct_order_items` was not rebuilt: a semantic model reads the table but does not change it.

## v0.5.1, done (19 Dec 2026): Power BI dashboard

A one-page report in Power BI Desktop on `marts.fct_order_items` (Import mode, 181,018 rows).

![Power BI dashboard](bi/powerbi/dashboard.png)

- Cards: net revenue, orders, average order value, gross margin %
- Net revenue by month (line; the last month is partial) and by category (bar, gross margin % in the tooltip)
- Slicers: `item_status`, `department`

The DAX measures (`bi/powerbi/measures.dax`) use the same status rules as the v0.5 metrics: cancelled items are excluded everywhere; returned items count in gross revenue, orders and AOV, but not in net revenue or gross margin. Each measure filters with `KEEPFILTERS`, so the `item_status` slicer still narrows it instead of being overridden.

**Checked against BigQuery.** After a refresh, with no slicer selected, the report was compared with a SQL query on the same table and the same status rules (`bi/powerbi/reconciliation.sql`), on 19 Dec 2026:

| Value | Power BI | BigQuery SQL |
|---|---|---|
| Rows | 181,018 | 181,018 |
| Net revenue | $8,110,181 | 8,110,180.80 |
| Gross revenue | $9,185,330 | 9,185,329.77 |
| Orders | 106,457 | 106,457 |
| AOV | $86.28 | 86.28 |
| Gross margin % | 51.9% | 0.5188 |

6 of 6 match at the precision the report displays (revenue to the dollar, AOV to the cent, margin to 0.1 point). The row count shows the import kept every row. Both sides read the same mart, so this checks the import and the DAX measures, not the mart itself; the mart is checked by the reconciliation tests in `dbt build` and by the independent SQL in v0.5. The net revenue total also equals the sum of the v0.5 yearly `net_revenue` values (8,110,180.79; the 0.01 gap comes from rounding each year).

Files: `bi/powerbi/ecom_dashboard.pbix` (Power BI Desktop; the file holds the imported data, so it opens without access to the project, and a refresh needs BigQuery access), `bi/powerbi/dashboard.png`, `bi/powerbi/measures.dax`, `bi/powerbi/reconciliation.sql`.

## v0.5.2, done (19 Dec 2026): Databricks port (Delta Lake, bronze / silver / gold)

The same raw data, rebuilt on Databricks (Free Edition, serverless compute) as Delta tables and reconciled with BigQuery. Everything lives under the schema `workspace.ecom`; the code is in `databricks/`.

| Step | File | What it does |
|---|---|---|
| Export | `databricks/export_raw.py` | Reads the four `raw` tables as `dbt-runner` through the table read API (no query job, nothing billed) and writes Parquet. Stops if the rows written differ from the table's row count. The files go into the volume `workspace.ecom.raw_files`. |
| Setup | `databricks/00_setup.sql` | Schema and volume. |
| Bronze | `databricks/01_bronze.sql` | One Delta table per source table, not cleaned, plus `_source_file` and `_ingested_at`. |
| Silver | `databricks/02_silver.sql` | The same rules as the dbt staging models (for example `lower(status)`), loaded with `MERGE`. The status rule is a `CHECK` constraint on the table. |
| Gold | `databricks/03_gold.sql` | `fct_order_items` as in dbt, with liquid clustering on `(item_status, product_id)`, the reconciliation query and a recovery drill. |

**Checks, run on 19 Dec 2026**

Bronze against BigQuery `raw`, same snapshot: 4 of 4 tables match.

| Table | BigQuery `raw` | Delta bronze |
|---|---|---|
| order_items | 181,018 | 181,018 |
| orders | 125,277 | 125,277 |
| products | 29,120 | 29,120 |
| users | 100,000 | 100,000 |

Silver `MERGE`, read from the table history (`DESCRIBE HISTORY`):

| Version | Operation | Inserted | Updated | Deleted |
|---|---|---|---|---|
| 2 | MERGE | 181,018 | 0 | 0 |
| 3 | MERGE (same input) | 0 | 0 | 0 |
| 4 | MERGE (same input) | 0 | 0 | 0 |

Unchanged rows are matched but not rewritten, so a re-run with the same input changes nothing. Silver checks: 0 duplicate IDs, 0 null IDs, 0 unknown statuses. Inserting an item with status `refunded` was rejected by the constraint (`DELTA_VIOLATE_CONSTRAINT_WITH_VALUES`), so the row never reached the table.

Gold against BigQuery `marts.fct_order_items`, the same query with the same status rules: 6 of 6 match exactly, and they are the values the Power BI report shows (v0.5.1). 0 items without a product cost.

| Value | BigQuery mart | Delta gold |
|---|---|---|
| Rows | 181,018 | 181,018 |
| Net revenue | 8,110,180.80 | 8,110,180.80 |
| Gross revenue | 9,185,329.77 | 9,185,329.77 |
| Orders | 106,457 | 106,457 |
| AOV | 86.28 | 86.28 |
| Gross margin % | 0.5188 | 0.5188 |

**Recovery drill.** A deliberate bad write: `DELETE` of every returned item in gold (18,047 rows), then the reconciliation, then `RESTORE TABLE ... TO VERSION AS OF 0`.

| Value | Before | After the delete | After the restore |
|---|---|---|---|
| Rows | 181,018 | 162,971 | 181,018 |
| Net revenue | 8,110,180.80 | 8,110,180.80 | 8,110,180.80 |
| Gross revenue | 9,185,329.77 | 8,110,180.80 | 9,185,329.77 |
| Orders | 106,457 | 93,921 | 106,457 |
| AOV | 86.28 | 86.35 | 86.28 |
| Gross margin % | 0.5188 | 0.5188 | 0.5188 |

Net revenue and gross margin did not move, because returned items are not part of them, and AOV moved by only 0.07. The row count, gross revenue and orders caught the loss. This is why the reconciliation compares several values, including the row count, and not only the headline metric.

**BigQuery and Delta, side by side**

| | BigQuery (dbt) | Databricks (Delta) |
|---|---|---|
| Incremental load | `insert_overwrite`: the latest monthly partitions are rebuilt | `MERGE` on `order_item_id`: insert new, update changed, delete items that left the source; unchanged rows untouched |
| Layout | partitioned by month, clustered by `(item_status, product_id)` | liquid clustering on the same columns; no partitions at 181k rows |
| Status rule | `accepted_values` test in staging; a failure stops the build | `CHECK` constraint; the write itself is rejected |
| Undoing a bad write | rebuild from code (v0.4) | `RESTORE` to an earlier version from the table history |

Not done here: the dbt project does not run on Databricks. The mart uses BigQuery-specific SQL (`insert_overwrite`, `_dbt_max_partition`), so running it through `dbt-databricks` needs adapter-specific macros. The port runs as SQL in a notebook, not on a schedule, and on Databricks Free Edition, not on Azure Databricks.

## v0.6–v0.7, done (20 Dec 2026): model serving and tracking

A return-prediction model, served with FastAPI in Docker (v0.6) and tracked in MLflow with promotion by alias (v0.7). Full details: [ml/README.md](ml/README.md).

- Training data: 63,321 completed or returned order items exported from the mart; time-based split (last 20% as test), features known at order time only
- The model is a deliberate baseline: test ROC AUC is about 0.50, so it does not predict returns. This layer is about tracking, packaging, validation, testing and deployment, not accuracy
- API: `/health`, `/ready` (503 until a model is loaded) and `/predict`, which returns the model version with every answer; invalid input gets 422
- Image: non-root user, MLflow kept out of the serving image; local latency over 1,000 sequential requests: p50 6 ms, p95 8 ms
- CI on every pull request that touches `ml/`: 9 API tests, then a container smoke test (`/ready`, non-root check, one prediction); a deliberately broken commit turned it red and the revert turned it green
- MLflow: three runs logged with parameters, metrics and git commit; the best run is registered, and moving the `champion` alias from version 1 to 2 changed the served model with no code change

## v0.8–v0.8.1, done (28–29 Dec 2026): Azure and keyless CI on Azure

The same approach on Azure, in Terraform: ADLS Gen2 storage with `raw` and `restricted` containers, a Key Vault with RBAC and two fake secrets, and a user-assigned managed identity for the application. Full details: [infra/azure/README.md](infra/azure/README.md).

- The identity has two roles, each on the narrowest scope: Storage Blob Data Contributor on the `raw` container, Key Vault Secrets User on the `app-db-password` secret
- Tested with the identity's own sign-in: writing `raw` and reading `app-db-password` succeed; listing `restricted` and reading `admin-api-key` are refused (`ForbiddenByRbac`)
- `terraform destroy` removed all 12 resources; rebuilt from code (06:11) with the same four results
- v0.8.1: GitHub Actions signs in as the application identity with OIDC (federated credential, `main` only), no stored secret, and runs the same four checks on every change to `infra/azure/`. A refusal passes only with the expected reason, so a typo in a name does not count as a pass
- The first two CI runs failed for real reasons: the token's subject carries owner and repository IDs (AADSTS700213), and GitHub's `bash -e` ended the step on an expected refusal. Both are fixed; run #3 and later pass 4 of 4

## Decisions

- **BigQuery location `US`.** The source dataset is in `US`, and one query can only use datasets in one location.
- **Least privilege per dataset.** dbt can read `raw` but not change it; write access is granted per dataset, not project-wide.
- **Separate loader identity (v0.2).** `raw-loader` writes `raw` and nothing else; dbt reads `raw` and cannot change it.
- **Everything rebuildable (v0.4).** Datasets are deleted with their contents on destroy, because every table can be recreated from code; the identity pool ID is a variable because deleted pool IDs stay reserved for 30 days.
- **Cost brake that stops, not warns (v0.4).** Project-wide daily query quota in Terraform, on top of per-query `maximum_bytes_billed` and the budget alert.
- **Keyless CI (v0.3).** GitHub Actions authenticates through Workload Identity Federation, restricted to this repository, as `dbt-runner`: no service account key exists.
- **Local runs use the pipeline identities.** The developer impersonates `raw-loader` / `dbt-runner` (grant defined in Terraform), so a local run has exactly the pipeline's permissions.
- **Metrics defined once (v0.5).** Business metrics live in dbt's semantic layer, not in each report's SQL; cancelled items are never revenue, returned items are gross but not net revenue.
- **One set of status rules (v0.5.1).** The Power BI measures repeat the metric layer's rules instead of inventing their own, so a number means the same thing in the dashboard, in MetricFlow and in SQL.
- **A port, checked like a release (v0.5.2).** Databricks runs on the same raw snapshot with the same rules, so it is checked by reconciliation against BigQuery, not by eye.
- **Serving image without MLflow (v0.7).** Promotion exports the champion model to a file; the API loads that file, so the image stays small and does not depend on the tracking server.
- **Azure CI checks access, it does not deploy (v0.8.1).** It signs in as the application's own identity, so CI has exactly the application's two roles and proves them on every run; `terraform plan` in CI waits for a remote backend.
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

Rebuilding after `terraform destroy`: set a new `wif_pool_id` in `terraform.tfvars` (a deleted pool ID stays reserved for 30 days), apply, update the `GCP_WIF_PROVIDER` repository variable from the `workload_identity_provider` output, run `load_raw.ps1`, then start the `deploy` workflow by hand.

dbt (from the repository root):

```powershell
python -m venv .venv; .\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
cd dbt
dbt build --profiles-dir .
```

Metrics (from `dbt`, after `dbt build` or `dbt parse`):

```powershell
$env:DBT_PROFILES_DIR = "."
mf validate-configs --skip-dw
mf query --metrics net_revenue,gross_revenue,orders --group-by metric_time__year --order metric_time__year
```

## Roadmap

- v0.2 (done): load into partitioned `raw`, dbt staging → incremental mart, partition pruning and incremental scans measured, mutation-tested reconciliation
- v0.3 (done): GitHub Actions CI with keyless auth (Workload Identity Federation), dbt build in an isolated dataset, least-privilege check on every run
- v0.3.1 (done): production deploy on push to `main`, slim CI on pull requests (`state:modified+ --defer`), measured 10 of 28 nodes
- v0.4 (part 1, done): measured spend, 10 GiB daily query cap (tested)
- v0.4 (part 2, done): `terraform destroy` (30 resources) and rebuild from code, measured, with production restored through CI
- v0.5 (done): metric layer with six metrics in MetricFlow, checked against independent SQL (24 of 24 values), validated and compiled in CI
- v0.5.1 (done): one-page Power BI dashboard on the mart, checked against BigQuery SQL (6 of 6 values)
- v0.5.2 (done): Databricks port on Delta Lake (bronze / silver / gold), reconciled with BigQuery (4 of 4 row counts, 6 of 6 values), idempotent `MERGE`, a `CHECK` constraint and a time-travel recovery drill
- v0.6 (done): baseline return model served with FastAPI in a non-root Docker image, API tests and a container smoke test in CI
- v0.7 (done): MLflow tracking and model registry, promotion by alias with no code change
- v0.8 (done): Azure in Terraform (ADLS Gen2, Key Vault, managed identity), least privilege tested with the identity's own sign-in, destroy and rebuild
- v0.8.1 (done): keyless CI on Azure (GitHub OIDC), the same four access checks on every change to `main`
- Next: an assistant that answers questions only by choosing from these metrics, scored with an eval set (Project 5, separate repository); remote Terraform state in Cloud Storage