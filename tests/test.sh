#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=install.sh
source ./install.sh
bash tests/guide.sh
tx_init
tx_domain panel.example.com
(
    tx_move_args admin@192.0.2.5 2222
    [[ $MOVE_USER == admin && $MOVE_HOST == 192.0.2.5 && $MOVE_PORT == 2222 ]]
    tx_move_args 2001:db8::1 ''
    [[ $MOVE_USER == root && $MOVE_PORT == 22 ]]
    for bad in '-oProxyCommand=test' 'foo@bad@host' 'foo;id' 'ssh://host' 'a/c'; do
        if (tx_move_args "$bad" 22) 2>/dev/null; then exit 1; fi
    done
    for bad in 0 65536 -2 abc 0022; do
        if (tx_move_args host "$bad") 2>/dev/null; then exit 1; fi
    done
    if bash install.sh --migrate --site none --from host 2>/dev/null; then exit 1; fi
    if bash install.sh --from host --plan 2>/dev/null; then exit 1; fi
)
echo 'Migration arguments and conflicting flags OK'
(
    if bash install.sh --import relative --plan 2>/dev/null; then exit 1; fi
    if bash install.sh --import /file --from host --plan 2>/dev/null; then exit 1; fi
    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"' EXIT
    sleep() { :; }
    curl() {
        local out
        while [[ $1 != -o ]]; do shift; done
        out=$2
        case $3 in
            https://api.github.com/repos/MHSanaei/3x-ui/releases/tags/v1)
                echo '{"assets":[{"name":"ui.tgz","id":123}]}' > "$out" ;;
            https://api.github.com/repos/MHSanaei/3x-ui/releases/assets/123|https://api.github.com/repos/YANGuuui/3x-ui-xhttp-caddy/contents/sites/blog/index.html?ref=*)
                echo OK > "$out" ;;
            *) echo fail >> "$tmp/retries"; echo partial > "$out"; return 1 ;;
        esac
    }
    digest=$(echo OK | sha256sum | cut -d' ' -f1)
    tx_download https://github.com/MHSanaei/3x-ui/releases/download/v1/ui.tgz "$tmp/ui" "$digest"
    [[ $(wc -l < "$tmp/retries") -eq 3 ]]
    tx_download https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/1570769b2b06ce943c45294f08b5d3aa4cf2557a/sites/blog/index.html "$tmp/html" "$digest"
    if (tx_download https://github.com/MHSanaei/3x-ui/releases/download/v1/ui.tgz "$tmp/bad" "$(printf '%064d' 0)") 2>/dev/null; then exit 1; fi
)
echo 'Official fallback, retries and rejection of invalid digests OK'
for host in 'bad' '1.2.3.4' 'p..example.com' 'https://panel.test' 'p.example.com:443' 'a;touch.test'; do
    if tx_domain "$host"; then exit 1; fi
done
for invalid in 0 10 12 '2-4' 'all,1'; do
    if (tx_select "$invalid") 2>/dev/null; then exit 1; fi
done
tx_select ''
[[ ${KEYS[*]} == '1 2 9' ]]
tx_ports >/dev/null
[[ ${TCP[*]} == '80 443 11443' && ${UDP[*]} == '8443' ]]
tx_select all
[[ ${KEYS[*]} == '1 2 3 4 5 6 7 8 9' ]]
tx_select '1 1,2，3'
[[ ${KEYS[*]} == '1 2 3' ]]
PANEL_HOST=panel.example.com NODE=node.example.com
(
    DNS_DELAY=0
    AUTO=1
    tx_ech_choice
    [[ $ECH == 0 ]]
    tx_ech_choice <<< 'y' # --auto never reads optional answers
    [[ $ECH == 0 ]]
    AUTO=0
    tx_ech_choice <<< 'y'
    [[ $ECH == 1 ]]
    tx_select '2,3,8,9'
    if (tx_ech_choice) 2>/dev/null; then exit 1; fi
    tx_resolve() { if (( n<2 )); then return 1; fi; echo 11.22.33.44; }
    tx_public_dns() { return 1; }
    tx_dns_check > /dev/null
    DNS_MAX=3
    tx_resolve() { return 1; }
    tx_public_dns() { ((n>=3)) || return 1; echo 11.22.33.44; }
    tx_local_ips() { echo 11.22.33.44; }
    tx_dns_check > /dev/null
    tx_local_ips() { echo 11.22.33.45; }
    if (tx_dns_check) >/dev/null 2>&1; then exit 1; fi
    tx_public_dns() { echo 127.0.0.1; }
    tx_local_ips() { echo 127.0.0.1; }
    if (tx_dns_check) >/dev/null 2>&1; then exit 1; fi
    if tx_dns_pair 11.22.33.44 11.22.33.45; then exit 1; fi
    if tx_dns_pair '' ''; then exit 1; fi
)
(
    curl() {
        if [[ ${!#} == *type=AAAA ]]; then printf '%s\n' '{"Status":0}'; else
            printf '%s\n' '{"Status":0,"Answer":[{"type":1,"data":"11.22.33.44"}]}'
        fi
    }
    [[ $(tx_public_dns "$NODE" | tr -d '\r') == 11.22.33.44 ]]
    curl() { echo '{"Status":3}'; }
    if tx_public_dns "$NODE" 2>/dev/null; then exit 1; fi
)
echo 'DNS retries, independent resolver and ECH selection OK'
(
    AUTO=0 PLAN=0 CURRENT_SITE=custom CURRENT_ECH=1
    OLD_KEYS=(1 2 3)
    IN_ID=([1]=11 [2]=12 [3]=13)
    SITE_SET=0 ECH_SET=0 SELECTION=''
    tx_update_choices <<< $'\n\n\n' >/dev/null
    [[ ${KEYS[*]} == '1 2 3' && $SITE == custom && $SITE_SET == 0 && $ECH == 1 ]]
    SELECTION='' ECH_SET=0
    tx_update_choices <<< $'1,2,9\n3\nn\ny' >/dev/null
    [[ ${KEYS[*]} == '1 2 9' && ${NEW_KEYS[*]} == '9' && $SITE == docs && $ECH == 0 ]]
    AUTO=1 ECH_SET=0 SELECTION=2
    tx_update_choices >/dev/null
    [[ $ECH == 0 ]]
    ECH_SET=1 ECH=1
    if (tx_update_choices) >/dev/null 2>&1; then exit 1; fi
)
echo 'Interactive upgrade defaults and explicit changes OK'
LOGIN=demo PASS='test!password$23'
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT
BASE=$TMP/installed
mkdir "$TMP/release"
(
    AUTO=0
    tx_site_choice <<< ''
    [[ $SITE == blog ]]
    tx_site_choice <<< 2
    [[ $SITE == gallery ]]
    tx_site_choice <<< 3
    [[ $SITE == docs ]]
    tx_site_choice <<< 5
    [[ $SITE == none ]]
)
(
    AUTO=1
    for SITE in blog gallery docs none; do
        tx_site_choice </dev/null
    done
    SITE=bad
    if (tx_site_choice) 2>/dev/null; then exit 1; fi
    SITE=custom
    if (tx_site_choice) 2>/dev/null; then exit 1; fi
    SITE_DIR=$TMP/static
    mkdir "$SITE_DIR"
    echo 'ok' > "$SITE_DIR/index.html"
    tx_site_choice
    bash install.sh --auto --plan --site custom --site-dir "$SITE_DIR" --domains "$PANEL_HOST" "$NODE" >/dev/null
    for file in .env config.pem ; do
        touch "$SITE_DIR/$file"
        if (tx_custom_site "$TMP/release") 2>/dev/null; then exit 1; fi
        rm -- "$SITE_DIR/$file"
    done
    if [[ $(uname -s) == Linux ]]; then
        ln -s "$SITE_DIR/index.html" "$SITE_DIR/leak.html"
        if (tx_custom_site "$TMP/release") 2>/dev/null; then exit 1; fi
    fi
    rm -f -- "$TMP/release/index.html"
)
while read -r kind hash file; do
    printf '%s  sites/%s/%s\n' "$hash" "$kind" "$file" | sha256sum -c - >/dev/null
done < <(tx_site_manifest)
(
    tx_download() { cp "sites/blog/${1##*/}" "$2"; }
    tx_install_site
)
tx_save
tx_load
[[ $SITE == blog && -s $BASE/www/index.html ]]
[[ $(tx_caddyfile live) == *'file_server'* && $(tx_caddyfile bootstrap) != *'file_server'* ]]
( SITE=none; [[ $(tx_caddyfile live) != *'file_server'* ]] )
echo 'Website choices, checksums, custom files and resume OK'
bash -n "$BASE/install.sh"
bash "$BASE/install.sh" --plan --auto --domains "$PANEL_HOST" "$NODE" >/dev/null
bash "$BASE/install.sh" --plan --auto --ech --domains "$PANEL_HOST" "$NODE" >/dev/null
if bash "$BASE/install.sh" --plan --auto --ech --protocols 2,3 --domains "$PANEL_HOST" "$NODE" >/dev/null 2>&1; then exit 1; fi
for kind in blog gallery docs none; do
    output=$(bash -s -- --plan --auto --site "$kind" --domains "$PANEL_HOST" "$NODE" < install.sh)
    [[ $output == *"$kind"* ]]
done
if grep -Fq "$PASS" "$BASE/install.sh"; then exit 1; fi
TLS=$TMP
# Dummy key material for the offline tests. The integration test runs Xray.
tx_reality_keys() {
    printf 'PrivateKey: %043d\nPassword (PublicKey): %043d\nHash32: unused\n' 1 2
}
tx_inbound 9 | jq -e '.streamSettings | .security=="reality" and .network=="tcp" and
    .realitySettings.target=="127.0.0.1:443" and .realitySettings.serverNames==["node.example.com"]' >/dev/null
for k in {1..9}; do
    tx_inbound "$k" | jq -e --argjson port "${PORT[k]}" '.port==$port and .enable' >/dev/null
    tx_host "$k" "$k" | jq -e --arg name "$NODE" '.hosts==[$name]' >/dev/null
done
for ((mask=1;mask<512;mask++)); do
    selection=''
    for k in {1..9}; do
        if ((mask & (1 << (k-1)))); then selection+=" $k"; fi
    done
    tx_select "$selection"
    tx_ports >/dev/null
    [[ " ${KEYS[*]}" == "$selection" ]]
    [[ ${TCP[0]} == 80 && ${TCP[1]} == 443 ]]
    config=$(tx_caddyfile live)
    [[ $config == *"handle /$ADMIN_PATH/"* && $config == *"handle /$SUB_PATH/"* ]]
    for k in {1..9}; do
        if [[ $k == 9 ]]; then
            [[ $config != *":11443"* ]]
            if ((mask & 256)); then [[ " ${TCP[*]} " == *" 11443 "* ]]; else [[ " ${TCP[*]} " != *" 11443 "* ]]; fi
        elif [[ " ${KEYS[*]} " == *" $k "* && $k != 2 && $k != 3 && $k != 8 ]]; then
            [[ $config == *"${ROUTE[k]}"* && $config == *":${PORT[k]}"* ]]
        else
            [[ $config != *"${ROUTE[k]}"* ]]
        fi
    done
done
echo '511 protocol combinations OK'
