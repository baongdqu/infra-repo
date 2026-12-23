#!/usr/bin/env bash
set -euo pipefail
umask 077

ACTION="${1:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
BACKUP_DIR="${HOME}/.sealed-secrets-backup"
KEY_FILE="${BACKUP_DIR}/master-key.yaml"
ENV_FILE="${SCRIPT_DIR}/.env.secrets"
BOT_ENV_FILE="${REPO_ROOT}/aiops-bot/.env"

usage() {
  echo "Usage: $0 {backup-key|restore-key|seal|seal-bot}" >&2
  exit 1
}

require_tool() {
  command -v "$1" >/dev/null 2>&1 || { echo "[ERROR] Missing CLI: $1" >&2; exit 1; }
}

backup_key() {
  require_tool kubectl
  mkdir -p "${BACKUP_DIR}"
  chmod 700 "${BACKUP_DIR}"
  local tmp
  tmp="$(mktemp "${BACKUP_DIR}/master-key.XXXXXX")"
  if ! kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > "${tmp}"; then
    rm -f "${tmp}"
    echo "[ERROR] Cannot read sealed-secrets master key." >&2
    exit 1
  fi
  if ! grep -Eq '^kind: (List|Secret)[[:space:]]*$' "${tmp}"; then
    rm -f "${tmp}"
    echo "[ERROR] Kubernetes returned no sealed-secrets key object." >&2
    exit 1
  fi
  mv "${tmp}" "${KEY_FILE}"
  chmod 600 "${KEY_FILE}"
  echo "[OK] Master key saved to ${KEY_FILE} (outside Git, owner-only permissions)."
}

restore_key() {
  require_tool kubectl
  [[ -f "${KEY_FILE}" ]] || { echo "[ERROR] Missing ${KEY_FILE}; run backup-key first." >&2; exit 1; }
  echo "[+] Restoring master key before applying argocd/root-app.yaml ..."
  kubectl create namespace sealed-secrets --dry-run=client -o yaml | kubectl apply -f -
  kubectl apply -f "${KEY_FILE}"
  if kubectl get deployment sealed-secrets -n sealed-secrets >/dev/null 2>&1; then
    kubectl rollout restart deployment/sealed-secrets -n sealed-secrets
    kubectl rollout status deployment/sealed-secrets -n sealed-secrets --timeout=120s
  fi
  echo "[OK] Master key is ready in namespace sealed-secrets."
}

read_env_value() {
  local file="$1" key="$2"
  local line value=""
  while IFS= read -r line || [[ -n "${line}" ]]; do
    line="${line%$'\r'}"
    [[ "${line}" =~ ^[[:space:]]*# || -z "${line//[[:space:]]/}" ]] && continue
    if [[ "${line}" == "${key}="* || "${line}" == "${key} ="* ]]; then
      value="${line#*=}"
      value="${value#"${value%%[![:space:]]*}"}"
      value="${value%"${value##*[![:space:]]}"}"
      if [[ "${value}" == \"*\" || "${value}" == \'*\' ]]; then
        value="${value:1:${#value}-2}"
      fi
    fi
  done < "${file}"
  printf '%s' "${value}"
}

seal_apps() {
  require_tool kubectl
  require_tool kubeseal
  [[ -f "${ENV_FILE}" ]] || { echo "[ERROR] Missing ${ENV_FILE}; copy .env.secrets.example." >&2; exit 1; }
  local prefix ns db user pass rootpass url out
  for spec in "dev:DEV" "production:PROD"; do
    ns="${spec%%:*}"; prefix="${spec##*:}"
    user="$(read_env_value "${ENV_FILE}" "${prefix}_MYSQL_USER")"
    pass="$(read_env_value "${ENV_FILE}" "${prefix}_MYSQL_PASSWORD")"
    db="$(read_env_value "${ENV_FILE}" "${prefix}_MYSQL_DATABASE")"
    rootpass="$(read_env_value "${ENV_FILE}" "${prefix}_MYSQL_ROOT_PASSWORD")"
    for token in "${user}" "${pass}" "${db}" "${rootpass}"; do
      [[ "${token}" =~ ^[A-Za-z0-9_]+$ ]] || { echo "[ERROR] ${prefix} database credential is missing or has unsupported characters." >&2; exit 1; }
    done
    url="${user}:${pass}@tcp(mysql:3306)/${db}?parseTime=true"
    out="${REPO_ROOT}/k8s/overlays/${ns}/sealed-secret.yaml"
    echo "[+] Sealing app-secrets for ${ns} -> ${out} ..."
    local raw
    raw="$(mktemp "${out}.raw.XXXXXX")"
    trap 'rm -f "${raw:-}"' RETURN
    kubectl create secret generic app-secrets --namespace "${ns}" \
      --from-literal=MYSQL_ROOT_PASSWORD="${rootpass}" \
      --from-literal=MYSQL_DATABASE="${db}" \
      --from-literal=MYSQL_USER="${user}" \
      --from-literal=MYSQL_PASSWORD="${pass}" \
      --from-literal=DATABASE_URL="${url}" \
      --dry-run=client -o yaml | \
    kubeseal --controller-name=sealed-secrets --controller-namespace=sealed-secrets --format yaml > "${raw}"
    # Create the encrypted Secret before MySQL (sync-wave -1) becomes healthy.
    awk 'BEGIN{done=0} {print} /^metadata:[[:space:]]*$/ && !done {print "  annotations:"; print "    argocd.argoproj.io/sync-wave: \"-2\""; done=1}' "${raw}" > "${out}"
    [[ "$(grep -c '^kind: SealedSecret' "${out}")" -eq 1 ]] || { echo "[ERROR] kubeseal did not produce a SealedSecret; refusing ${out}." >&2; exit 1; }
  done
  echo "[OK] app-secrets sealed; both overlays already include their sealed file."
}

seal_bot() {
  require_tool kubectl
  require_tool kubeseal
  [[ -f "${BOT_ENV_FILE}" ]] || { echo "[ERROR] Missing ${BOT_ENV_FILE}; copy aiops-bot/.env.example." >&2; exit 1; }
  local gemini telegram_token chat_id discord out
  gemini="$(read_env_value "${BOT_ENV_FILE}" GEMINI_API_KEY)"
  telegram_token="$(read_env_value "${BOT_ENV_FILE}" TELEGRAM_BOT_TOKEN)"
  chat_id="$(read_env_value "${BOT_ENV_FILE}" TELEGRAM_CHAT_ID)"
  discord="$(read_env_value "${BOT_ENV_FILE}" DISCORD_WEBHOOK_URL)"
  out="${REPO_ROOT}/aiops-bot/k8s/sealed-secret.yaml"
  echo "[+] Sealing aiops-bot-secrets -> ${out} ..."
  local raw
  raw="$(mktemp "${out}.raw.XXXXXX")"
  trap 'rm -f "${raw:-}"' RETURN
  kubectl create secret generic aiops-bot-secrets --namespace aiops \
    --from-literal=GEMINI_API_KEY="${gemini}" \
    --from-literal=TELEGRAM_BOT_TOKEN="${telegram_token}" \
    --from-literal=TELEGRAM_CHAT_ID="${chat_id}" \
    --from-literal=DISCORD_WEBHOOK_URL="${discord}" \
    --dry-run=client -o yaml | \
  kubeseal --controller-name=sealed-secrets --controller-namespace=sealed-secrets --format yaml > "${raw}"
  awk 'BEGIN{done=0} {print} /^metadata:[[:space:]]*$/ && !done {print "  annotations:"; print "    argocd.argoproj.io/sync-wave: \"-2\""; done=1}' "${raw}" > "${out}"
  [[ "$(grep -c '^kind: SealedSecret' "${out}")" -eq 1 ]] || { echo "[ERROR] kubeseal did not produce a SealedSecret; refusing ${out}." >&2; exit 1; }
  echo "[OK] aiops-bot-secrets sealed. Empty provider values are valid fallback configuration."
}

case "${ACTION}" in
  backup-key)  backup_key ;;
  restore-key) restore_key ;;
  seal)        seal_apps ;;
  seal-bot)    seal_bot ;;
  *)           usage ;;
esac
