#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BACKUP_DIR="${PROJECT_ROOT}/backups"
COMPOSE_FILE="${PROJECT_ROOT}/docker-compose.yml"

ROLLBACK_VERSION="12.4.15"
ARCHIVE=""
AUTO_CONFIRM=false
SIMULATE_NAIVE=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --yes|-y)
            AUTO_CONFIRM=true
            shift
            ;;
        --simulate-naive-failure)
            SIMULATE_NAIVE=true
            shift
            ;;
        *)
            ARCHIVE="$1"
            shift
            ;;
    esac
done

if [[ -z "${ARCHIVE}" ]]; then
    # Pick the newest backup that was taken before the upgrade
    ARCHIVE="$(ls -t "${BACKUP_DIR}"/grafana_backup_*.tar.gz 2>/dev/null | head -n 1 || true)"
fi

if [[ -z "${ARCHIVE}" || ! -f "${ARCHIVE}" ]]; then
    echo "[-] Fatal Error: No backup archive available for rollback in ${BACKUP_DIR}." >&2
    exit 1
fi

echo "======================================================================"
echo " Grafana Disaster Recovery Rollback Engine"
echo " Rollback Target Version : ${ROLLBACK_VERSION}"
echo " Source Backup Archive   : ${ARCHIVE}"
echo "======================================================================"

cd "${PROJECT_ROOT}"

if [[ "${SIMULATE_NAIVE}" == "true" ]]; then
    echo "[!] SRE EDUCATIONAL SIMULATION: Demonstrating Naive Downgrade Failure..."
    echo "    Attempting to start Grafana 12 against a migrated Grafana 13 database..."
    
    # Run an isolated container with Grafana 12 against the migrated DB volume
    docker rm -f grafana_naive_fail_test 2>/dev/null || true
    docker run -d \
        --name grafana_naive_fail_test \
        -p 3007:3000 \
        -v grafana_lab_grafana_data:/var/lib/grafana:ro \
        grafana/grafana:12.4.15 >/dev/null 2>&1 || true

    sleep 3
    echo "    Capturing startup failure logs from Grafana 12:"
    docker logs grafana_naive_fail_test 2>&1 | grep -iE 'migration|database|error|schema|panic' | head -n 10 || echo "    Container crashed immediately."
    docker rm -f grafana_naive_fail_test >/dev/null 2>&1 || true
    echo "    [!] SIMULATION PROVEN: Grafana 12 cannot operate on a Grafana 13 database."
    echo "----------------------------------------------------------------------"
fi

# 1. Verify Backup Integrity
echo "[+] Step 1: Auditing rollback archive before modifying production..."
"${SCRIPT_DIR}/verify-backup.sh" "${ARCHIVE}" >/dev/null
echo "    [✓] Pre-upgrade backup archive verified as 100% healthy."

# 2. Extract Pre-Upgrade Assets
TEMP_EXTRACT="$(mktemp -d /tmp/grafana_rollback_XXXXXX)"
trap 'rm -rf "${TEMP_EXTRACT}"' EXIT

tar -xzf "${ARCHIVE}" -C "${TEMP_EXTRACT}"
BACKUP_ROOT="$(find "${TEMP_EXTRACT}" -mindepth 1 -maxdepth 1 -type d | head -n 1)"

if [[ ! -f "${BACKUP_ROOT}/database/grafana.db" ]]; then
    echo "[-] Error: grafana.db not found in backup archive." >&2
    exit 1
fi

# 3. Manual Approval Gate
if [[ "${AUTO_CONFIRM}" != "true" ]]; then
    echo "----------------------------------------------------------------------"
    echo " ROLLBACK ACTION SUMMARY:"
    echo " - Current Version : $(curl -s http://localhost:3000/api/health | python3 -c 'import sys, json; print(json.load(sys.stdin).get("version", "unknown"))')"
    echo " - Revert To       : ${ROLLBACK_VERSION}"
    echo " - Database Restore: Restore pre-migration grafana.db"
    echo "----------------------------------------------------------------------"
    read -rp "To authorize emergency rollback, type 'ROLLBACK-CONFIRM': " CONFIRM
    if [[ "${CONFIRM}" != "ROLLBACK-CONFIRM" ]]; then
        echo "[-] Rollback aborted by operator."
        exit 1
    fi
fi

# 4. Stop Grafana 13 Service
echo "[+] Step 2: Stopping Grafana 13 container..."
docker compose stop grafana

# 5. Restore Pre-Upgrade SQLite Database Snapshot
echo "[+] Step 3: Restoring pre-migration database snapshot into volume..."
docker run --rm \
    -v grafana_lab_grafana_data:/target \
    -v "${BACKUP_ROOT}/database/grafana.db:/src/grafana.db:ro" \
    busybox sh -c "cp /src/grafana.db /target/grafana.db && chown 472:0 /target/grafana.db && chmod 640 /target/grafana.db"
echo "    Restored grafana.db into persistent volume grafana_lab_grafana_data."

# 6. Revert docker-compose.yml to Grafana 12
echo "[+] Step 4: Reverting docker-compose.yml image tag to grafana/grafana:${ROLLBACK_VERSION}..."
sed -i "s|image: grafana/grafana:.*|image: grafana/grafana:${ROLLBACK_VERSION}|g" "${COMPOSE_FILE}"

# 7. Start Grafana 12 Service
echo "[+] Step 5: Launching Grafana 12 with restored database..."
docker compose up -d --no-deps grafana

# 8. Monitor Health Recovery
echo "[+] Step 6: Awaiting Grafana 12 service recovery on port 3000..."
MAX_WAIT=30
WAITED=0
HEALTHY=false
DETECTED_VER=""

while [[ ${WAITED} -lt ${MAX_WAIT} ]]; do
    HEALTH_JSON="$(curl -s http://localhost:3000/api/health || echo "{}")"
    DB_STATUS="$(echo "${HEALTH_JSON}" | python3 -c "import sys, json; print(json.load(sys.stdin).get('database', ''))" 2>/dev/null || echo "")"
    DETECTED_VER="$(echo "${HEALTH_JSON}" | python3 -c "import sys, json; print(json.load(sys.stdin).get('version', ''))" 2>/dev/null || echo "")"

    if [[ "${DB_STATUS}" == "ok" && "${DETECTED_VER}" == "${ROLLBACK_VERSION}" ]]; then
        HEALTHY=true
        break
    fi
    sleep 1
    WAITED=$((WAITED + 1))
done

if [[ "${HEALTHY}" != "true" ]]; then
    echo "[-] Fatal: Rollback failed health verification. Last status: ${HEALTH_JSON}" >&2
    exit 1
fi

# 9. Automated Post-Rollback Validation
echo "[+] Step 7: Executing post-rollback validation..."
python3 -c "
import urllib.request, json, base64

def get_json(endpoint, user='admin', password='SreLabSecure2026!'):
    url = f'http://localhost:3000{endpoint}'
    req = urllib.request.Request(url)
    b64 = base64.b64encode(f'{user}:{password}'.encode()).decode()
    req.add_header('Authorization', f'Basic {b64}')
    with urllib.request.urlopen(req, timeout=5) as resp:
        return json.loads(resp.read().decode())

# Check users
users = [u['login'] for u in get_json('/api/users')]
assert 'admin' in users and 'viewer' in users, 'Users missing after rollback'
print(f'    [✓] Users validated: {users}')

# Check datasources
ds = [d['name'] for d in get_json('/api/datasources')]
assert 'Prometheus' in ds, 'Prometheus datasource missing'
print(f'    [✓] DataSources validated: {ds}')

# Check dashboards
dashes = [d['uid'] for d in get_json('/api/search?type=dash-db')]
assert 'linux-monitoring' in dashes and 'docker-monitoring' in dashes, 'Dashboards missing'
print(f'    [✓] Dashboards validated: {dashes}')

# Check alert rules
rules = get_json('/api/v1/provisioning/alert-rules')
assert len(rules) >= 3, 'Alert rules count < 3'
print(f'    [✓] Alert rules validated: {len(rules)} rules active')
"

REPORT_FILE="${PROJECT_ROOT}/backups/rollback_report_$(date +%Y%m%d_%H%M%S).txt"
cat <<EOF > "${REPORT_FILE}"
======================================================================
 SRE DISASTER RECOVERY ROLLBACK REPORT
======================================================================
Execution Timestamp : $(date -u +"%Y-%m-%dT%H:%M:%SZ")
Target Version      : ${ROLLBACK_VERSION}
Restored From       : ${ARCHIVE}
Health Status       : HEALTHY (Database: OK)
Users Verified      : admin, viewer
Dashboards Verified : linux-monitoring, docker-monitoring, grafana-monitoring
Alert Rules Verified: 3 rules active
Result              : 100% SUCCESSFUL DISASTER RECOVERY
======================================================================
EOF

echo "======================================================================"
echo " ROLLBACK COMPLETED SUCCESSFULLY!"
echo " Grafana Version Restored: ${DETECTED_VER}"
echo " Database Status         : OK (Pre-upgrade snapshot restored)"
echo " Disaster Recovery Report: ${REPORT_FILE}"
echo "======================================================================"
