#!/usr/bin/env bash
# One-time Google Cloud bootstrap (run by hand, e.g. in Cloud Shell, as the project owner).
# Creates: the project, the required APIs, and the identity GitHub Actions uses through OIDC
# (Workload Identity Federation, no keys). The pipeline cannot create these because it needs
# them to log in. See README.
#
# Usage:  GITHUB_REPO=owner/repo ./bootstrap/gcp-bootstrap.sh      (optional: PROJECT_ID=my-project)
set -euo pipefail
: "${GITHUB_REPO:?Set GITHUB_REPO=owner/repo}"
ACCOUNT=$(gcloud config get-value account 2>/dev/null)
PROJECT_ID="${PROJECT_ID:-cloudshelf-$(printf "%s" "$ACCOUNT$GITHUB_REPO" | sha1sum | cut -c1-8)}"

echo "==> Project: $PROJECT_ID"
gcloud projects describe "$PROJECT_ID" >/dev/null 2>&1 || gcloud projects create "$PROJECT_ID" --name=CloudShelf

echo "==> Enabling APIs"
gcloud services enable --project "$PROJECT_ID" firestore.googleapis.com iam.googleapis.com \
  iamcredentials.googleapis.com sts.googleapis.com cloudresourcemanager.googleapis.com

SA="github-deployer@${PROJECT_ID}.iam.gserviceaccount.com"
gcloud iam service-accounts describe "$SA" --project "$PROJECT_ID" >/dev/null 2>&1 || \
  gcloud iam service-accounts create github-deployer --project "$PROJECT_ID" --display-name="GitHub Actions deployer"

echo "==> Roles for the deployer (waiting for the service account to propagate)"
sleep 20
for role in roles/viewer roles/datastore.owner roles/iam.serviceAccountAdmin \
  roles/iam.serviceAccountKeyAdmin roles/resourcemanager.projectIamAdmin; do
  gcloud projects add-iam-policy-binding "$PROJECT_ID" --member="serviceAccount:$SA" --role="$role" \
    --condition=None >/dev/null
done

echo "==> Workload Identity Federation (only this repository can use it)"
gcloud iam workload-identity-pools describe github --project "$PROJECT_ID" --location=global >/dev/null 2>&1 || \
  gcloud iam workload-identity-pools create github --project "$PROJECT_ID" --location=global
gcloud iam workload-identity-pools providers describe github-oidc --project "$PROJECT_ID" --location=global \
  --workload-identity-pool=github >/dev/null 2>&1 || \
  gcloud iam workload-identity-pools providers create-oidc github-oidc --project "$PROJECT_ID" --location=global \
    --workload-identity-pool=github --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository" \
    --attribute-condition="assertion.repository=='${GITHUB_REPO}'"
NUMBER=$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')
gcloud iam service-accounts add-iam-policy-binding "$SA" --project "$PROJECT_ID" \
  --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/projects/${NUMBER}/locations/global/workloadIdentityPools/github/attribute.repository/${GITHUB_REPO}" >/dev/null

cat <<OUT

Done. Add these GitHub repository *variables* (identifiers, not secrets):

  GCP_PROJECT_ID      = $PROJECT_ID
  GCP_SERVICE_ACCOUNT = $SA
  GCP_WIF_PROVIDER    = projects/${NUMBER}/locations/global/workloadIdentityPools/github/providers/github-oidc
OUT
