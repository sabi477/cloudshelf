variable "location" {
  description = "Region for the Function App, Key Vault and storage."
  type        = string
  default     = "swedencentral"
}

variable "swa_location" {
  description = "Static Web Apps is only offered in a few regions."
  type        = string
  default     = "eastus2"
}

variable "aws_region" {
  type    = string
  default = "eu-central-1"
}

variable "aws_state_bucket" {
  description = "S3 bucket holding the AWS stack state (read via terraform_remote_state). Empty = AWS not set up yet."
  type        = string
  default     = ""
}

variable "tfstate_resource_group" {
  type = string
}

variable "tfstate_storage_account" {
  type = string
}

variable "use_kv_for_host_storage" {
  description = "Store the Functions host storage connection string in Key Vault (true) or use the plain access key (false, fallback)."
  type        = bool
  default     = true
}

variable "local_dev_origin" {
  type    = string
  default = "http://localhost:5500"
}
