#!/usr/bin/env bash
# One-time AWS bootstrap (run by hand with admin credentials, e.g. `aws configure` or `aws sso login`).
# Creates: Terraform state bucket, GitHub OIDC identity provider and the role GitHub Actions assumes.
#
# Usage:  GITHUB_REPO=owner/repo AWS_REGION=eu-central-1 ./bootstrap/aws-bootstrap.sh
# If `gh api repos/OWNER/REPO/actions/oidc/customization/sub` shows "use_immutable_subject": true,
# also pass GITHUB_SUB_PREFIX="<the sub_claim_prefix it prints>" (the OIDC subject then contains numeric IDs).
set -euo pipefail
: "${GITHUB_REPO:?Set GITHUB_REPO=owner/repo}"
SUB_PREFIX="${GITHUB_SUB_PREFIX:-repo:${GITHUB_REPO}}"
REGION="${AWS_REGION:-eu-central-1}"

ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
BUCKET="cloudshelf-tfstate-${ACCOUNT}"
ROLE="cloudshelf-github-actions"

echo "==> Terraform state bucket: $BUCKET"
if ! aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  if [ "$REGION" = "us-east-1" ]; then
    aws s3api create-bucket --bucket "$BUCKET" --region "$REGION"
  else
    aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" \
      --create-bucket-configuration LocationConstraint="$REGION"
  fi
fi
aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

echo "==> GitHub OIDC provider"
PROVIDER_ARN="arn:aws:iam::${ACCOUNT}:oidc-provider/token.actions.githubusercontent.com"
aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$PROVIDER_ARN" >/dev/null 2>&1 || \
  aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com \
    --client-id-list sts.amazonaws.com --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1 >/dev/null

echo "==> Role for GitHub Actions: $ROLE (only this repository can assume it)"
TRUST=$(cat <<JSON
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": { "Federated": "$PROVIDER_ARN" },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com" },
      "StringLike":   { "token.actions.githubusercontent.com:sub": "${SUB_PREFIX}:*" }
    }
  }]
}
JSON
)
if aws iam get-role --role-name "$ROLE" >/dev/null 2>&1; then
  aws iam update-assume-role-policy --role-name "$ROLE" --policy-document "$TRUST"
else
  aws iam create-role --role-name "$ROLE" --assume-role-policy-document "$TRUST" >/dev/null
fi
# Terraform must create IAM roles/users, S3, DynamoDB and Lambda; for a short-lived student
# account we attach AdministratorAccess, restricted by the trust policy to this repo only.
aws iam attach-role-policy --role-name "$ROLE" --policy-arn arn:aws:iam::aws:policy/AdministratorAccess

cat <<OUT

Done. Add these GitHub repository *variables*:

  AWS_ROLE_ARN   = arn:aws:iam::${ACCOUNT}:role/${ROLE}
  AWS_REGION     = ${REGION}
  TFSTATE_BUCKET = ${BUCKET}
OUT
