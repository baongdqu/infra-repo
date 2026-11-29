#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
INFRA_ROOT="$(cd "${TF_DIR}/.." && pwd)"
BACKEND_FILE="${TF_DIR}/backend.hcl"
SEAL_SCRIPT="${INFRA_ROOT}/k8s/scripts/seal-secrets.sh"
KEY_BACKUP="${HOME}/.sealed-secrets-backup/master-key.yaml"

AUTO_APPROVE=false
DRY_RUN=false

for arg in "$@"; do
  case "${arg}" in
    --auto-approve|-y) AUTO_APPROVE=true ;;
    --dry-run) DRY_RUN=true ;;
    *)
      echo "Usage: $0 [--auto-approve] [--dry-run]" >&2
      exit 1
      ;;
  esac
done

run_cmd() {
  if [[ "${DRY_RUN}" == "true" ]]; then
    echo "[DRY-RUN] $*"
  else
    "$@"
  fi
}

if [[ ! -f "${BACKEND_FILE}" && "${DRY_RUN}" != "true" ]]; then
  echo "[ERROR] Missing ${BACKEND_FILE}. Run ${SCRIPT_DIR}/backend-bootstrap.sh first." >&2
  exit 1
fi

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
