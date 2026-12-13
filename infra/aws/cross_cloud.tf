# ---------------------------------------------------------------- Identity for the Azure-hosted API
# The API on Azure Functions needs to talk to DynamoDB and S3. It uses a least-privilege IAM user.
# The access key is NOT put in code or app settings: the Azure stack reads it from this
# (encrypted, remote) state and writes it into Azure Key Vault; the Function App reads it through
# Key Vault references.
resource "aws_iam_user" "azure_api" {
  name = "${local.name}-azure-api"
}

data "aws_iam_policy_document" "azure_api" {
  statement {
    sid       = "Objects"
    actions   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.files.arn}/uploads/*", "${aws_s3_bucket.files.arn}/processed/*"]
  }
  statement {
    sid       = "Items"
    actions   = ["dynamodb:PutItem", "dynamodb:GetItem", "dynamodb:DeleteItem", "dynamodb:Query", "dynamodb:UpdateItem"]
    resources = [aws_dynamodb_table.items.arn]
  }
}

resource "aws_iam_user_policy" "azure_api" {
  name   = "cloudshelf-api"
  user   = aws_iam_user.azure_api.name
  policy = data.aws_iam_policy_document.azure_api.json
}

resource "aws_iam_access_key" "azure_api" {
  user = aws_iam_user.azure_api.name
}
