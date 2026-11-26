#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BACKUP_BASE_DIR="${PROJECT_ROOT}/backups"
TIMESTAMP="$(date +"%Y%m%d_%H%M%S")"
BACKUP_NAME="grafana_backup_${TIMESTAMP}"
WORK_DIR="${BACKUP_BASE_DIR}/${BACKUP_NAME}"
ARCHIVE_PATH="${BACKUP_BASE_DIR}/${BACKUP_NAME}.tar.gz"

echo "======================================================================"
echo " Starting Safe Production Backup for Grafana"
echo " Timestamp: ${TIMESTAMP}"
echo " Project Root: ${PROJECT_ROOT}"
echo " Backup Destination: ${ARCHIVE_PATH}"
echo "======================================================================"

cd "${PROJECT_ROOT}"

# 1. Verify Docker and Docker Compose environment
if ! docker compose ps >/dev/null 2>&1; then
    echo "[-] Error: docker compose is not accessible in ${PROJECT_ROOT}." >&2
    exit 1
fi

# 2. Check current Grafana container state and version
echo "[+] Step 1: Checking Grafana status and recording pre-backup metadata..."
GRAFANA_STATUS="$(docker compose ps --format '{{.State}}' grafana 2>/dev/null || echo "not_found")"
if [[ "${GRAFANA_STATUS}" != "running" ]]; then
    echo "[-] Warning: Grafana container state is '${GRAFANA_STATUS}', not 'running'."
fi

GRAFANA_VERSION="$(docker compose exec -T grafana grafana --version 2>/dev/null | awk '{print $2}' || echo "unknown")"
echo "    Detected running Grafana version: ${GRAFANA_VERSION}"

# 3. Create backup staging directories
mkdir -p "${WORK_DIR}/database" \
         "${WORK_DIR}/provisioning" \
         "${WORK_DIR}/dashboards" \
         "${WORK_DIR}/config" \
         "${WORK_DIR}/plugins"

# 4. Stop Grafana safely for SQLite consistency
echo "[+] Step 2: Gracefully stopping Grafana container for consistent SQLite snapshot..."
docker compose stop grafana

# 5. Extract database and state from the persistent volume
echo "[+] Step 3: Copying database and persistent files..."
docker compose cp grafana:/var/lib/grafana/grafana.db "${WORK_DIR}/database/grafana.db"

if docker compose cp grafana:/var/lib/grafana/plugins "${WORK_DIR}/plugins/" 2>/dev/null; then
    echo "    Copied plugin directory."
else
    echo "    No custom plugins to copy."
fi

# 6. Immediately restart Grafana to minimize MTTR/downtime
echo "[+] Step 4: Restarting Grafana service..."
docker compose start grafana

# Wait for Grafana healthcheck to report healthy
echo "[+] Step 5: Awaiting Grafana service recovery..."
MAX_RETRIES=20
COUNT=0
HEALTHY=false
while [[ ${COUNT} -lt ${MAX_RETRIES} ]]; do
    STATUS="$(docker inspect --format='{{json .State.Health.Status}}' grafana 2>/dev/null || echo "\"unknown\"")"
    if [[ "${STATUS}" == "\"healthy\"" ]]; then
        HEALTHY=true
        break
    fi
    sleep 1
    COUNT=$((COUNT + 1))
done

if [[ "${HEALTHY}" == "true" ]]; then
    echo "    Grafana recovered successfully and is HEALTHY."
else
    echo "[-] Warning: Grafana took longer than expected to report healthy."
fi

# 7. Backup Host-Level Configuration & Provisioning Files
echo "[+] Step 6: Backing up configuration and provisioning files..."
if [[ -d "${PROJECT_ROOT}/grafana/provisioning" ]]; then
    cp -r "${PROJECT_ROOT}/grafana/provisioning/." "${WORK_DIR}/provisioning/"
fi

if [[ -d "${PROJECT_ROOT}/grafana/dashboards" ]]; then
    cp -r "${PROJECT_ROOT}/grafana/dashboards/." "${WORK_DIR}/dashboards/"
fi

cp "${PROJECT_ROOT}/docker-compose.yml" "${WORK_DIR}/config/"
if [[ -f "${PROJECT_ROOT}/.env" ]]; then
    cp "${PROJECT_ROOT}/.env" "${WORK_DIR}/config/environment.env"
fi
if [[ -f "${PROJECT_ROOT}/prometheus/prometheus.yml" ]]; then
    mkdir -p "${WORK_DIR}/config/prometheus"
    cp "${PROJECT_ROOT}/prometheus/prometheus.yml" "${WORK_DIR}/config/prometheus/"
fi

# 8. Compute checksums and write metadata.json
DB_SIZE="$(stat -c%s "${WORK_DIR}/database/grafana.db" 2>/dev/null || stat -f%z "${WORK_DIR}/database/grafana.db")"
DB_SHA256="$(sha256sum "${WORK_DIR}/database/grafana.db" | awk '{print $1}')"

cat <<EOF > "${WORK_DIR}/metadata.json"
{
  "timestamp": "${TIMESTAMP}",
  "grafana_version": "${GRAFANA_VERSION}",
  "database_type": "sqlite3",
  "database_path": "/var/lib/grafana/grafana.db",
  "database_size_bytes": ${DB_SIZE},
  "database_sha256": "${DB_SHA256}",
  "backup_archive": "${BACKUP_NAME}.tar.gz"
}
EOF

# 9. Create compressed tar archive
echo "[+] Step 7: Packaging backup archive into ${ARCHIVE_PATH}..."
tar -czf "${ARCHIVE_PATH}" -C "${BACKUP_BASE_DIR}" "${BACKUP_NAME}"
sha256sum "${ARCHIVE_PATH}" > "${ARCHIVE_PATH}.sha256"

# Remove uncompressed staging directory to save space
rm -rf "${WORK_DIR}"

ARCHIVE_SIZE="$(stat -c%s "${ARCHIVE_PATH}" 2>/dev/null || stat -f%z "${ARCHIVE_PATH}")"

echo "======================================================================"
echo " BACKUP COMPLETED SUCCESSFULLY"
echo " Archive: ${ARCHIVE_PATH}"
echo " Archive Size: ${ARCHIVE_SIZE} bytes"
echo " Database SHA256: ${DB_SHA256}"
echo " Metadata: Embedded in archive (metadata.json)"
echo " Checksum File: ${ARCHIVE_PATH}.sha256"
echo "======================================================================"
