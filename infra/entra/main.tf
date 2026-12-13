# Microsoft Entra ID app registration for CloudShelf (SPA + exposed API scope).
# Applied from a team member's machine (az login), not from CI: creating app registrations
# needs Microsoft Graph permissions that student tenants usually do not grant to a CI identity.
# See README > "Resources not created by CI".
terraform {
  required_version = ">= 1.10.0"
  required_providers {
    azuread = { source = "hashicorp/azuread", version = "~> 3.0" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
  }
  backend "azurerm" {
    container_name   = "tfstate"
    key              = "entra.tfstate"
    use_azuread_auth = true
  }
}

provider "azuread" {}

data "azuread_client_config" "current" {}

# Read the Static Web App URL from the Azure stack so it can be a redirect URI
data "terraform_remote_state" "azure" {
  backend = "azurerm"
  config = {
    resource_group_name  = var.tfstate_resource_group
    storage_account_name = var.tfstate_storage_account
    container_name       = "tfstate"
    key                  = "azure.tfstate"
    use_azuread_auth     = true
  }
  defaults = {
    frontend_url = ""
  }
}

locals {
  frontend_url = data.terraform_remote_state.azure.outputs.frontend_url
  redirect_uris = compact([
    local.frontend_url == "" ? "" : "${local.frontend_url}/",
    "http://localhost:5500/",
  ])
}

resource "random_uuid" "scope" {}

resource "azuread_application" "app" {
  display_name     = "CloudShelf"
  sign_in_audience = "AzureADMyOrg"
  owners           = [data.azuread_client_config.current.object_id]

  api {
    requested_access_token_version = 2

    oauth2_permission_scope {
      id                         = random_uuid.scope.result
      value                      = "access_as_user"
      type                       = "User"
      enabled                    = true
      admin_consent_display_name = "Access CloudShelf API"
      admin_consent_description  = "Allows the app to call the CloudShelf API as the signed-in user."
      user_consent_display_name  = "Access CloudShelf"
      user_consent_description   = "Allows CloudShelf to read and manage your shelf on your behalf."
    }
  }

  single_page_application {
    redirect_uris = local.redirect_uris
  }

  # Microsoft Graph: User.Read (delegated)
  required_resource_access {
    resource_app_id = "00000003-0000-0000-c000-000000000000"
    resource_access {
      id   = "e1fe6dd8-ba31-4d61-89e7-88639da4683d"
      type = "Scope"
    }
  }

  lifecycle {
    ignore_changes = [identifier_uris]
  }
}

resource "azuread_application_identifier_uri" "api" {
  application_id = azuread_application.app.id
  identifier_uri = "api://${azuread_application.app.client_id}"
}

resource "azuread_service_principal" "app" {
  client_id = azuread_application.app.client_id
  owners    = [data.azuread_client_config.current.object_id]
}

variable "tfstate_resource_group" {
  type = string
}

variable "tfstate_storage_account" {
  type = string
}

output "client_id" {
  value = azuread_application.app.client_id
}

output "tenant_id" {
  value = data.azuread_client_config.current.tenant_id
}

output "redirect_uris" {
  value = local.redirect_uris
}
