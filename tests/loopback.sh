#!/usr/bin/env bash
# Linux integration test. No root, real domains, firewall changes or systemd required.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
# shellcheck source=install.sh
source ./install.sh
tx_init
TMP=$(mktemp -d)
BASE=$TMP/installed
TLS=$TMP
pid='' edge=''
cleanup() {
    if [[ -n $edge ]]; then kill "$edge" 2>/dev/null || true; wait "$edge" || true; fi
    if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
    rm -rf -- "$TMP"
}
trap cleanup EXIT
PANEL_HOST=panel.example.com NODE=node.example.com
LOGIN=demo PASS=$(tx_random 18)
tx_select "${1:-1,2,3}"
tx_packages
tx_save
tx_load
openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$TLS/node.key" -out "$TLS/node.crt" -days 1 -subj "/CN=$NODE" \
    -addext "subjectAltName=DNS:$NODE,DNS:$PANEL_HOST"
mkdir "$TMP/bin"
ln -s "$BASE"/xray-linux-* "$BASE"/*.dat "$TMP/bin/"
tx_seed "$TMP"
export XUI_DB_FOLDER=$TMP XUI_BIN_FOLDER=$TMP/bin XUI_LOG_FOLDER=$TMP
export XDG_DATA_HOME=$TMP XDG_CONFIG_HOME=$TMP
cd "$TMP"
"$BASE/x-ui" >panel.log 2>&1 &
pid=$!
tx_configure "$LOOP"
kill "$pid"
wait "$pid" || true
"$BASE/x-ui" >>panel.log 2>&1 &
pid=$!
tx_caddyfile live | sed -e 's/admin off/admin off\n    auto_https off/' \
    -e 's/\.com {/.com:36443 {\n    bind 127.0.0.1\n    tls node.crt node.key/' > Caddyfile
"$BASE/caddy" run --config Caddyfile >caddy.log 2>&1 &
edge=$!
tx_login
curl -q --noproxy '*' --cacert node.crt --resolve "$NODE:36443:$LOOP" --retry 6 --retry-connrefused \
    -fsS "https://$NODE:36443/$SUB_PATH/$SUB_ID" -A 'v2rayN/7.0' > body
tx_validate
echo 'HTTPS subscription OK'
