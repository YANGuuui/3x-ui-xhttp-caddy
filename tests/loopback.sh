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
pid='' edge='' client='' server=''
cleanup() {
    for child in "$client" "$server"; do
        if [[ -n $child ]]; then kill "$child" 2>/dev/null || true; wait "$child" || true; fi
    done
    if [[ -n $edge ]]; then kill "$edge" 2>/dev/null || true; wait "$edge" || true; fi
    if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
    rm -rf -- "$TMP"
}
trap cleanup EXIT
PANEL_HOST=panel.example.com NODE=node.example.com
LOGIN=demo PASS=$(tx_random 18)
REALITY_TARGET=$LOOP:36443
tx_select "${1:-}"
tx_packages
AUTO=1 SITE=${3:-blog}
if [[ $SITE == custom ]]; then
    SITE_DIR=$TMP/public
    mkdir -p "$SITE_DIR/styles"
    echo '<h1>Local test</h1>' > "$SITE_DIR/index.html"
    echo 'body{color:teal}' > "$SITE_DIR/styles/main.css"
fi
tx_site_choice
tx_install_site
tx_save
SITE=none
ECH=0
tx_load
[[ $ECH == "${2:-0}" && $SITE == "${3:-blog}" ]]
homepage=200
if [[ $SITE == none ]]; then homepage=404; fi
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
site_code() {
    curl -q --noproxy '*' --cacert node.crt --resolve "$1:36443:$LOOP" -sS -m 5 \
        -o "$TMP/page" -w '%{http_code}' "https://$1:36443/$2"
}
verify_site() {
    [[ $(site_code "$PANEL_HOST" '') == 404 ]]
    [[ $(site_code "$NODE" '') == "$homepage" ]]
    if [[ $SITE != none ]]; then
        cmp "$TMP/page" "$BASE/www/index.html"
        if [[ $SITE == custom ]]; then
            [[ $(site_code "$NODE" styles/main.css) == 200 ]]
            cmp "$TMP/page" "$SITE_DIR/styles/main.css"
        else
            diff -qr "$repo/sites/$SITE" "$BASE/www"
            if [[ $SITE == gallery ]]; then
                [[ $(site_code "$NODE" AS11-40-5903.webp) == 200 ]]
                cmp "$TMP/page" "$BASE/www/AS11-40-5903.webp"
            fi
        fi
    fi
    for path in access.txt pending Caddyfile install.sh site node ; do
        [[ $(site_code "$NODE" "$path") == 404 ]]
    done
    echo "Website $SITE and route isolation OK"
}
verify_sub() {
    tx_login
    curl -q --noproxy '*' --cacert node.crt --resolve "$NODE:36443:$LOOP" --retry 5 --retry-connrefused \
        -fsS "https://$NODE:36443/$SUB_PATH/$SUB_ID" -A 'v2rayN/7.0' > body
    tx_validate
}
verify_reality() {
    # The panel blocks private destinations. Run its generated inbound on a test
    # port with a loopback-only destination, leaving the panel rules untouched.
    local -a xray=("$BASE"/xray-linux-*)
    local code
    jq -e '
        [.inbounds[] | select(.streamSettings.security=="reality")] |
        select(length==1 and .[0].settings.clients[0].flow=="xtls-rprx-vision" and
               .[0].listen=="127.0.0.1" and .[0].port==11443) |
        {inbounds:[(.[0] | .port=36444)],outbounds:[{protocol:"freedom",
            settings:{redirect:"127.0.0.1:36443",
              finalRules:[{action:"allow",ip:["127.0.0.1"],port:36443,network:"tcp"}]}}]}' bin/config.json >server.json
    jq -Rn -e '
        inputs | select(contains("security=reality")) |
        capture("^vless://(?<id>[^@]+)@[^?]+[?](?<params>[^#]+)") |
        (.params | split("&") | map(split("=") | {key:.[0],value:.[1]}) | from_entries) as $q |
        {inbounds:[{listen:"127.0.0.1",port:36445,protocol:"socks",settings:{auth:"noauth"}}],
         outbounds:[{protocol:"vless",settings:{vnext:[{address:"127.0.0.1",port:36444,
             users:[{id:.id,encryption:$q.encryption,flow:$q.flow}]}]},
             streamSettings:{network:$q.type,security:$q.security,realitySettings:{
                 serverName:$q.sni,password:$q.pbk,shortId:$q.sid,fingerprint:$q.fp}}}]}' <links >client.json
    "${xray[0]}" run -c server.json >server.log 2>&1 &
    server=$!
    "${xray[0]}" run -c client.json >client.log 2>&1 &
    client=$!
    for _ in {1..8}; do
        code=$(curl -q --noproxy '' --socks5-hostname "$LOOP:36445" --cacert node.crt \
            -s -m 4 -o /dev/null -w '%{http_code}' "https://$NODE:36443/" || :)
        if [[ $code == "$homepage" ]]; then echo 'REALITY Vision HTTPS transfer OK'; return 0; fi
        sleep 0.3
    done
    echo 'REALITY Vision HTTPS transfer failed' >&2
    return 1
}
start_caddy
verify_site
"$BASE/x-ui" >panel.log 2>&1 &
pid=$!
tx_configure "$LOOP"
kill "$pid"
wait "$pid" || true
"$BASE/x-ui" >>panel.log 2>&1 &
pid=$!
verify_sub
if [[ " ${KEYS[*]} " == *' 9 '* ]]; then verify_reality; fi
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
