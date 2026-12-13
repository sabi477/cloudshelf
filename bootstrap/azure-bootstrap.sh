#!/usr/bin/env bash
# One-time Azure bootstrap (run by hand, logged in with `az login` as the subscription owner).
# Creates: Terraform state storage, the GitHub Actions identity with OIDC federated credentials,
# and its role assignments. These cannot be created by the pipeline because the pipeline needs
# them to log in in the first place (chicken-and-egg). See README.
#
# Usage:  GITHUB_REPO=owner/repo LOCATION=westeurope ./bootstrap/azure-bootstrap.sh
# If `gh api repos/OWNER/REPO/actions/oidc/customization/sub` shows "use_immutable_subject": true,
# also pass GITHUB_SUB_PREFIX="<the sub_claim_prefix it prints>" (the OIDC subject then contains numeric IDs).
set -euo pipefail
: "${GITHUB_REPO:?Set GITHUB_REPO=owner/repo}"
SUB_PREFIX="${GITHUB_SUB_PREFIX:-repo:${GITHUB_REPO}}"
LOCATION="${LOCATION:-westeurope}"

SUB_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)
SUFFIX=$(printf "%s" "$SUB_ID" | { command -v sha1sum >/dev/null && sha1sum || shasum -a 1; } | cut -c1-8)
RG="rg-cloudshelf-tfstate"
SA="sttfstate${SUFFIX}"

echo "==> Registering resource providers"
for p in Microsoft.Web Microsoft.KeyVault Microsoft.Storage Microsoft.ManagedIdentity Microsoft.EventGrid; do
  az provider register --namespace "$p" -o none
done

echo "==> Terraform state storage: $SA"
az group create -n "$RG" -l "$LOCATION" -o none
az storage account create -n "$SA" -g "$RG" -l "$LOCATION" --sku Standard_LRS \
  --min-tls-version TLS1_2 --allow-blob-public-access false -o none
az storage account blob-service-properties update --account-name "$SA" -g "$RG" --enable-versioning true -o none
az storage container create --name tfstate --account-name "$SA" --auth-mode key -o none
SA_ID=$(az storage account show -n "$SA" -g "$RG" --query id -o tsv)

# The signed-in user also needs data access to the state (for the local entra stack)
ME=$(az ad signed-in-user show --query id -o tsv)
az role assignment create --assignee-object-id "$ME" --assignee-principal-type User \
  --role "Storage Blob Data Contributor" --scope "$SA_ID" -o none || true

echo "==> GitHub Actions identity (OIDC, no client secret)"
APP_ID=$(az ad app list --display-name gh-cloudshelf-ci --query "[0].appId" -o tsv)
if [ -z "$APP_ID" ]; then
  APP_ID=$(az ad app create --display-name gh-cloudshelf-ci --query appId -o tsv)
fi
az ad sp show --id "$APP_ID" -o none 2>/dev/null || az ad sp create --id "$APP_ID" -o none
SP_OID=$(az ad sp show --id "$APP_ID" --query id -o tsv)

for entry in "pr:pull_request" "main:ref:refs/heads/main"; do
  name="gh-${entry%%:*}"; subject="${SUB_PREFIX}:${entry#*:}"
  params="{
    \"name\": \"$name\",
    \"issuer\": \"https://token.actions.githubusercontent.com\",
    \"subject\": \"$subject\",
    \"audiences\": [\"api://AzureADTokenExchange\"]
  }"
  if az ad app federated-credential show --id "$APP_ID" --federated-credential-id "$name" -o none 2>/dev/null; then
    az ad app federated-credential update --id "$APP_ID" --federated-credential-id "$name" --parameters "$params" -o none
  else
    az ad app federated-credential create --id "$APP_ID" --parameters "$params" -o none
  fi
done

echo "==> Role assignments (waiting 30s for the service principal to propagate)"
sleep 30
for role in "Contributor" "User Access Administrator"; do
  az role assignment create --assignee-object-id "$SP_OID" --assignee-principal-type ServicePrincipal \
    --role "$role" --scope "/subscriptions/$SUB_ID" -o none || true
done
az role assignment create --assignee-object-id "$SP_OID" --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Contributor" --scope "$SA_ID" -o none || true

cat <<OUT

Done. Add these as GitHub repository *variables* (Settings > Secrets and variables > Actions > Variables).
They are identifiers, not secrets:

  AZURE_CLIENT_ID       = $APP_ID
  AZURE_TENANT_ID       = $TENANT_ID
  AZURE_SUBSCRIPTION_ID = $SUB_ID
  TFSTATE_RG            = $RG
  TFSTATE_SA            = $SA
OUT
