output "aws_region" {
  value = var.aws_region
}

output "bucket_name" {
  value = aws_s3_bucket.files.bucket
}

output "table_name" {
  value = aws_dynamodb_table.items.name
}

output "lambda_name" {
  value = aws_lambda_function.processor.function_name
}

output "api_access_key_id" {
  value     = aws_iam_access_key.azure_api.id
  sensitive = true
}

output "api_secret_access_key" {
  value     = aws_iam_access_key.azure_api.secret
  sensitive = true
}
