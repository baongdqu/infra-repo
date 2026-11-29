#!/usr/bin/env bash
# Shared helper for bootstrap.sh and destroy.sh

init_common_paths() {
  local script_dir="$1"
  TF_DIR="$(cd "${script_dir}/.." && pwd)"
  INFRA_ROOT="$(cd "${TF_DIR}/.." && pwd)"
  BACKEND_FILE="${TF_DIR}/backend.hcl"
  SEAL_SCRIPT="${INFRA_ROOT}/k8s/scripts/seal-secrets.sh"
  KEY_BACKUP="${HOME}/.sealed-secrets-backup/master-key.yaml"
}

parse_common_flags() {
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
}

run_cmd() {
  if [[ "${DRY_RUN}" == "true" ]]; then
    echo "[DRY-RUN] $*"
  else
    "$@"
  fi
}

require_backend_hcl() {
  if [[ ! -f "${BACKEND_FILE}" && "${DRY_RUN}" != "true" ]]; then
    echo "[ERROR] Missing ${BACKEND_FILE}. Run backend-bootstrap.sh first." >&2
    exit 1
  fi
}
