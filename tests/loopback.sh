#!/usr/bin/env bash
# Linux integration test. No root, real domains, firewall changes or systemd required.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
# shellcheck source=install.sh
source ./install.sh
tx_init
repo=$PWD
ECH=${2:-0}
# Test processes already run under an unprivileged account.
tx_as() { shift; "$@"; }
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
ECH=0
tx_load
[[ $ECH == "${2:-0}" ]]
openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$TLS/node.key" -out "$TLS/node.crt" -days 1 -subj "/CN=$NODE" \
    -addext "subjectAltName=DNS:$NODE,DNS:$PANEL_HOST"
mkdir "$TMP/bin"
ln -s "$BASE"/xray-linux-* "$BASE"/*.dat "$TMP/bin/"
tx_seed "$TMP"
export XUI_DB_FOLDER=$TMP XUI_BIN_FOLDER=$TMP/bin XUI_LOG_FOLDER=$TMP
# The extracted executable occupies $TMP/caddy. Keep storage separate as in systemd.
export XDG_DATA_HOME=$TMP/data XDG_CONFIG_HOME=$TMP/config
cd "$TMP"
tx_caddyfile live | sed -e 's/admin off/admin off\n    auto_https off/' \
    -e 's/\.com {/.com:36443 {\n    bind 127.0.0.1\n    tls node.crt node.key/' > Caddyfile
start_caddy() {
    "$BASE/caddy" run --config Caddyfile >>caddy.log 2>&1 &
    edge=$!
    local ready=0
    for _ in {1..30}; do
        if ! kill -0 "$edge" 2>/dev/null; then break; fi
        if curl -q --noproxy '*' --cacert node.crt --resolve "$NODE:36443:$LOOP" \
            -s --max-time 3 "https://$NODE:36443/" -o /dev/null; then ready=1; break; fi
        sleep 0.3
    done
    if ((! ready)); then
        tail -n 15 caddy.log >&2
        exit 1
    fi
    if ((ECH)); then
        tx_ech_read "$XDG_DATA_HOME/caddy/ech/configs"
        go run "$repo/tests/ech.go" "$ECH_LIST"
    fi
}
verify_sub() {
    tx_login
    curl -q --noproxy '*' --cacert node.crt --resolve "$NODE:36443:$LOOP" --retry 5 --retry-connrefused \
        -fsS "https://$NODE:36443/$SUB_PATH/$SUB_ID" -A 'v2rayN/7.0' > body
    tx_validate
}
start_caddy
"$BASE/x-ui" >panel.log 2>&1 &
pid=$!
tx_configure "$LOOP"
kill "$pid"
wait "$pid" || true
"$BASE/x-ui" >>panel.log 2>&1 &
pid=$!
verify_sub
if ((ECH)); then
    old=$ECH_LIST
    kill "$edge"
    wait "$edge" || true
    edge=''
    for meta in "$XDG_DATA_HOME"/caddy/ech/configs/*/meta.json; do
        jq '.created="2020-01-01T00:00:00Z"' "$meta" > meta.new
        mv meta.new "$meta"
    done
    start_caddy
    [[ $old != "$ECH_LIST" ]]
    tx_ech_refresh "$TMP/x-ui.db" "$ECH_IDS" "$old" "$ECH_LIST"
    kill "$pid"
    wait "$pid" || true
    "$BASE/x-ui" >>panel.log 2>&1 &
    pid=$!
    verify_sub
    echo 'ECH rotation and refreshed subscription OK'
fi
echo 'HTTPS subscription OK'
