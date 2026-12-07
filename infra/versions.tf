terraform {
  required_version = ">= 1.6"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0, < 8.0"
    }
    # Only for the BigQuery daily query quota: that resource exists only in the beta provider.
    google-beta = {
      source  = "hashicorp/google-beta"
      version = ">= 6.0, < 8.0"
    }
  }
  # v0.1 keeps state locally (infra/terraform.tfstate, not committed).
  # A GCS backend comes later: the bucket has to exist before it can hold state.
}

provider "google" {
  project = var.project_id
  region  = var.region

  # The Budgets API is called on the billing account; with user credentials it
  # needs a quota project. Charge those API calls to this project.
  user_project_override = true
  billing_project       = var.project_id
}

provider "google-beta" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}