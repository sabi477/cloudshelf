# ---------------------------------------------------------------- Backend API (Azure Functions, Consumption = scale to zero)
resource "azurerm_storage_account" "func" {
  name                            = "stcshelf${local.suffix}"
  resource_group_name             = azurerm_resource_group.main.name
  location                        = azurerm_resource_group.main.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  tags                            = local.tags
}

resource "azurerm_service_plan" "plan" {
  name                = "asp-cloudshelf"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  os_type             = "Linux"
  sku_name            = "Y1"
  tags                = local.tags
}

locals {
  kv_ref = {
    aws_key_id = "@Microsoft.KeyVault(SecretUri=${azurerm_key_vault_secret.aws_key_id.versionless_id})"
    aws_secret = "@Microsoft.KeyVault(SecretUri=${azurerm_key_vault_secret.aws_secret.versionless_id})"
  }
}

resource "azurerm_linux_function_app" "api" {
  name                = "func-cshelf-${local.suffix}"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  service_plan_id     = azurerm_service_plan.plan.id

  # Host storage connection string: from Key Vault (default) or, as a fallback, the access key.
  storage_key_vault_secret_id = var.use_kv_for_host_storage ? azurerm_key_vault_secret.host_storage.versionless_id : null
  storage_account_name        = var.use_kv_for_host_storage ? null : azurerm_storage_account.func.name
  storage_account_access_key  = var.use_kv_for_host_storage ? null : azurerm_storage_account.func.primary_access_key

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.api.id]
  }
  key_vault_reference_identity_id = azurerm_user_assigned_identity.api.id
  https_only                      = true

  site_config {
    application_stack {
      python_version = "3.11"
    }
    cors {
      allowed_origins = compact([
        "https://${azurerm_static_web_app.web.default_host_name}",
        var.local_dev_origin,
      ])
    }
    minimum_tls_version = "1.2"
  }

  app_settings = {
    AWS_REGION                     = local.aws.aws_region
    S3_BUCKET                      = local.aws.bucket_name
    DDB_TABLE                      = local.aws.table_name
    AWS_ACCESS_KEY_ID              = local.kv_ref.aws_key_id
    AWS_SECRET_ACCESS_KEY          = local.kv_ref.aws_secret
    ENTRA_TENANT_ID                = local.tenant_id
    ENTRA_CLIENT_ID                = local.client_id
    SCM_DO_BUILD_DURING_DEPLOYMENT = "true"
    ENABLE_ORYX_BUILD              = "true"
    AzureWebJobsFeatureFlags       = "EnableWorkerIndexing"
  }

  lifecycle {
    ignore_changes = [
      app_settings["WEBSITE_RUN_FROM_PACKAGE"],
      tags["hidden-link: /app-insights-resource-id"],
    ]
  }

  tags       = local.tags
  depends_on = [time_sleep.rbac]
}
