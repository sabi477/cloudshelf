# ---------------------------------------------------------------- Object storage + event
# Private containers; the browser uploads and downloads with short-lived user-delegation SAS URLs.
resource "azurerm_storage_account" "files" {
  name                            = "stfiles${local.suffix}"
  resource_group_name             = azurerm_resource_group.main.name
  location                        = azurerm_resource_group.main.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  tags                            = local.tags

  blob_properties {
    cors_rule {
      allowed_origins    = compact(["https://${azurerm_static_web_app.web.default_host_name}", var.local_dev_origin])
      allowed_methods    = ["GET", "PUT"]
      allowed_headers    = ["*"]
      exposed_headers    = ["*"]
      max_age_in_seconds = 3600
    }
  }
}

resource "azurerm_storage_container" "files" {
  for_each              = toset(["uploads", "processed"])
  name                  = each.key
  storage_account_id    = azurerm_storage_account.files.id
  container_access_type = "private"
}

# Blob uploaded -> Event Grid -> storage queue -> process_upload function
resource "azurerm_storage_queue" "uploads" {
  name                 = "uploads"
  storage_account_name = azurerm_storage_account.files.name
}

resource "azurerm_eventgrid_system_topic" "files" {
  name                = "evgt-cloudshelf-${local.suffix}"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  source_resource_id  = azurerm_storage_account.files.id
  topic_type          = "Microsoft.Storage.StorageAccounts"
  tags                = local.tags
}

resource "azurerm_eventgrid_system_topic_event_subscription" "uploads" {
  name                 = "uploaded-files"
  system_topic         = azurerm_eventgrid_system_topic.files.name
  resource_group_name  = azurerm_resource_group.main.name
  included_event_types = ["Microsoft.Storage.BlobCreated"]

  subject_filter {
    subject_begins_with = "/blobServices/default/containers/uploads/"
  }

  storage_queue_endpoint {
    storage_account_id = azurerm_storage_account.files.id
    queue_name         = azurerm_storage_queue.uploads.name
  }
}

resource "azurerm_role_assignment" "files_api" {
  for_each             = toset(["Storage Blob Data Contributor", "Storage Queue Data Contributor"])
  scope                = azurerm_storage_account.files.id
  role_definition_name = each.key
  principal_id         = azurerm_user_assigned_identity.api.principal_id
}
