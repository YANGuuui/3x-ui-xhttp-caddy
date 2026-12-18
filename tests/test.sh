#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=install.sh
source ./install.sh
tx_init
tx_domain panel.example.com
for host in 'bad' '1.2.3.4' 'p..example.com' 'https://panel.test' 'p.example.com:443' 'a;touch.test'; do
    if tx_domain "$host"; then exit 1; fi
done
for invalid in 0 9 12 '2-4' 'all,1'; do
    if (tx_select "$invalid") 2>/dev/null; then exit 1; fi
done
tx_select ''
[[ ${KEYS[*]} == '1 2 3' ]]
tx_select '1 1,2，3'
[[ ${KEYS[*]} == '1 2 3' ]]
PANEL_HOST=panel.example.com NODE=node.example.com
LOGIN=demo PASS='test!password$23'
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT
BASE=$TMP/installed
mkdir "$TMP/release"
tx_save
tx_load
bash -n "$BASE/install.sh"
bash "$BASE/install.sh" --plan --auto --domains "$PANEL_HOST" "$NODE" >/dev/null
bash -s -- --plan --auto --domains "$PANEL_HOST" "$NODE" < install.sh >/dev/null
if grep -Fq "$PASS" "$BASE/install.sh"; then exit 1; fi
TLS=$TMP
for k in {1..8}; do
    tx_inbound "$k" | jq -e --argjson port "${PORT[k]}" '.port==$port and .enable' >/dev/null
    tx_host "$k" "$k" | jq -e --arg name "$NODE" '.hosts==[$name]' >/dev/null
done
for ((mask=1;mask<256;mask++)); do
    selection=''
    for k in {1..8}; do
        if ((mask & (1 << (k-1)))); then selection+=" $k"; fi
    done
    tx_select "$selection"
    tx_ports >/dev/null
    [[ " ${KEYS[*]}" == "$selection" ]]
    [[ ${TCP[0]} == 80 && ${TCP[1]} == 443 ]]
    config=$(tx_caddyfile live)
    [[ $config == *"handle /$ADMIN_PATH/"* && $config == *"handle /$SUB_PATH/"* ]]
    for k in {1..8}; do
        if [[ " ${KEYS[*]} " == *" $k "* && $k != 2 && $k != 3 && $k != 8 ]]; then
            [[ $config == *"${ROUTE[k]}"* && $config == *":${PORT[k]}"* ]]
        else
            [[ $config != *"${ROUTE[k]}"* ]]
        fi
    done
done
echo '255 protocol combinations OK'
