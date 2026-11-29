#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_common.sh
source "${SCRIPT_DIR}/_common.sh"

init_common_paths "${SCRIPT_DIR}"
parse_common_flags "$@"
require_backend_hcl

echo "[1/5] Initializing Terraform with remote Azure Blob backend..."
run_cmd terraform -chdir="${TF_DIR}" init -reconfigure -backend-config=backend.hcl

echo "[2/5] Provisioning Azure network, AKS cluster, and ArgoCD via Terraform..."
APPLY_ARGS=(-chdir="${TF_DIR}" apply)
if [[ "${AUTO_APPROVE}" == "true" ]]; then
  APPLY_ARGS+=(-auto-approve)
fi
run_cmd terraform "${APPLY_ARGS[@]}"

if [[ "${DRY_RUN}" == "true" ]]; then
  RG_NAME="rg-devsecops-aks"
  AKS_NAME="aks-devsecops"
else
  RG_NAME="$(terraform -chdir="${TF_DIR}" output -raw resource_group_name)"
  AKS_NAME="$(terraform -chdir="${TF_DIR}" output -raw aks_cluster_name)"
fi

echo "[3/5] Fetching AKS kubeconfig (${RG_NAME}/${AKS_NAME})..."
run_cmd az aks get-credentials --resource-group "${RG_NAME}" --name "${AKS_NAME}" --overwrite-existing

echo "[4/5] Restoring Sealed Secrets master key BEFORE applying root-app (ADR 0003)..."
if [[ -f "${KEY_BACKUP}" ]]; then
  run_cmd bash "${SEAL_SCRIPT}" restore-key
else
  echo "[WARN] No backup key at ${KEY_BACKUP}. Skipping restore (expected on first-ever cluster)."
  echo "       After ArgoCD deploys sealed-secrets, run:"
  echo "       bash ${SEAL_SCRIPT} seal && bash ${SEAL_SCRIPT} backup-key"
fi

echo "[5/5] Applying ArgoCD App-of-Apps root Application..."
run_cmd kubectl apply -f "${INFRA_ROOT}/argocd/root-app.yaml"

echo ""
echo "[OK] Bootstrap completed!"
echo "Verify cluster & ArgoCD sync:"
echo "  kubectl get nodes"
echo "  kubectl get applications -n argocd"
echo "  kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
echo "  kubectl -n argocd port-forward svc/argocd-server 8080:80"
