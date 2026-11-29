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

if [[ ! -f "${KEY_BACKUP}" && "${DRY_RUN}" != "true" ]]; then
  if kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key >/dev/null 2>&1; then
    echo "[+] Backing up Sealed Secrets master key before destroying AKS..."
    bash "${SEAL_SCRIPT}" backup-key
  else
    echo "[WARN] No Sealed Secrets backup found at ${KEY_BACKUP} and cluster is unreachable."
  fi
fi

if [[ ! -f "${BACKEND_FILE}" && "${DRY_RUN}" != "true" ]]; then
  echo "[ERROR] Missing ${BACKEND_FILE}. Cannot initialize remote backend for destroy." >&2
  exit 1
fi

echo "[1/2] Initializing Terraform backend..."
run_cmd terraform -chdir="${TF_DIR}" init -reconfigure -backend-config=backend.hcl

echo "[2/2] Destroying ephemeral AKS & network resources (state backend remains intact)..."
DESTROY_ARGS=(-chdir="${TF_DIR}" destroy)
if [[ "${AUTO_APPROVE}" == "true" ]]; then
  DESTROY_ARGS+=(-auto-approve)
fi
run_cmd terraform "${DESTROY_ARGS[@]}"

echo "[OK] Ephemeral AKS resources destroyed. Remote state backend is preserved (ADR 0002)."
