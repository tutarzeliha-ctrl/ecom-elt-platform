output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "storage_account_name" {
  value = azurerm_storage_account.lake.name
}

output "key_vault_name" {
  value = azurerm_key_vault.this.name
}

output "identity_id" {
  description = "Resource ID, for --assign-identity."
  value       = azurerm_user_assigned_identity.app.id
}

output "identity_client_id" {
  description = "Client ID, for az login --identity --client-id."
  value       = azurerm_user_assigned_identity.app.client_id
}

output "identity_principal_id" {
  value = azurerm_user_assigned_identity.app.principal_id
}

output "app_role_scopes" {
  description = "Every role the application identity holds, with its scope."
  value = {
    "Storage Blob Data Contributor" = local.raw_container_scope
    "Key Vault Secrets User"        = local.app_db_password_scope
  }
}

output "github_actions_variables" {
  description = "Repository variables (Settings > Secrets and variables > Actions > Variables) for azure-access-check.yml. None of them is a secret."
  value = {
    AZURE_CLIENT_ID       = azurerm_user_assigned_identity.app.client_id
    AZURE_TENANT_ID       = data.azurerm_client_config.current.tenant_id
    AZURE_STORAGE_ACCOUNT = azurerm_storage_account.lake.name
    AZURE_KEY_VAULT       = azurerm_key_vault.this.name
  }
}
