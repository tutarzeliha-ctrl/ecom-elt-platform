terraform {
  required_version = ">= 1.6"

  required_providers {
    # 4.42 is the first release with rbac_authorization_enabled on azurerm_key_vault.
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 4.42, < 5.0"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.11, < 1.0"
    }
  }
  # State is local (infra/azure/terraform.tfstate, not committed), as in infra/ for GCP.
  # Terraform runs on my machine, not in Cloud Shell: an ephemeral Cloud Shell session
  # would lose the state file, and destroy would no longer know what it created.
}

provider "azurerm" {
  # Signs in with the Azure CLI session (az login).
  subscription_id = var.subscription_id

  # The providers this platform needs were registered by hand on day 1
  # (Storage, ManagedIdentity, KeyVault, ContainerInstance). Do not let Terraform
  # register dozens of others on every run.
  resource_provider_registrations = "none"

  features {
    key_vault {
      # Keep the soft-delete safety net: a destroyed vault stays recoverable for
      # soft_delete_retention_days. Its name stays reserved meanwhile, so a rebuild
      # uses a new key_vault_name (same idea as wif_pool_id in infra/).
      purge_soft_delete_on_destroy          = false
      purge_soft_deleted_secrets_on_destroy = false
      recover_soft_deleted_key_vaults       = false
    }
  }
}
