#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

LOCATION="${TFSTATE_LOCATION:-southeastasia}"
RG_NAME="${TFSTATE_RG_NAME:-rg-devsecops-tfstate}"
CONTAINER_NAME="${TFSTATE_CONTAINER:-tfstate}"
STATE_KEY="${TFSTATE_KEY:-aks-platform.tfstate}"

if [[ -z "${TFSTATE_STORAGE_ACCOUNT:-}" ]]; then
  SUB_ID="$(az account show --query id -o tsv)"
  HASH="$(printf '%s' "${SUB_ID}" | sha256sum | cut -c1-8)"
  STORAGE_ACCOUNT="stdevsecops${HASH}"
else
  STORAGE_ACCOUNT="${TFSTATE_STORAGE_ACCOUNT}"
fi

echo "[+] Ensuring permanent Terraform state resource group '${RG_NAME}' in '${LOCATION}'..."
az group create \
  --name "${RG_NAME}" \
  --location "${LOCATION}" \
  --tags project=devsecops-platform purpose=terraform-state destroy-exempt=true \
  -o none

echo "[+] Ensuring storage account '${STORAGE_ACCOUNT}' (TLS 1.2, private blob access)..."
if ! az storage account show --name "${STORAGE_ACCOUNT}" --resource-group "${RG_NAME}" >/dev/null 2>&1; then
  az storage account create \
    --name "${STORAGE_ACCOUNT}" \
    --resource-group "${RG_NAME}" \
    --location "${LOCATION}" \
    --sku Standard_LRS \
    --kind StorageV2 \
    --min-tls-version TLS1_2 \
    --allow-blob-public-access false \
    -o none
fi

echo "[+] Enabling blob versioning and soft delete for state protection..."
az storage account blob-service-properties update \
  --account-name "${STORAGE_ACCOUNT}" \
  --resource-group "${RG_NAME}" \
  --enable-versioning true \
  --enable-delete-retention true \
  --delete-retention-days 7 \
  -o none

echo "[+] Ensuring blob container '${CONTAINER_NAME}'..."
ACCOUNT_KEY="$(az storage account keys list --account-name "${STORAGE_ACCOUNT}" --resource-group "${RG_NAME}" --query '[0].value' -o tsv)"
az storage container create \
  --name "${CONTAINER_NAME}" \
  --account-name "${STORAGE_ACCOUNT}" \
  --account-key "${ACCOUNT_KEY}" \
  --auth-mode key \
  -o none

BACKEND_FILE="${TF_DIR}/backend.hcl"
cat > "${BACKEND_FILE}" <<EOF
resource_group_name  = "${RG_NAME}"
storage_account_name = "${STORAGE_ACCOUNT}"
container_name       = "${CONTAINER_NAME}"
key                  = "${STATE_KEY}"
EOF

echo "[OK] Remote state backend ready. Generated ${BACKEND_FILE}."
echo "     This resource group (${RG_NAME}) is excluded from 'terraform destroy' (ADR 0002)."
