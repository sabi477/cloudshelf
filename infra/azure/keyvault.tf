# ---------------------------------------------------------------- Secrets
resource "azurerm_key_vault" "kv" {
  name                       = "kv-cshelf-${local.suffix}"
  location                   = azurerm_resource_group.main.location
  resource_group_name        = azurerm_resource_group.main.name
  tenant_id                  = local.tenant_id
  sku_name                   = "standard"
  enable_rbac_authorization  = true
  soft_delete_retention_days = 7
  purge_protection_enabled   = false
  tags                       = local.tags
}

# Whoever runs Terraform (the GitHub Actions identity) may write secrets
resource "azurerm_role_assignment" "kv_deployer" {
  scope                = azurerm_key_vault.kv.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

# The API's identity may only read secrets
resource "azurerm_user_assigned_identity" "api" {
  name                = "id-cloudshelf-api"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.tags
}

resource "azurerm_role_assignment" "kv_api" {
  scope                = azurerm_key_vault.kv.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.api.principal_id
}

# RBAC needs a moment to propagate before secrets can be written/read
resource "time_sleep" "rbac" {
  depends_on      = [azurerm_role_assignment.kv_deployer, azurerm_role_assignment.kv_api]
  create_duration = "60s"
}

resource "azurerm_key_vault_secret" "aws_key_id" {
  name         = "aws-access-key-id"
  value        = local.aws.api_access_key_id
  key_vault_id = azurerm_key_vault.kv.id
  depends_on   = [time_sleep.rbac]
}

resource "azurerm_key_vault_secret" "aws_secret" {
  name         = "aws-secret-access-key"
  value        = local.aws.api_secret_access_key
  key_vault_id = azurerm_key_vault.kv.id
  depends_on   = [time_sleep.rbac]
}

resource "azurerm_key_vault_secret" "host_storage" {
  name         = "functions-host-storage"
  value        = azurerm_storage_account.func.primary_connection_string
  key_vault_id = azurerm_key_vault.kv.id
  depends_on   = [time_sleep.rbac]
}
