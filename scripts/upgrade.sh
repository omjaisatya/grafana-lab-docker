#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BACKUP_DIR="${PROJECT_ROOT}/backups"
COMPOSE_FILE="${PROJECT_ROOT}/docker-compose.yml"

AUTO_APPROVE=false
TARGET_VERSION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --yes|-y)
            AUTO_APPROVE=true
            shift
            ;;
        *)
            TARGET_VERSION="$1"
            shift
            ;;
    esac
done

if [[ -z "${TARGET_VERSION}" ]]; then
    TARGET_VERSION="13.3.1"
fi

echo "======================================================================"
echo " Grafana Production Major Version Upgrade Engine"
echo " Target Version: ${TARGET_VERSION}"
echo " Project Directory: ${PROJECT_ROOT}"
echo "======================================================================"

cd "${PROJECT_ROOT}"

# 1. Pinned Version Validation
echo "[+] Step 1: Validating target version specification..."
if [[ "${TARGET_VERSION}" == "latest" || "${TARGET_VERSION}" =~ ^(nightly|dev|main)$ ]]; then
    echo "[-] Error: SRE Policy Violation: Unpinned or mutable tag '${TARGET_VERSION}' is prohibited." >&2
    exit 1
fi

if [[ ! "${TARGET_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-.*)?$ ]]; then
    echo "[-] Error: Version format '${TARGET_VERSION}' is invalid. Must be semver (e.g. 13.3.1)." >&2
    exit 1
fi
echo "    [✓] Pinned version '${TARGET_VERSION}' validated."

# 2. Backup Prerequisite Verification
echo "[+] Step 2: Verifying pre-upgrade backup availability..."
LATEST_BACKUP="$(ls -t "${BACKUP_DIR}"/grafana_backup_*.tar.gz 2>/dev/null | head -n 1 || true)"

if [[ -z "${LATEST_BACKUP}" || ! -f "${LATEST_BACKUP}" ]]; then
    echo "[-] Fatal Error: No backup archive found in ${BACKUP_DIR}." >&2
    echo "    Run ./scripts/backup.sh before attempting an upgrade!" >&2
    exit 1
fi

echo "    Found latest backup: ${LATEST_BACKUP}"
echo "    Executing automated verification on backup archive..."
"${SCRIPT_DIR}/verify-backup.sh" "${LATEST_BACKUP}" >/dev/null
echo "    [✓] Backup archive integrity and SQLite consistency confirmed."

# 3. Detect Current Running Version
CURRENT_VERSION="$(curl -s http://localhost:3000/api/health 2>/dev/null | python3 -c "import sys, json; print(json.load(sys.stdin).get('version', 'unknown'))" || echo "unknown")"
echo "    Current live version: ${CURRENT_VERSION}"

# 4. Manual Approval Gate
echo "----------------------------------------------------------------------"
echo " UPGRADE SPECIFICATION SUMMARY:"
echo " - Current Version   : ${CURRENT_VERSION}"
echo " - Target Version    : ${TARGET_VERSION}"
echo " - Image             : grafana/grafana:${TARGET_VERSION}"
echo " - Verified Backup   : ${LATEST_BACKUP}"
echo " - Persistent Volume : grafana_lab_grafana_data (PRESERVED)"
echo "----------------------------------------------------------------------"

if [[ "${AUTO_APPROVE}" != "true" ]]; then
    echo "This operation will apply schema migrations to the persistent SQLite database."
    read -rp "To authorize the upgrade, type 'UPGRADE-CONFIRM': " CONFIRM
    if [[ "${CONFIRM}" != "UPGRADE-CONFIRM" ]]; then
        echo "[-] Upgrade cancelled by operator."
        exit 1
    fi
fi

# 5. Update docker-compose.yml Image Definition
echo "[+] Step 3: Updating docker-compose.yml image tag to grafana/grafana:${TARGET_VERSION}..."
cp "${COMPOSE_FILE}" "${COMPOSE_FILE}.bak"

sed -i "s|image: grafana/grafana:.*|image: grafana/grafana:${TARGET_VERSION}|g" "${COMPOSE_FILE}"
echo "    Updated image line in docker-compose.yml."

# 6. Apply Upgrade (Recreate only the Grafana container, preserving all volumes)
echo "[+] Step 4: Recreating Grafana container with target image..."
docker compose up -d --no-deps grafana

# 7. Monitor Startup & Capture Migration Logs
echo "[+] Step 5: Monitoring migration sequence and health endpoint..."
MIGRATION_LOGS_FILE="${PROJECT_ROOT}/backups/migration_${TARGET_VERSION}_$(date +%Y%m%d_%H%M%S).log"

MAX_WAIT=30
WAITED=0
HEALTHY=false
DETECTED_VER=""

while [[ ${WAITED} -lt ${MAX_WAIT} ]]; do
    HEALTH_JSON="$(curl -s http://localhost:3000/api/health || echo "{}")"
    DB_STATUS="$(echo "${HEALTH_JSON}" | python3 -c "import sys, json; print(json.load(sys.stdin).get('database', ''))" 2>/dev/null || echo "")"
    DETECTED_VER="$(echo "${HEALTH_JSON}" | python3 -c "import sys, json; print(json.load(sys.stdin).get('version', ''))" 2>/dev/null || echo "")"

    if [[ "${DB_STATUS}" == "ok" && "${DETECTED_VER}" == "${TARGET_VERSION}" ]]; then
        HEALTHY=true
        break
    fi
    sleep 1
    WAITED=$((WAITED + 1))
done

# Save container migration logs
docker compose logs grafana > "${MIGRATION_LOGS_FILE}" 2>&1
echo "    Migration logs archived to: ${MIGRATION_LOGS_FILE}"

if [[ "${HEALTHY}" != "true" ]]; then
    echo "[-] Error: Upgrade health verification FAILED after ${MAX_WAIT}s." >&2
    echo "    Last API response: ${HEALTH_JSON}" >&2
    echo "    Review migration logs at: ${MIGRATION_LOGS_FILE}" >&2
    echo "    To roll back, execute: ./scripts/rollback.sh" >&2
    exit 1
fi

echo "======================================================================"
echo " UPGRADE COMPLETED SUCCESSFULLY!"
echo " Previous Version : ${CURRENT_VERSION}"
echo " Current Version  : ${DETECTED_VER}"
echo " Database Status  : OK (SQLite migrations applied)"
echo " Persistent Volume: grafana_lab_grafana_data (Intact)"
echo " Migration Logs   : ${MIGRATION_LOGS_FILE}"
echo "======================================================================"
