#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BACKUP_DIR="${PROJECT_ROOT}/backups"

# Select backup archive: passed as $1 or newest in backups/
if [[ $# -ge 1 ]]; then
    ARCHIVE="$1"
else
    ARCHIVE="$(ls -t "${BACKUP_DIR}"/grafana_backup_*.tar.gz 2>/dev/null | head -n 1 || true)"
fi

if [[ -z "${ARCHIVE}" || ! -f "${ARCHIVE}" ]]; then
    echo "[-] Error: No backup archive found to verify." >&2
    echo "    Usage: $0 [path_to_backup_archive.tar.gz]" >&2
    exit 1
fi

echo "======================================================================"
echo " Starting Backup Verification"
echo " Archive: ${ARCHIVE}"
echo "======================================================================"

# 1. SHA256 Checksum Verification
echo "[+] Step 1: Checking archive SHA256 checksum..."
SHA_FILE="${ARCHIVE}.sha256"
if [[ -f "${SHA_FILE}" ]]; then
    sha256sum -c "${SHA_FILE}"
    echo "    Archive SHA256 matches checksum file."
else
    echo "    [i] Note: No companion .sha256 file found. Computing current hash:"
    sha256sum "${ARCHIVE}"
fi

# 2. Archive Format & Extraction Test
echo "[+] Step 2: Testing archive structure and gzip decompression..."
tar -ztvf "${ARCHIVE}" >/dev/null
echo "    Archive passed gzip decompression test."

# 3. Temporary Extraction for Metadata & SQLite Inspection
TEMP_DIR="$(mktemp -d /tmp/grafana_backup_verify_XXXXXX)"
trap 'rm -rf "${TEMP_DIR}"' EXIT

tar -xzf "${ARCHIVE}" -C "${TEMP_DIR}"
BACKUP_ROOT="$(find "${TEMP_DIR}" -mindepth 1 -maxdepth 1 -type d | head -n 1)"

if [[ -z "${BACKUP_ROOT}" ]]; then
    echo "[-] Error: Archive root directory not found." >&2
    exit 1
fi

# 4. Verify Expected File Structure
echo "[+] Step 3: Verifying required backup assets..."
REQUIRED_FILES=(
    "metadata.json"
    "database/grafana.db"
    "config/docker-compose.yml"
    "provisioning/datasources/prometheus.yml"
    "dashboards/linux-monitoring.json"
    "dashboards/docker-monitoring.json"
    "dashboards/grafana-monitoring.json"
)

MISSING=0
for rf in "${REQUIRED_FILES[@]}"; do
    if [[ ! -f "${BACKUP_ROOT}/${rf}" ]]; then
        echo "    [-] Missing asset: ${rf}"
        MISSING=$((MISSING + 1))
    else
        echo "    [✓] Present: ${rf}"
    fi
done

if [[ ${MISSING} -gt 0 ]]; then
    echo "[-] Error: Backup is missing ${MISSING} critical assets." >&2
    exit 1
fi

# 5. Metadata Validation
echo "[+] Step 4: Validating backup metadata..."
python3 -c "
import json, sys, os
with open('${BACKUP_ROOT}/metadata.json') as f:
    meta = json.load(f)
print('    Timestamp       :', meta.get('timestamp'))
print('    Source Version  :', meta.get('grafana_version'))
print('    Database Path   :', meta.get('database_path'))
print('    Database Size   :', meta.get('database_size_bytes'), 'bytes')
print('    Expected SHA256 :', meta.get('database_sha256'))
"

# 6. Database Checksum Match
ACTUAL_DB_SHA="$(sha256sum "${BACKUP_ROOT}/database/grafana.db" | awk '{print $1}')"
EXPECTED_DB_SHA="$(python3 -c "import json; print(json.load(open('${BACKUP_ROOT}/metadata.json'))['database_sha256'])")"

if [[ "${ACTUAL_DB_SHA}" != "${EXPECTED_DB_SHA}" ]]; then
    echo "[-] Error: Database checksum mismatch!" >&2
    echo "    Expected: ${EXPECTED_DB_SHA}" >&2
    echo "    Actual  : ${ACTUAL_DB_SHA}" >&2
    exit 1
fi
echo "    Database SHA256 verification PASSED."

# 7. SQLite Deep Integrity & Schema Checks
echo "[+] Step 5: Executing SQLite low-level B-tree integrity checks..."
python3 -c "
import sqlite3, sys

db_path = '${BACKUP_ROOT}/database/grafana.db'
conn = sqlite3.connect(db_path)
cur = conn.cursor()

# Integrity Check
res = cur.execute('PRAGMA integrity_check;').fetchall()
if res != [('ok',)]:
    print('[-] SQLite integrity check FAILED:', res, file=sys.stderr)
    sys.exit(1)
print('    [✓] PRAGMA integrity_check: OK')

# Quick Check
res_quick = cur.execute('PRAGMA quick_check;').fetchall()
if res_quick != [('ok',)]:
    print('[-] SQLite quick check FAILED:', res_quick, file=sys.stderr)
    sys.exit(1)
print('    [✓] PRAGMA quick_check: OK')

# Foreign Key Check
res_fk = cur.execute('PRAGMA foreign_key_check;').fetchall()
if len(res_fk) > 0:
    print('[-] SQLite foreign key violations detected:', res_fk, file=sys.stderr)
    sys.exit(1)
print('    [✓] PRAGMA foreign_key_check: OK (Zero violations)')

# Inventory Counts
users = cur.execute('SELECT COUNT(*) FROM user;').fetchone()[0]
dashboards = cur.execute('SELECT COUNT(*) FROM dashboard;').fetchone()[0]
datasources = cur.execute('SELECT COUNT(*) FROM data_source;').fetchone()[0]
alerts = cur.execute('SELECT COUNT(*) FROM alert_rule;').fetchone()[0]

print(f'    [✓] Database Contents: Users={users}, Dashboards={dashboards}, DataSources={datasources}, AlertRules={alerts}')
conn.close()
"

echo "======================================================================"
echo " BACKUP VERIFICATION RESULT: 100% HEALTHY AND VALID"
echo "======================================================================"
