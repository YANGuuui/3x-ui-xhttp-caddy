#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
source ./install.sh
tx_init
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/etc"
tx_machine x86_64; [[ $ARCH == amd64 ]]
tx_machine aarch64; [[ $ARCH == arm64 ]]
if (tx_machine armv7l) 2>/dev/null; then exit 1; fi
for row in debian:12:apt ubuntu:24.04:apt armbian:25:apt rocky:9.5:rpm rocky:10:rpm \
           almalinux:9:rpm almalinux:10.1:rpm centos:9:rpm centos:10:rpm fedora:43:rpm arch::arch archarm::arch; do
    IFS=: read -r id version family <<< "$row"
    printf 'ID="%s"\nVERSION_ID="%s"\nNAME="CentOS Stream"\n' "$id" "$version" > "$tmp/etc/os-release"
    tx_platform "$tmp/etc"
    [[ $FAMILY == "$family" ]]
done
for id in debian ubuntu; do
    touch "$tmp/etc/armbian-release"
    echo "ID=$id" > "$tmp/etc/os-release"
    tx_platform "$tmp/etc"
    [[ $PLATFORM == "Armbian ($id)" && $FAMILY == apt ]]
done
for row in 'ID=centos\nVERSION_ID=9\nNAME="CentOS Linux"' 'ID=rocky\nVERSION_ID=8' 'ID=alpine\nID_LIKE=debian'; do
    printf '%b\n' "$row" > "$tmp/etc/os-release"
    if (tx_platform "$tmp/etc") 2>/dev/null; then exit 1; fi
done
printf 'ID=ubuntu\nBAD=$(touch %s/untrusted)\n' "$tmp" > "$tmp/etc/os-release"
tx_platform "$tmp/etc"
[[ ! -e $tmp/untrusted ]]
echo 'OS metadata and CPU checks OK'
(
    PATH=/nonexistent
    FAMILY=rpm
    if (tx_manager) 2>/dev/null; then exit 1; fi
    yum() { :; }
    tx_manager; [[ $PM == yum ]]
    dnf5() { :; }
    tx_manager; [[ $PM == dnf5 ]]
    dnf() { echo "$*"; }
    tx_manager; [[ $PM == dnf ]]
    [[ $(tx_install_deps jq) == *'install jq' ]]
    pacman() { echo "$*"; }
    FAMILY=arch
    tx_manager; [[ $PM == pacman ]]
    [[ $(tx_install_deps jq) == '-S --needed --noconfirm jq' ]]
    apt-get() { echo "$*"; }
    FAMILY=apt
    tx_manager; [[ $PM == apt-get ]]
    [[ $(tx_install_deps jq) == *'install -y --no-install-recommends jq' ]]
    [[ $(tx_firewall) == *无法确认* ]]
    ufw() { [[ $* == status ]] && echo 'Status: inactive'; }
    firewall-cmd() { echo 'not running' >&2; return 252; }
    output=$(tx_firewall)
    [[ $output == *'firewalld UFW'* && $output == *未在可查询* ]]
    ufw() { [[ $* == status ]] && echo 'Status: active'; }
    nft() { [[ $* == 'list ruleset' ]] && echo 'type filter hook input priority 0;'; }
    output=$(tx_firewall)
    [[ $output == *UFW* && $output != *nftables* ]]
    firewall-cmd() { [[ $* == --state ]] && echo running; }
    [[ $(tx_firewall) == *'firewalld UFW'* ]]
    unset -f ufw firewall-cmd
    [[ $(tx_firewall) == *nftables* ]]
    nft() { return 1; }
    [[ $(tx_firewall) == *无法确认* ]]
    iptables-save() { [[ $# == 0 ]] && echo ':INPUT DROP [0:0]'; }
    ip6tables-save() { [[ $# == 0 ]] && echo '-A INPUT -j ACCEPT'; }
    [[ $(tx_firewall) == *'iptables ip6tables'* ]]
)
echo 'Manager selection and read-only firewall detection OK'
