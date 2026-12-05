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

## Decisions

- **BigQuery location `US`.** The source dataset is in `US`, and one query can only use datasets in one location.
- **Least privilege per dataset.** dbt can read `raw` but not change it; write access is granted per dataset, not project-wide.
- **Local Terraform state in v0.1.** A GCS backend needs a bucket that exists before it can hold state; it comes in a later release.

## Run

```bash
cd infra
cp terraform.tfvars.example terraform.tfvars   # fill in billing_account_id
terraform init
terraform plan
terraform apply
```

## Roadmap

- v0.2: load `thelook_ecommerce` into `raw`, dbt staging → marts, incremental models, bytes scanned measured before/after partitioning
- v0.3: GitHub Actions with slim CI and keyless auth (Workload Identity Federation)
- v0.4: query cost limits, measured spend, tested `terraform destroy`
