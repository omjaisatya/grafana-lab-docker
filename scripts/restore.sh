#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BACKUP_DIR="${PROJECT_ROOT}/backups"

TEST_PORT=3005
TEST_CONTAINER="grafana_restore_test"
TEST_VOLUME="grafana_restore_test_data"
TEST_IMAGE="grafana/grafana:12.4.15"

MODE="test"
ARCHIVE=""

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --production)
            MODE="production"
            shift
            ;;
        --test)
            MODE="test"
            shift
            ;;
        *)
            ARCHIVE="$1"
            shift
            ;;
    esac
done

if [[ -z "${ARCHIVE}" ]]; then
    ARCHIVE="$(ls -t "${BACKUP_DIR}"/grafana_backup_*.tar.gz 2>/dev/null | head -n 1 || true)"
fi

if [[ -z "${ARCHIVE}" || ! -f "${ARCHIVE}" ]]; then
    echo "[-] Error: No backup archive specified or found." >&2
    echo "    Usage: $0 [--test|--production] [path_to_backup.tar.gz]" >&2
    exit 1
fi

echo "======================================================================"
echo " Grafana Restoration Engine"
echo " Mode: ${MODE^^}"
echo " Archive: ${ARCHIVE}"
echo "======================================================================"

TEMP_EXTRACT="$(mktemp -d /tmp/grafana_restore_XXXXXX)"
trap 'rm -rf "${TEMP_EXTRACT}"' EXIT

echo "[+] Step 1: Extracting backup archive for restoration..."
tar -xzf "${ARCHIVE}" -C "${TEMP_EXTRACT}"
BACKUP_ROOT="$(find "${TEMP_EXTRACT}" -mindepth 1 -maxdepth 1 -type d | head -n 1)"

if [[ ! -f "${BACKUP_ROOT}/database/grafana.db" ]]; then
    echo "[-] Error: grafana.db not found in backup archive." >&2
    exit 1
fi

if [[ "${MODE}" == "test" ]]; then
    echo "[+] Step 2: Preparing isolated sandbox on port ${TEST_PORT}..."
    echo "    Production environment (port 3000) will remain running and UNTOUCHED."

    # Clean up any leftover test containers or volumes
    docker rm -f "${TEST_CONTAINER}" >/dev/null 2>&1 || true
    docker volume rm -f "${TEST_VOLUME}" >/dev/null 2>&1 || true

    # Create isolated volume
    docker volume create "${TEST_VOLUME}" >/dev/null

    # Populate isolated volume with restored database
    docker run --rm \
        -v "${TEST_VOLUME}:/target" \
        -v "${BACKUP_ROOT}/database/grafana.db:/src/grafana.db:ro" \
        busybox sh -c "cp /src/grafana.db /target/grafana.db && chown -R 472:0 /target"

    echo "[+] Step 3: Launching isolated test container (${TEST_CONTAINER})..."
    docker run -d \
        --name "${TEST_CONTAINER}" \
        -p "${TEST_PORT}:3000" \
        --network grafana_lab_monitoring_net \
        -v "${TEST_VOLUME}:/var/lib/grafana" \
        -v "${BACKUP_ROOT}/provisioning:/etc/grafana/provisioning:ro" \
        -v "${BACKUP_ROOT}/dashboards:/var/lib/grafana/dashboards:ro" \
        -e GF_SECURITY_ADMIN_USER=admin \
        -e GF_SECURITY_ADMIN_PASSWORD=SreLabSecure2026! \
        -e GF_USERS_ALLOW_SIGN_UP=false \
        "${TEST_IMAGE}" >/dev/null

    echo "[+] Step 4: Waiting for test instance to become healthy on port ${TEST_PORT}..."
    MAX_WAIT=25
    WAITED=0
    HEALTHY=false
    while [[ ${WAITED} -lt ${MAX_WAIT} ]]; do
        if curl -s "http://localhost:${TEST_PORT}/api/health" | grep -q '"database": "ok"'; then
            HEALTHY=true
            break
        fi
        sleep 1
        WAITED=$((WAITED + 1))
    done

    if [[ "${HEALTHY}" != "true" ]]; then
        echo "[-] Error: Isolated test instance failed to start." >&2
        docker logs "${TEST_CONTAINER}" | tail -n 20 >&2
        docker rm -f "${TEST_CONTAINER}" >/dev/null 2>&1 || true
        docker volume rm -f "${TEST_VOLUME}" >/dev/null 2>&1 || true
        exit 1
    fi
    echo "    Isolated test instance is ONLINE and HEALTHY."

    echo "[+] Step 5: Executing functional integrity validation on restored instance..."
    python3 -c "
import urllib.request, json, base64, sys

def query(endpoint, user='admin', password='SreLabSecure2026!'):
    url = f'http://localhost:${TEST_PORT}{endpoint}'
    req = urllib.request.Request(url)
    b64 = base64.b64encode(f'{user}:{password}'.encode()).decode()
    req.add_header('Authorization', f'Basic {b64}')
    with urllib.request.urlopen(req, timeout=5) as resp:
        return json.loads(resp.read().decode())

# Validate users
users = query('/api/users')
user_logins = [u['login'] for u in users]
assert 'admin' in user_logins, 'admin user missing'
assert 'viewer' in user_logins, 'viewer user missing'
print(f'    [✓] Restored Users verified: {user_logins}')

# Validate viewer permissions
v_dash = query('/api/dashboards/uid/linux-monitoring', 'viewer', 'ViewerLabSecure2026!')
assert v_dash['meta']['canSave'] == False, 'viewer canSave should be false'
print('    [✓] Restored Viewer RBAC permissions verified.')

# Validate datasources
ds = query('/api/datasources')
ds_names = [d['name'] for d in ds]
assert 'Prometheus' in ds_names, 'Prometheus datasource missing'
print(f'    [✓] Restored DataSources verified: {ds_names}')

# Validate dashboards
dashboards = query('/api/search?type=dash-db')
d_uids = [d['uid'] for d in dashboards]
assert 'linux-monitoring' in d_uids, 'linux dashboard missing'
assert 'docker-monitoring' in d_uids, 'docker dashboard missing'
assert 'grafana-monitoring' in d_uids, 'grafana dashboard missing'
print(f'    [✓] Restored Dashboards verified: {d_uids}')

# Validate alert rules
rules = query('/api/v1/provisioning/alert-rules')
assert len(rules) >= 3, 'Alert rules count < 3'
print(f'    [✓] Restored Alert Rules verified: {len(rules)} rules loaded')
"

    echo "[+] Step 6: Cleaning up test container and test volume..."
    docker rm -f "${TEST_CONTAINER}" >/dev/null 2>&1
    docker volume rm -f "${TEST_VOLUME}" >/dev/null 2>&1
    echo "    Cleaned up test container '${TEST_CONTAINER}' and volume '${TEST_VOLUME}'."

    echo "======================================================================"
    echo " RESTORATION VERIFICATION PASSED: BACKUP IS 100% RESTORABLE"
    echo " Original Production Environment Remained Untouched Throughout."
    echo "======================================================================"
    exit 0
fi

if [[ "${MODE}" == "production" ]]; then
    echo "[-] WARNING: You have invoked production restoration mode."
    echo "    This will replace the live production database with: ${ARCHIVE}"
    read -rp "Are you SURE you want to continue? (type 'RESTORE-PRODUCTION' to confirm): " CONFIRM
    if [[ "${CONFIRM}" != "RESTORE-PRODUCTION" ]]; then
        echo "[-] Restoration aborted by user."
        exit 1
    fi

    echo "[+] Stopping live Grafana production container..."
    docker compose stop grafana

    echo "[+] Restoring SQLite database into production volume..."
    docker compose cp "${BACKUP_ROOT}/database/grafana.db" grafana:/var/lib/grafana/grafana.db

    echo "[+] Restarting live Grafana production container..."
    docker compose start grafana

    echo "[+] Production restoration complete."
fi
