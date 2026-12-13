terraform {
  required_version = ">= 1.10.0"
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.20" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
    time    = { source = "hashicorp/time", version = "~> 0.12" }
  }
  # Remote state in Azure Storage (created by bootstrap/azure-bootstrap.sh).
  # resource_group_name and storage_account_name are passed with -backend-config.
  backend "azurerm" {
    container_name   = "tfstate"
    key              = "azure.tfstate"
    use_azuread_auth = true
  }
}

provider "azurerm" {
  features {
    key_vault {
      purge_soft_delete_on_destroy    = true
      recover_soft_deleted_key_vaults = true
    }
  }
  # subscription_id comes from ARM_SUBSCRIPTION_ID; in CI auth is OIDC (ARM_USE_OIDC=true)
}

data "azurerm_client_config" "current" {}

# Outputs of the AWS stack (bucket, table, IAM key for the API)
data "terraform_remote_state" "aws" {
  count   = var.aws_state_bucket == "" ? 0 : 1
  backend = "s3"
  config = {
    bucket = var.aws_state_bucket
    key    = "aws.tfstate"
    region = var.aws_region
  }
  defaults = local.aws_defaults
}

# Outputs of the Entra ID stack (app registration). Empty until infra/entra is applied.
data "terraform_remote_state" "entra" {
  backend = "azurerm"
  config = {
    resource_group_name  = var.tfstate_resource_group
    storage_account_name = var.tfstate_storage_account
    container_name       = "tfstate"
    key                  = "entra.tfstate"
    use_azuread_auth     = true
  }
  defaults = {
    client_id = ""
    tenant_id = ""
  }
}

resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

locals {
  # Used until the AWS stack exists (aws_state_bucket empty), so Azure can be deployed on its own
  aws_defaults = {
    aws_region            = var.aws_region
    bucket_name           = ""
    table_name            = ""
    api_access_key_id     = "not-set"
    api_secret_access_key = "not-set"
  }
  suffix    = random_string.suffix.result
  aws       = try(data.terraform_remote_state.aws[0].outputs, local.aws_defaults)
  client_id = data.terraform_remote_state.entra.outputs.client_id
  tenant_id = data.azurerm_client_config.current.tenant_id
  tags      = { project = "cloudshelf", managed_by = "terraform" }
}

resource "azurerm_resource_group" "main" {
  name     = "rg-cloudshelf"
  location = var.location
  tags     = local.tags
}

# ---------------------------------------------------------------- Front end
resource "azurerm_static_web_app" "web" {
  name                = "swa-cloudshelf-${local.suffix}"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.swa_location
  sku_tier            = "Free"
  sku_size            = "Free"
  tags                = local.tags
}
