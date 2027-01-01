data "google_project" "this" {
  project_id = var.project_id
}

# ---------------------------------------------------------------- APIs
locals {
  services = [
    "bigquery.googleapis.com",
    "iam.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "billingbudgets.googleapis.com",
    "serviceusage.googleapis.com",
    "iamcredentials.googleapis.com", # v0.3: short-lived tokens for GitHub Actions
    "sts.googleapis.com",            # v0.3: exchanges GitHub's OIDC token for a Google token
    "storage.googleapis.com",        # v0.3.1: bucket for production dbt artifacts (slim CI)
    # v0.9: policy tags, for column-level access control on direct PII
    "datacatalog.googleapis.com",
    "bigquerydatapolicy.googleapis.com",
  ]
}

resource "google_project_service" "enabled" {
  for_each           = toset(local.services)
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# ---------------------------------------------------------------- BigQuery datasets
locals {
  datasets = {
    raw     = "Data copied from bigquery-public-data.thelook_ecommerce (written by the loader only)"
    staging = "dbt staging models"
    marts   = "dbt marts"
  }
}

resource "google_bigquery_dataset" "layer" {
  for_each    = local.datasets
  dataset_id  = each.key
  location    = var.bq_location
  description = each.value
  labels      = { platform = "ecom-elt", layer = each.key }

  # v0.4: lets terraform destroy remove datasets that still hold tables. Every table here
  # is rebuilt from code (load_raw.ps1, dbt), so nothing is lost that cannot be recreated.
  delete_contents_on_destroy = true

  depends_on = [google_project_service.enabled]
}

# CI builds go here; tables expire on their own, so a forgotten CI run cannot keep costing storage.
resource "google_bigquery_dataset" "ci" {
  dataset_id                  = "ci"
  location                    = var.bq_location
  description                 = "Temporary tables from CI runs"
  default_table_expiration_ms = var.ci_table_expiration_days * 24 * 60 * 60 * 1000
  labels                      = { platform = "ecom-elt", layer = "ci" }
  delete_contents_on_destroy  = true

  depends_on = [google_project_service.enabled]
}

# ---------------------------------------------------------------- Column-level access control (v0.9)
# Columns tagged meta.pii = direct in dbt (dbt/models/staging/_sources.yml) get this policy tag
# in raw.users. With access control enforced on the taxonomy, a query that reads a tagged
# column is refused unless the caller has Fine-Grained Reader on the tag. Nobody is granted
# that role here, the project owner included: no pipeline step needs these columns.
# The taxonomy's region must match the BigQuery location (US -> "us").
resource "google_data_catalog_taxonomy" "pii" {
  display_name           = "ecom-elt-pii"
  description            = "PII classes for ecom-elt-platform"
  region                 = lower(var.bq_location)
  activated_policy_types = ["FINE_GRAINED_ACCESS_CONTROL"]

  depends_on = [google_project_service.enabled]
}

resource "google_data_catalog_policy_tag" "direct_pii" {
  taxonomy     = google_data_catalog_taxonomy.pii.id
  display_name = "direct_pii"
  description  = "Identifies a person on its own (name, e-mail, street address, precise location)"
}

# ---------------------------------------------------------------- Least-privilege identity for dbt
resource "google_service_account" "dbt_runner" {
  account_id   = "dbt-runner"
  display_name = "dbt runner (reads raw, writes staging/marts/ci)"

  depends_on = [google_project_service.enabled]
}

# Can run query jobs in this project ...
resource "google_project_iam_member" "dbt_job_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.dbt_runner.email}"
}

# ... read raw, but not change it ...
resource "google_bigquery_dataset_iam_member" "dbt_reads_raw" {
  dataset_id = google_bigquery_dataset.layer["raw"].dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.dbt_runner.email}"
}

# ... and write only the datasets dbt owns.
resource "google_bigquery_dataset_iam_member" "dbt_writes" {
  for_each = {
    staging = google_bigquery_dataset.layer["staging"].dataset_id
    marts   = google_bigquery_dataset.layer["marts"].dataset_id
    ci      = google_bigquery_dataset.ci.dataset_id
  }
  dataset_id = each.value
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.dbt_runner.email}"
}

# ---------------------------------------------------------------- Loader identity (v0.2)
# The only identity that writes raw. dbt reads raw but cannot change it.
resource "google_service_account" "loader" {
  account_id   = "raw-loader"
  display_name = "raw loader (writes raw only)"

  depends_on = [google_project_service.enabled]
}

resource "google_project_iam_member" "loader_job_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.loader.email}"
}

resource "google_bigquery_dataset_iam_member" "loader_writes_raw" {
  dataset_id = google_bigquery_dataset.layer["raw"].dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.loader.email}"
}

# The developer runs the loader and dbt AS these service accounts (impersonation),
# so local runs have exactly the permissions the pipeline has. Defined here instead
# of granted by hand, so the access is visible and removed by terraform destroy.
resource "google_service_account_iam_member" "developer_impersonates" {
  for_each = {
    dbt_runner = google_service_account.dbt_runner.name
    loader     = google_service_account.loader.name
  }
  service_account_id = each.value
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "user:${var.developer_email}"
}

# ---------------------------------------------------------------- Keyless CI auth (v0.3)
# GitHub Actions gets a short-lived Google token by presenting GitHub's OIDC token.
# No service account key exists anywhere, so there is nothing to leak or rotate.
# The pool ID is a variable: a deleted pool keeps its ID reserved for 30 days, so a
# rebuild after terraform destroy needs a new ID (and the GitHub variable updated).
resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = var.wif_pool_id
  display_name              = "GitHub Actions"

  depends_on = [google_project_service.enabled]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-oidc"
  display_name                       = "GitHub OIDC"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
  }
  # Only tokens issued for this repository are accepted; any other GitHub repo is rejected.
  attribute_condition = "assertion.repository == \"${var.github_repository}\""

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

# Workflows of this repository may act as dbt-runner, and only as dbt-runner:
# CI gets the same permissions as a local dbt run (read raw, write staging/marts/ci).
resource "google_service_account_iam_member" "github_runs_dbt" {
  service_account_id = google_service_account.dbt_runner.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${var.github_repository}"
}

# ---------------------------------------------------------------- dbt artifacts (slim CI, v0.3.1)
# Production runs upload manifest.json here; pull-request runs download it to build only
# what changed (state:modified+) and read everything else from production (--defer).
resource "google_storage_bucket" "dbt_artifacts" {
  name                        = "${var.project_id}-dbt-artifacts"
  location                    = "US-CENTRAL1" # a region in Cloud Storage's free tier
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true # holds only regenerable build artifacts

  versioning {
    enabled = true
  }

  lifecycle_rule {
    condition {
      num_newer_versions = 5
    }
    action {
      type = "Delete"
    }
  }

  depends_on = [google_project_service.enabled]
}

# dbt-runner may read and write objects in this bucket only (not other buckets, not bucket settings).
resource "google_storage_bucket_iam_member" "dbt_artifacts_rw" {
  bucket = google_storage_bucket.dbt_artifacts.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.dbt_runner.email}"
}

# ---------------------------------------------------------------- Daily query cap (v0.4)
# A budget only sends e-mails, and maximum_bytes_billed only caps a single query.
# This caps the whole project per day: once reached, BigQuery refuses further queries
# until the next day (usageQuotaExceeded). Value in MiB per day.
resource "google_service_usage_consumer_quota_override" "bq_query_per_day" {
  provider       = google-beta
  project        = var.project_id
  service        = "bigquery.googleapis.com"
  metric         = urlencode("bigquery.googleapis.com/quota/query/usage")
  limit          = urlencode("/d/project")
  override_value = tostring(var.daily_query_quota_gib * 1024)
  force          = true # lowering the default (200 TiB) by more than 10% needs force

  depends_on = [google_project_service.enabled]
}

# ---------------------------------------------------------------- Budget alert
resource "google_billing_budget" "monthly" {
  billing_account = var.billing_account_id
  display_name    = "ecom-elt-platform monthly"

  budget_filter {
    projects = ["projects/${data.google_project.this.number}"]
  }

  amount {
    specified_amount {
      units = tostring(var.budget_amount)
    }
  }

  threshold_rules { threshold_percent = 0.5 }
  threshold_rules { threshold_percent = 0.9 }
  threshold_rules { threshold_percent = 1.0 }

  depends_on = [google_project_service.enabled]
}