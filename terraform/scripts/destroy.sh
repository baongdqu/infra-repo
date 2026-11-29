#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_common.sh
source "${SCRIPT_DIR}/_common.sh"

init_common_paths "${SCRIPT_DIR}"
parse_common_flags "$@"

if [[ ! -f "${KEY_BACKUP}" && "${DRY_RUN}" != "true" ]]; then
  if kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key >/dev/null 2>&1; then
    echo "[+] Backing up Sealed Secrets master key before destroying AKS..."
    bash "${SEAL_SCRIPT}" backup-key
  else
    echo "[WARN] No Sealed Secrets backup found at ${KEY_BACKUP} and cluster is unreachable."
  fi
fi

require_backend_hcl

echo "[1/2] Initializing Terraform backend..."
run_cmd terraform -chdir="${TF_DIR}" init -reconfigure -backend-config=backend.hcl

echo "[2/2] Destroying ephemeral AKS & network resources (state backend remains intact)..."
DESTROY_ARGS=(-chdir="${TF_DIR}" destroy)
if [[ "${AUTO_APPROVE}" == "true" ]]; then
  DESTROY_ARGS+=(-auto-approve)
fi
run_cmd terraform "${DESTROY_ARGS[@]}"

echo "[OK] Ephemeral AKS resources destroyed. Remote state backend is preserved (ADR 0002)."
