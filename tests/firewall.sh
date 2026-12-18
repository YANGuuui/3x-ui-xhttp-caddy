#!/usr/bin/env bash
# This fixture must run in a fresh, short-lived network namespace.
set -Eeuo pipefail
[[ $EUID == 0 && -e /proc/1/ns/net && -e /proc/self/ns/net ]]
if [[ /proc/1/ns/net -ef /proc/self/ns/net ]]; then
    echo 'Run only with unshare --net' >&2
    exit 1
fi
cd "$(dirname "$0")/.."
source ./install.sh
tx_init
tools=$(mktemp -d)
trap 'rm -rf -- "$tools"' EXIT
# Expose just one backend at a time, irrespective of the runner's frontend.
ln -s "$(command -v nft)" "$tools/nft"
nft add table inet tx_ci
nft 'add chain inet tx_ci inbound { type filter hook input priority 0; policy accept; }'
before=$(nft list ruleset)
result=$(PATH=$tools tx_firewall)
[[ $result == *nftables* && $(nft list ruleset) == "$before" ]]
echo 'nftables detected and rules unchanged'
# Exercise iptables-save with actual kernel rules, including its nft frontend.
rm "$tools/nft"
ln -s "$(command -v iptables-save)" "$tools/iptables-save"
iptables -A INPUT -i lo -j ACCEPT
before=$(iptables -S)
result=$(PATH=$tools tx_firewall)
[[ $result == *iptables* && $(iptables -S) == "$before" ]]
echo 'iptables detected and rules unchanged'
