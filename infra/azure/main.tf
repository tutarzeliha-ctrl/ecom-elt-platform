data "azurerm_client_config" "current" {}

locals {
  tags = {
    project    = "ecom-elt-platform"
    managed_by = "terraform"
  }
  # Role scopes are written out so it is visible how narrow they are.
  raw_container_scope   = "${azurerm_storage_account.lake.id}/blobServices/default/containers/${azurerm_storage_container.raw.name}"
  app_db_password_scope = "${azurerm_key_vault.this.id}/secrets/${azurerm_key_vault_secret.app_db_password.name}"
}

resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.tags
}

# --- Storage: ADLS Gen2 with two containers --------------------------------------

resource "azurerm_storage_account" "lake" {
  name                            = var.storage_account_name
  resource_group_name             = azurerm_resource_group.this.name
  location                        = azurerm_resource_group.this.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  access_tier                     = "Hot"
  is_hns_enabled                  = true # hierarchical namespace = ADLS Gen2
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  tags                            = local.tags
}

# storage_account_id creates the containers through Azure Resource Manager, so Terraform
# needs no data-plane role on the account.
resource "azurerm_storage_container" "raw" {
  name                  = "raw"
  storage_account_id    = azurerm_storage_account.lake.id
  container_access_type = "private"
}

resource "azurerm_storage_container" "restricted" {
  name                  = "restricted"
  storage_account_id    = azurerm_storage_account.lake.id
  container_access_type = "private"
}

# --- The application's identity ---------------------------------------------------

resource "azurerm_user_assigned_identity" "app" {
  name                = var.identity_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  tags                = local.tags
}

# Write access to raw only. restricted gets no role, so the identity is refused there.
resource "azurerm_role_assignment" "app_writes_raw" {
  scope                = local.raw_container_scope
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
  principal_type       = "ServicePrincipal"
}

# --- Key Vault (RBAC) ---------------------------------------------------------------

resource "azurerm_key_vault" "this" {
  name                       = var.key_vault_name
  resource_group_name        = azurerm_resource_group.this.name
  location                   = azurerm_resource_group.this.location
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  soft_delete_retention_days = var.soft_delete_retention_days
  purge_protection_enabled   = false
  tags                       = local.tags
}

# The person running Terraform puts the secrets in. Owner on the subscription is not
# enough: reading or writing secret values is a data-plane permission.
resource "azurerm_role_assignment" "operator_manages_secrets" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

# A new role assignment can take a minute to reach Key Vault. Without the wait the
# first secret write fails with 403.
resource "time_sleep" "operator_role_propagation" {
  depends_on      = [azurerm_role_assignment.operator_manages_secrets]
  create_duration = "90s"
}

# DEMO VALUES ONLY. Terraform keeps secret values in plain text in its state file.
# These two are fake, so the whole platform can be rebuilt from code. A real secret
# is never set here: it is written to the vault outside Terraform.
resource "azurerm_key_vault_secret" "app_db_password" {
  name         = "app-db-password"
  value        = "demo-not-a-real-password"
  key_vault_id = azurerm_key_vault.this.id
  depends_on   = [time_sleep.operator_role_propagation]
}

resource "azurerm_key_vault_secret" "admin_api_key" {
  name         = "admin-api-key"
  value        = "demo-admin-key-not-real"
  key_vault_id = azurerm_key_vault.this.id
  depends_on   = [time_sleep.operator_role_propagation]
}

# Read access to app-db-password only. admin-api-key gets no role for the app.
resource "azurerm_role_assignment" "app_reads_db_password" {
  scope                = local.app_db_password_scope
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
  principal_type       = "ServicePrincipal"
}

# --- Keyless CI (v0.8.1) ----------------------------------------------------------

# GitHub Actions on the main branch may sign in as the application identity with a
# short-lived OIDC token: no client secret or key is stored in GitHub. The subject pins
# the repository and the branch, so a pull request from another branch or a fork gets
# no token. The CI job therefore runs with exactly the application's two roles, and
# checks them (.github/workflows/azure-access-check.yml).
resource "azurerm_federated_identity_credential" "github_main" {
  name                      = "github-${replace(var.github_branch, "/", "-")}"
  user_assigned_identity_id = azurerm_user_assigned_identity.app.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "repo:${var.github_repository}:ref:refs/heads/${var.github_branch}"
}
