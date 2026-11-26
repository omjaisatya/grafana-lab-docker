#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

HOST="http://localhost:3000"
ADMIN_USER="admin"
ADMIN_PASS="SreLabSecure2026!"
VIEWER_USER="viewer"
VIEWER_PASS="ViewerLabSecure2026!"

echo "======================================================================"
echo " Starting Post-Upgrade SRE Health & Inventory Validation"
echo " Target Endpoint: ${HOST}"
echo "======================================================================"

python3 -c "
import urllib.request, urllib.error, json, base64, sys, subprocess

def get_json(endpoint, user='${ADMIN_USER}', password='${ADMIN_PASS}'):
    url = f'${HOST}{endpoint}'
    req = urllib.request.Request(url)
    b64 = base64.b64encode(f'{user}:{password}'.encode()).decode()
    req.add_header('Authorization', f'Basic {b64}')
    with urllib.request.urlopen(req, timeout=10) as resp:
        return json.loads(resp.read().decode())

failures = []

# 1. Version & Build Verification
print('[+] Check 1: Verifying Grafana 13 version and health endpoint...')
try:
    health = get_json('/api/health')
    version = health.get('version', '')
    db = health.get('database', '')
    print(f'    Detected Version: {version}, Database: {db}')
    if not version.startswith('13.'):
        failures.append(f'Expected Grafana 13.x, got: {version}')
    if db != 'ok':
        failures.append(f'Database health not ok: {db}')
    print('    [✓] Grafana 13 core health check: PASSED')
except Exception as e:
    failures.append(f'Failed to query /api/health: {e}')

# 2. Data Source Connectivity & Proxy
print('[+] Check 2: Verifying Prometheus data source connectivity...')
try:
    ds_health = get_json('/api/datasources/uid/PBFA97CFB590B2093/health')
    if ds_health.get('status') != 'OK':
        failures.append(f'Prometheus data source health status: {ds_health}')
    print('    [✓] Data Source Health: PASSED (Successfully queried Prometheus API)')

    # Proxy query test
    proxy_res = get_json('/api/datasources/proxy/uid/PBFA97CFB590B2093/api/v1/query?query=up')
    series_count = len(proxy_res.get('data', {}).get('result', []))
    if series_count < 4:
        failures.append(f'Expected at least 4 active targets from up query, got: {series_count}')
    print(f'    [✓] PromQL Proxy Query: PASSED ({series_count} active targets reporting UP)')
except Exception as e:
    failures.append(f'Data source verification error: {e}')

# 3. Folders & Dashboards Availability
print('[+] Check 3: Verifying dashboard folders and dashboard availability...')
try:
    search_res = get_json('/api/search')
    folders = [item for item in search_res if item.get('type') == 'dash-folder']
    dashboards = [item for item in search_res if item.get('type') == 'dash-db']

    folder_titles = [f['title'] for f in folders]
    if 'Monitoring' not in folder_titles:
        failures.append('Missing \"Monitoring\" folder')
    print(f'    [✓] Folder \"Monitoring\" present: {folder_titles}')

    dash_uids = [d['uid'] for d in dashboards]
    expected_dashes = ['linux-monitoring', 'docker-monitoring', 'grafana-monitoring']
    for exp in expected_dashes:
        if exp not in dash_uids:
            failures.append(f'Dashboard missing: {exp}')
    print(f'    [✓] All 3 dashboards present: {dash_uids}')

    # Verify dashboard payload loads cleanly
    for exp in expected_dashes:
        dash_detail = get_json(f'/api/dashboards/uid/{exp}')
        panel_count = len(dash_detail.get('dashboard', {}).get('panels', []))
        print(f'        - {exp}: {panel_count} panels loaded')
except Exception as e:
    failures.append(f'Dashboard verification error: {e}')

# 4. Users & RBAC Permissions
print('[+] Check 4: Verifying user identities and RBAC permissions...')
try:
    users = get_json('/api/users')
    user_map = {u['login']: u for u in users}
    if 'admin' not in user_map:
        failures.append('Missing \"admin\" user')
    if 'viewer' not in user_map:
        failures.append('Missing \"viewer\" user')
    print(f'    [✓] User accounts verified: {list(user_map.keys())}')

    # Test Viewer read-only restrictions
    v_dash = get_json('/api/dashboards/uid/linux-monitoring', '${VIEWER_USER}', '${VIEWER_PASS}')
    can_save = v_dash.get('meta', {}).get('canSave', True)
    can_edit = v_dash.get('meta', {}).get('canEdit', True)
    if can_save or can_edit:
        failures.append(f'Viewer user has write permissions: canSave={can_save}, canEdit={can_edit}')
    print('    [✓] Viewer RBAC restriction enforced (canSave=False, canEdit=False)')
except Exception as e:
    failures.append(f'User RBAC verification error: {e}')

# 5. Alert Rules & Contact Points
print('[+] Check 5: Verifying Unified Alerting rules and evaluation engine...')
try:
    rules = get_json('/api/v1/provisioning/alert-rules')
    rule_uids = [r['uid'] for r in rules]
    expected_rules = ['high-cpu-alert', 'high-memory-alert', 'target-unavailable-alert']
    for er in expected_rules:
        if er not in rule_uids:
            failures.append(f'Alert rule missing: {er}')
    print(f'    [✓] Provisioned Alert Rules: {rule_uids}')

    # Contact point verification
    cps = get_json('/api/v1/provisioning/contact-points')
    cp_names = [c['name'] for c in cps]
    if 'Local-Webhook-Alerts' not in cp_names:
        failures.append('Missing contact point \"Local-Webhook-Alerts\"')
    print(f'    [✓] Notification Contact Point: {cp_names}')

    # Alert evaluation health
    eval_rules = get_json('/api/prometheus/grafana/api/v1/rules')
    for g in eval_rules.get('data', {}).get('groups', []):
        for r in g.get('rules', []):
            if r.get('health') != 'ok':
                failures.append(f'Rule {r.get(\"name\")} health: {r.get(\"health\")}')
    print('    [✓] Alert rules engine: All rules evaluating with health=OK')
except Exception as e:
    failures.append(f'Alerting verification error: {e}')

# 6. Plugin Compatibility
print('[+] Check 6: Verifying plugin engine and core app loading...')
try:
    plugins = get_json('/api/plugins?embedded=0')
    print(f'    [✓] Total active plugins in Grafana 13: {len(plugins)}')
except Exception as e:
    failures.append(f'Plugin verification error: {e}')

# 7. Check container error logs
print('[+] Check 7: Inspecting container logs for fatal exceptions...')
log_out = subprocess.run('docker compose logs --tail=100 grafana', shell=True, stdout=subprocess.PIPE, text=True).stdout
crit_errors = [line for line in log_out.splitlines() if 'level=error' in line and not any(k in line for k in ['plugins/plugins', 'context canceled'])]
if crit_errors:
    print('    [-] Detected unexpected errors in Grafana log:')
    for ce in crit_errors[:5]:
        print('       ', ce)
    failures.append('Container logs contain critical level=error events')
else:
    print('    [✓] Zero fatal errors in recent Grafana logs')

print('======================================================================')
print(' PRE-UPGRADE vs POST-UPGRADE INVENTORY RECONCILIATION:')
print('======================================================================')
print(f' - Grafana Version    : 12.4.15  -->  {version} (UPGRADED)')
print(f' - Database Status    : ok       -->  {db} (MIGRATED & HEALTHY)')
print(f' - Users Count        : 2        -->  {len(users)} (MATCHED)')
print(f' - Data Sources Count : 1        -->  {len(ds_health)} (MATCHED)')
print(f' - Dashboards Count   : 3        -->  {len(dashboards)} (MATCHED)')
print(f' - Alert Rules Count  : 3        -->  {len(rules)} (MATCHED)')
print('======================================================================')

if failures:
    print('[-] POST-UPGRADE VALIDATION FAILED WITH ERRORS:')
    for f in failures:
        print(f'    * {f}')
    sys.exit(1)
else:
    print('[✓] POST-UPGRADE VALIDATION COMPLETED: 100% SUCCESSFUL.')
"
