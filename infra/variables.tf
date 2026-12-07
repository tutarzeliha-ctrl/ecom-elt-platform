variable "project_id" {
  description = "GCP project that holds every resource of this platform."
  type        = string
}

variable "region" {
  description = "Default region for regional resources."
  type        = string
  default     = "us-central1"
}

variable "bq_location" {
  description = "BigQuery location. Must match the source data: bigquery-public-data.thelook_ecommerce is in US, and a query can only read and write datasets in one location."
  type        = string
  default     = "US"
}

variable "billing_account_id" {
  description = "Billing account the budget is attached to (format XXXXXX-XXXXXX-XXXXXX)."
  type        = string
}

variable "budget_amount" {
  description = "Monthly budget, in the billing account's currency. Alerts only: a budget does not stop spending."
  type        = number
  default     = 5
}

variable "ci_table_expiration_days" {
  description = "Tables in the CI dataset are deleted automatically after this many days."
  type        = number
  default     = 1
}

variable "developer_email" {
  description = "Google account that may impersonate the loader and dbt-runner service accounts for local runs."
  type        = string
}

variable "github_repository" {
  description = "owner/name of the only GitHub repository whose workflows may authenticate (keyless) as dbt-runner."
  type        = string
  default     = "tutarzeliha-ctrl/ecom-elt-platform"
}

variable "daily_query_quota_gib" {
  description = "Hard cap on BigQuery query bytes per day for the whole project, in GiB. 10 GiB x 31 days stays far below the 1 TiB monthly free tier."
  type        = number
  default     = 10
}

variable "wif_pool_id" {
  description = "Workload Identity Pool ID. A deleted pool's ID stays reserved for 30 days, so change this when rebuilding after terraform destroy."
  type        = string
  default     = "github"
}