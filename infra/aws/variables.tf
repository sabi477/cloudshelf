variable "aws_region" {
  type    = string
  default = "eu-central-1"
}

variable "allowed_origins" {
  description = "Browser origins allowed to POST uploads to the bucket (the Static Web App URL)."
  type        = list(string)
  default     = ["*"]
}
