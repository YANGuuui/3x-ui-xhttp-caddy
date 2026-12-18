#!/usr/bin/env bash
# Run only in a fresh disposable container. No network listeners outside loopback.
set -Eeuo pipefail
[[ $EUID == 0 && -f /.dockerenv && $PWD == /src ]]
source ./install.sh
tx_init
export LC_ALL=C
tx_detect
[[ $FAMILY == "$1" ]]
if [[ -f /etc/armbian-release ]]; then [[ ${PLATFORM,,} == armbian* ]]; fi
# Only the disposable Arch CI image gets a full update. Hosts use their existing sync DB.
if [[ $FAMILY == arch ]]; then pacman -Syu --noconfirm </dev/null; fi
tx_deps
tx_deps
bash install.sh --detect --protocols 1,2,9
bash install.sh --plan --auto --domains panel.example.com node.example.com
# Exercise account creation and service file generation without a systemd PID 1.
systemctl() { [[ $* == daemon-reload ]]; }
TMP=$(mktemp -d)
UNITS=$TMP
TLS=$BASE/tls
tx_services
tx_services
[[ -s $UNITS/tx-caddy.service && $(id -u tx-panel) != 0 ]]
echo "$PLATFORM $ARCH package and account checks OK"
runuser -u tx-panel -- /bin/bash tests/loopback.sh
echo "$PLATFORM $ARCH HTTPS subscription and REALITY OK"
