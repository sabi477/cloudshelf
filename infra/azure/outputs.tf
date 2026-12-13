output "frontend_url" {
  value = "https://${azurerm_static_web_app.web.default_host_name}"
}

output "api_base_url" {
  value = "https://${azurerm_linux_function_app.api.default_hostname}"
}

output "function_app_name" {
  value = azurerm_linux_function_app.api.name
}

output "package_storage_account" {
  value = azurerm_storage_account.func.name
}

output "resource_group" {
  value = azurerm_resource_group.main.name
}

output "key_vault_name" {
  value = azurerm_key_vault.kv.name
}

output "tenant_id" {
  value = local.tenant_id
}

output "entra_client_id" {
  value = local.client_id
}

output "swa_api_key" {
  value     = azurerm_static_web_app.web.api_key
  sensitive = true
}
