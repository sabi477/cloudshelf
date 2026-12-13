# Google Cloud side of CloudShelf: Firestore (the database) and the identity the Azure API uses to reach it.
# The project, the required APIs and the GitHub OIDC trust are created once by bootstrap/gcp-bootstrap.sh.
terraform {
  required_version = ">= 1.10.0"
  required_providers {
    google = { source = "hashicorp/google", version = "~> 6.0" }
  }
  # Remote state in the same Azure Storage account as the other stacks
  backend "azurerm" {
    container_name   = "tfstate"
    key              = "gcp.tfstate"
    use_azuread_auth = true
  }
}

provider "google" {
  project = var.project_id
}

variable "project_id" {
  type = string
}

variable "firestore_location" {
  type    = string
  default = "eur3"
}

resource "google_firestore_database" "main" {
  name                    = "(default)"
  location_id             = var.firestore_location
  type                    = "FIRESTORE_NATIVE"
  delete_protection_state = "DELETE_PROTECTION_DISABLED"
  deletion_policy         = "DELETE"
}

# The API may only read and write Firestore data
resource "google_service_account" "api" {
  account_id   = "cloudshelf-api"
  display_name = "CloudShelf API (runs on Azure)"
}

resource "google_project_iam_member" "api_datastore" {
  project = var.project_id
  role    = "roles/datastore.user"
  member  = "serviceAccount:${google_service_account.api.email}"
}

# The Azure stack reads this key from the state and stores it in Key Vault
resource "google_service_account_key" "api" {
  service_account_id = google_service_account.api.name
}

output "project_id" {
  value = var.project_id
}

output "api_credentials" {
  value     = base64decode(google_service_account_key.api.private_key)
  sensitive = true
}
