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
