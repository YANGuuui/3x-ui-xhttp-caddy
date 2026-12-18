#!/usr/bin/env bash
# Extract the official Orange Pi 5 userspace without mounting its kernel or booting the board.
set -Eeuo pipefail
[[ ${RUNNER_ENVIRONMENT:-} == github-hosted && $(uname -m) == aarch64 ]]
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
image=Armbian_26.8.0-trunk.400_Orangepi5_forky_vendor_6.1.115_minimal.img.xz
curl -qfsSL --retry 3 "https://github.com/armbian/os/releases/download/26.8.0-trunk.400/$image" -o disk.xz
echo 'b00d7768cc14066c37ccef3e5b306e2c18eb303fc8ffa48a31a24e3297faabc2  disk.xz' | sha256sum -c -
xz -d disk.xz
if ! command -v sfdisk >/dev/null; then sudo apt-get update; sudo apt-get install -y fdisk; fi
offset=$(sfdisk --json disk | jq -er '.partitiontable | (.partitions | max_by(.size) | .start) * .sectorsize')
tail -c "+$((offset+1))" disk > fs.img
# Filesystem extraction runs in a throwaway, unprivileged container.
docker run --rm -v "$tmp:/input:ro" ubuntu:24.04 bash -euc '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update >&2
    apt-get install -y --no-install-recommends e2fsprogs >&2
    mkdir /rootfs
    debugfs -R "rdump / /rootfs" /input/fs.img >&2
    cd /rootfs
    test -s etc/armbian-release
    test -x bin/bash
    tar --exclude=./dev --exclude=./boot --exclude=./lib/modules -cf - .
' | docker import - tx-armbian:ci
