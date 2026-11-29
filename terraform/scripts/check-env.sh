#!/usr/bin/env bash
set -euo pipefail

LOCATION="${1:-southeastasia}"
VM_SIZE="${2:-Standard_D2s_v3}"
REQUIRED_VCPUS="${3:-4}"

echo "[+] Checking required CLI tools..."
for cmd in az terraform kubectl; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "[ERROR] Missing required tool: ${cmd}" >&2
    exit 1
  fi
done

echo "[+] Verifying active Azure subscription..."
az account show --query '{name:name, id:id, state:state}' -o table

echo "[+] Checking availability of VM size '${VM_SIZE}' in '${LOCATION}'..."
RESTRICTIONS="$(az vm list-skus --location "${LOCATION}" --size "${VM_SIZE}" --query '[0].restrictions[].reasonCode' -o tsv 2>/dev/null || true)"
if [[ -n "${RESTRICTIONS}" ]]; then
  echo "[WARN] VM size '${VM_SIZE}' has restrictions in '${LOCATION}': ${RESTRICTIONS}"
  echo "       Try another region (e.g., eastasia, japaneast, westus2) via -var location=<region>."
  exit 1
fi
echo "[OK] VM size '${VM_SIZE}' is available in '${LOCATION}'."

echo "[+] Checking regional vCPU quota in '${LOCATION}' (need >= ${REQUIRED_VCPUS} vCPUs)..."
az vm list-usage --location "${LOCATION}" --query "[?contains(name.value, 'cores') || contains(name.value, 'standardDSv3Family')].{Name:name.localizedValue, Current:currentValue, Limit:limit}" -o table

echo ""
echo "[TIP] Set an Azure Budget Alert on your \$100 student subscription to prevent unexpected charges:"
echo "      Azure Portal -> Cost Management + Billing -> Budgets -> Add (\$50 and \$80 alerts)."
