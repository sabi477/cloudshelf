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

# API releases: CI uploads a zip here and the Function App reads it with its managed identity (no SAS, no keys)
resource "azurerm_storage_container" "releases" {
  name                  = "releases"
  storage_account_id    = azurerm_storage_account.func.id
  container_access_type = "private"
}

resource "azurerm_role_assignment" "releases_read" {
  scope                = azurerm_storage_account.func.id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azurerm_user_assigned_identity.api.principal_id
}

resource "azurerm_role_assignment" "releases_write" {
  scope                = azurerm_storage_account.func.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}

locals {
  kv_ref = {
    gcp_credentials = "@Microsoft.KeyVault(SecretUri=${azurerm_key_vault_secret.gcp_credentials.versionless_id})"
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
    GOOGLE_CREDENTIALS_JSON = local.kv_ref.gcp_credentials
    FILES_ACCOUNT           = azurerm_storage_account.files.name
    # Identity-based connection for the queue trigger (no connection string)
    FILES__queueServiceUri   = azurerm_storage_account.files.primary_queue_endpoint
    FILES__credential        = "managedidentity"
    FILES__clientId          = azurerm_user_assigned_identity.api.client_id
    AZURE_CLIENT_ID          = azurerm_user_assigned_identity.api.client_id
    ENTRA_TENANT_ID          = local.tenant_id
    ENTRA_CLIENT_ID          = local.client_id
    AzureWebJobsFeatureFlags = "EnableWorkerIndexing"
    # The Firestore client's protobuf/grpc must not clash with the Functions worker's own copies
    PYTHON_ISOLATE_WORKER_DEPENDENCIES = "1"
    PYTHON_ENABLE_INIT_INDEXING        = "1"
    # WEBSITE_RUN_FROM_PACKAGE (set by CI) is fetched with this identity
    WEBSITE_RUN_FROM_PACKAGE_BLOB_MI_RESOURCE_ID = azurerm_user_assigned_identity.api.id
  }

  lifecycle {
    ignore_changes = [
      app_settings["WEBSITE_RUN_FROM_PACKAGE"],
      tags["hidden-link: /app-insights-resource-id"],
    ]
  }

  tags       = local.tags
  depends_on = [time_sleep.rbac, azurerm_role_assignment.releases_read, azurerm_role_assignment.files_api]
}
