output "datasets" {
  value = concat([for d in google_bigquery_dataset.layer : d.dataset_id], [google_bigquery_dataset.ci.dataset_id])
}

output "dbt_runner_email" {
  value = google_service_account.dbt_runner.email
}

output "bq_location" {
  value = var.bq_location
}

output "loader_email" {
  value = google_service_account.loader.email
}

output "workload_identity_provider" {
  description = "Value for the GCP_WIF_PROVIDER repository variable in GitHub."
  value       = google_iam_workload_identity_pool_provider.github.name
}

output "dbt_artifacts_bucket" {
  value = google_storage_bucket.dbt_artifacts.name
}

output "direct_pii_policy_tag" {
  description = "Policy tag set on the direct PII columns of raw.users (scripts/tag_pii.ps1)."
  value       = google_data_catalog_policy_tag.direct_pii.name
}
