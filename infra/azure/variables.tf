variable "subscription_id" {
  description = "Azure subscription that holds every resource of this platform."
  type        = string
}

variable "location" {
  description = "Region for all resources. West Europe refused new storage accounts for this subscription, so everything lives in Germany West Central."
  type        = string
  default     = "germanywestcentral"
}

variable "resource_group_name" {
  description = "Resource group created by Terraform. The hand-built rg-ecom-elt-learn is left alone."
  type        = string
  default     = "rg-ecom-elt-azure"
}

variable "storage_account_name" {
  description = "ADLS Gen2 account. Globally unique, 3-24 lowercase letters and digits."
  type        = string
}

variable "key_vault_name" {
  description = "Globally unique, 3-24 characters. A deleted vault keeps its name reserved for soft_delete_retention_days, so a rebuild needs a new name."
  type        = string
}

variable "identity_name" {
  description = "User-assigned managed identity the application runs as."
  type        = string
  default     = "id-ecom-elt-azure"
}

variable "soft_delete_retention_days" {
  description = "How long a deleted vault or secret can be recovered (7 to 90)."
  type        = number
  default     = 7
}

variable "github_repository" {
  description = "owner/name of the repository whose GitHub Actions may sign in as the application identity."
  type        = string
  default     = "tutarzeliha-ctrl/ecom-elt-platform"
}

variable "github_branch" {
  description = "Only workflows running on this branch get a token for the application identity."
  type        = string
  default     = "main"
}
