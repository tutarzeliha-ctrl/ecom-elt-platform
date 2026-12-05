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
