#!/usr/bin/env bash
# Only on a disposable GitHub-hosted Ubuntu VM. All listeners bind loopback.
set -Eeuo pipefail
umask 077
[[ $EUID == 0 && ${TX_DISPOSABLE_RUNNER:-} == yes && -d /run/systemd/system ]]
[[ ! -e /opt/3x-caddy && ! -e /var/lib/3x-caddy && ! -e /var/backups/3x-caddy ]]
cd "$(dirname "$0")/.."
lab=$(mktemp -d /var/tmp/tx-upgrade-test.XXXXXXXXXX)
chmod 755 "$lab"
base=/opt/3x-caddy
cleanup() {
    if [[ $? != 0 ]]; then
        systemctl show tx-cert.timer tx-cert.service -p ActiveState -p Result -p ExecMainStatus || :
        journalctl -u tx-caddy -n 100 --no-pager -o cat | grep -iE 'fail|error|permission' | tail -n 5 |
            sed -E 's/[a-zA-Z0-9_-]{18,}/.../g' || :
    fi
    systemctl stop tx-cert.timer tx-cert.service tx-panel tx-caddy 2>/dev/null || :
    systemctl unset-environment SSL_CERT_FILE CURL_CA_BUNDLE || :
}
trap cleanup EXIT
trap 'echo "update test failed at line $LINENO" >&2' ERR
curl -qfsSL --retry 3 https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/4e13f6f38dab86caf433729b5ef529213b27138f/install.sh -o "$lab/original"
echo "d95ce3963fd82913d6b5dcf04169fc6d816b5ca8f420d18f6eedea95564001ce  $lab/original" | sha256sum -c -
# Exercise actual database/component upgrades using the pinned old installer.
sed -i -e 's/XUI=3.12.0/XUI=3.11.0/' -e 's/CADDY=2.11.9/CADDY=2.11.8/' \
    -e 's/1ec662ba9339c97e827e8f6ddf6f3487421203dc95151bb587f68399416bafd2/0ddfa4702f595442e2962acd81addc768fdacaa4ff2672c971a0463dae744916/' \
    -e 's/5b8cb7faf8726a2028ad96a66e54e6e81e8f361bc6175e5d22bbd997cc5177fb/f032f8805e4df2ce5e1a8a624495c91e9ff763d8ff3ceddadd4784a07c472f40/' "$lab/original"
printf '127.0.0.1 panel.example.com node.example.com web.example.com next.example.com\n' >> /etc/hosts
openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$lab/node.key" -out "$lab/node.crt" -days 1 -subj '/CN=node.example.com' \
    -addext 'subjectAltName=DNS:node.example.com,DNS:panel.example.com,DNS:web.example.com,DNS:next.example.com'
cat /etc/ssl/certs/ca-certificates.crt "$lab/node.crt" > "$lab/bundle.pem"
export CURL_CA_BUNDLE="$lab/bundle.pem" SSL_CERT_FILE="$lab/bundle.pem"
# systemd does not inherit the test shell's private CA bundle.
systemctl set-environment SSL_CERT_FILE="$lab/bundle.pem" CURL_CA_BUNDLE="$lab/bundle.pem"
# Use local TLS material, a cache for verified packages and the real systemd services.
for script in "$lab/original" install.sh; do
    sed -e 's/local k=\$1 bind=\x24{2:-}/local k=$1 bind=127.0.0.1/' \
        -e 's/^ *tx_preflight$/    :/' \
        -e '/^    admin off$/a\    auto_https off' \
        -e '/^GLOBAL$/a\    printf "http://127.0.0.1:80 {\\n    respond 404\\n}\\n"' \
        -e 's/^tx_caddyfile() {/tx_raw_sites() {/' \
        -e 's/^tx_download() {/tx_network_download() {/' \
        -e '/^if .*BASH_SOURCE.*tx_main/d' \
        "$script" > "$lab/$(basename "$script").test"
    cat >> "$lab/$(basename "$script").test" <<'FIXTURE'
tx_caddyfile() {
    tx_raw_sites "$@" | sed '/^.*\.example\.com {/a\    bind 127.0.0.1\n    tls /var/lib/3x-caddy/tx-caddy/caddy/certificates/test/node.example.com/node.example.com.crt /var/lib/3x-caddy/tx-caddy/caddy/certificates/test/node.example.com/node.example.com.key'
}
tx_download() {
    local path=$CACHE/$3
    if [[ ! -f $path ]]; then tx_network_download "$1" "$path" "$3"; fi
    echo "$3  $path" | sha256sum -c - >/dev/null
    cp "$path" "$2"
}
tx_main "$@"
FIXTURE
done
export CACHE=$lab/cache
mkdir "$CACHE"
# Supply the key to the unprivileged Caddy user after the install creates it.
sed -i '/^    tx_services$/a\    dest=$STATE/$EDGE/caddy/certificates/test/$NODE\n    install -o "$EDGE" -g "$EDGE" -m700 -d "$STATE/$EDGE/caddy" "$dest"\n    for ext in crt key; do install -o "$EDGE" -g "$EDGE" -m600 "${CACHE%/*}/node.$ext" "$dest/$NODE.$ext"; done' "$lab/original.test" "$lab/install.sh.test"
# Avoid writing credentials to the CI log.
bash "$lab/original.test" --auto --protocols 1,2 --domains panel.example.com node.example.com > "$lab/report"
echo 'Original 1,2 install OK'
(cd "$base"; sha256sum x-ui caddy) > "$lab/old"
db=$(sed -n 's!^Environment=XUI_DB_FOLDER=!!p' /etc/systemd/system/tx-panel.service)/x-ui.db
sql() { runuser -u tx-panel -- sqlite3 -batch -bail "$db" "$1"; }
header() { head -4 "$base/access.txt" | sha256sum; }
original_ids=1,2
identity() {
    sql "SELECT username,password FROM users; SELECT email,sub_id,uuid,auth,password FROM clients;
         SELECT id,port,stream_settings FROM inbounds WHERE id IN ($original_ids);" | sha256sum
}
systemctl stop tx-panel
hash=$(openssl rand -hex 22 | htpasswd -niBC 10 updated | cut -d: -f2)
sql "UPDATE users SET username='updated',password='$hash';"
systemctl start tx-panel
before=$(identity)
address=$(header)
check() {
    [[ $(identity) == "$before" && $(header) == "$address" ]]
    [[ $(sql "SELECT count(*) FROM api_tokens WHERE name LIKE 'tx-update-%'") == 0 ]]
    [[ $(grep -Ec '^(vless|hysteria2|tuic|trojan|vmess|ss)://' "$base/access.txt") == "$(sql 'SELECT count(*) FROM inbounds WHERE enable=1')" ]]
    systemctl is-active --quiet tx-caddy
    systemctl is-active --quiet tx-panel
    [[ ! -f /var/backups/3x-caddy/pending ]]
}
update() { bash "$lab/install.sh.test" --update --auto "$@"; }
update --plan --site docs --ech --protocols 1,2,9
[[ ! -e /var/backups/3x-caddy ]]
update
check
echo 'Existing account and subscription preserved without the current password'
[[ $(cd "$base"; sha256sum -c "$lab/old" 2>/dev/null | grep -c FAILED || :) == 2 ]]
echo 'Upgraded 3X-UI 3.11.0 and Caddy 2.11.8'
manager=/usr/local/bin/3x
"$manager" version
"$manager" check
before_pid=$(systemctl show tx-panel tx-caddy -p MainPID)
update > "$lab/result"
grep -q '已是最新版' "$lab/result"
[[ $(systemctl show tx-panel tx-caddy -p MainPID) == "$before_pid" ]]
sed 's/^    VERSION=2.3.0$/    VERSION=2.3.1/' "$lab/install.sh.test" > "$lab/script-only"
bash "$lab/script-only" --update --auto > "$lab/result"
grep -q '仅更新管理脚本' "$lab/result"
[[ $(systemctl show tx-panel tx-caddy -p MainPID) == "$before_pid" ]]
echo 'No-op and script-only upgrade without restart OK'
# Add TUIC with 3.12, then test preservation and reactivation of all three.
update --protocols 1,2,3
check
original_ids=1,2,3
before=$(identity)
update --site docs --protocols 1,2,9 --ech
check
[[ -s $base/ech-state && $(sql 'SELECT enable FROM inbounds WHERE id=3;') == 0 ]]
cmp "$base/www/index.html" sites/docs/index.html
reality=$(sql "SELECT stream_settings FROM inbounds WHERE tag='in-9'" | sha256sum)
echo 'Updated 1,2,9 with ECH and docs OK'
printf '0\n' | "$manager" > "$lab/menu"
"$manager" check
"$manager" info > "$lab/info"
"$manager" links > "$lab/links"
"$manager" qr 1 > "$lab/qr"
[[ -s $lab/qr ]]
"$manager" logs > "$lab/logs"
"$manager" status
# Force Caddy to rotate in this disposable environment only.
systemctl stop tx-caddy
for meta in /var/lib/3x-caddy/tx-caddy/caddy/ech/configs/*/meta.json; do
    jq '.created="2020-01-01T00:00:00Z"' "$meta" > "$lab/meta"
    cat "$lab/meta" > "$meta"
done
cp "$base/access.txt" "$lab/pre-rotation"
systemctl start tx-caddy
sleep 2
grep -q '^OnActiveSec=3min$' /etc/systemd/system/tx-cert.timer
systemctl start tx-cert.service
! cmp -s "$lab/pre-rotation" "$base/access.txt" || exit 1
"$manager" check
"$manager" sync
check
echo 'ECH timer replay and link refresh OK'
"$manager" backup
"$manager" backups
manual=$(basename /var/backups/3x-caddy/manual-*)
"$manager" verify "$manual"
echo bad > "/var/backups/3x-caddy/$manual/app/extra"
if "$manager" verify "$manual"; then exit 1; fi
rm "/var/backups/3x-caddy/$manual/app/extra"
if "$manager" restore "$manual" <<< NO; then exit 1; fi
echo '<!-- manual edit -->' >> "$base/www/index.html"
cp "$base/www/index.html" "$lab/custom.html"
update --protocols 1,2,3 --no-ech
check
[[ ! -e $base/ech-state && $(sql 'SELECT enable FROM inbounds WHERE id=3;') == 1 ]]
cmp "$base/www/index.html" "$lab/custom.html"
update --protocols 1,2,9 --ech
check
[[ $(sql "SELECT stream_settings FROM inbounds WHERE tag='in-9'" | sha256sum) == "$reality" ]]
echo 'Re-enabled original REALITY keys and preserved manual HTML'
# Run as a separate process with errexit on, so ERR/EXIT handling is realistic.
sed '/^    tx_update_verify$/a\    tx_die "CI simulated post-update failure"' "$lab/install.sh.test" > "$lab/fault.sh"
if bash "$lab/fault.sh" --update --auto --protocols 2,3 --site none --no-ech; then exit 1; fi
check
[[ -s $base/ech-state && $(sql "SELECT enable FROM inbounds WHERE tag='in-9'") == 1 ]]
cmp "$base/www/index.html" "$lab/custom.html"
for _ in {1..20}; do
    if curl -qfsS --noproxy '*' --resolve node.example.com:443:127.0.0.1 https://node.example.com/ \
        -o "$lab/live" 2>/dev/null && cmp -s "$lab/live" "$lab/custom.html"; then break; fi
    sleep 1
done
cmp "$lab/live" "$lab/custom.html"
echo 'Automatic rollback with real systemd and HTTPS OK'
# A killed shell cannot run its EXIT trap. The next invocation must recover first.
sed '/^    tx_update_files$/a\    trap - EXIT; exit 99' "$lab/install.sh.test" > "$lab/interrupted.sh"
rc=0
bash "$lab/interrupted.sh" --update --auto --site none || rc=$?
[[ $rc == 99 && -e /var/backups/3x-caddy/pending ]]
update
check
cmp "$base/www/index.html" "$lab/custom.html"
echo 'Interrupted update recovered on next run OK'
update --protocols all --site none --no-ech
check
[[ $(sql 'SELECT count(*) FROM inbounds WHERE enable=1;') == 9 ]]
echo 'All nine protocols on the original subscription OK'
[[ $(find /var/backups/3x-caddy -mindepth 1 -maxdepth 1 -type d -name 'update-*' | wc -l) == 3 ]]
"$manager" restore "$manual" <<< RESTORE
check
cmp "$base/www/index.html" sites/docs/index.html
"$manager" check
"$manager" service stop <<< STOP
if "$manager" doctor > "$lab/diagnosis" 2>&1; then exit 1; fi
grep -q 'TCP 443 没有监听' "$lab/diagnosis"
grep -q 'UDP 8443 没有监听' "$lab/diagnosis"
grep -q 'tx-caddy 未运行' "$lab/diagnosis"
grep -q 'TLS .*验证失败' "$lab/diagnosis"
grep -q '订阅请求失败' "$lab/diagnosis"
"$manager" service start
sleep 3
"$manager" check
# Only on the disposable runner. Snapshot through a loopback SSH daemon with
# its own keys; keep the stream private and discard the server before import.
"$manager" migrate | grep -q -- --migrate
echo '<!-- user edit survives migration -->' >> "$base/www/index.html"
install -m600 /dev/null "$base/www/private-test.txt"
cp "$base/access.txt" "$lab/pre-move"
pass='isolated-ci-only-2026'
printf '%s\n%s\n' "$pass" "$pass" | "$manager" export
bundle=$(find /var/backups/3x-caddy -name migration.gpg -print -quit)
[[ -s $bundle && $(stat -c %a "$bundle") == 600 ]]
(cd "$base" && sha256sum www/index.html Caddyfile tls/node.crt tls/node.key ech-state) > "$lab/origin-files"
if bash "$lab/install.sh.test" --migrate --from localhost > "$lab/refusal" 2>&1; then exit 1; fi
grep -q '不会覆盖' "$lab/refusal"
(
    source ./install.sh
    tx_init
    keys=$(mktemp -d /root/tx-ci-keys.XXXXXXXXXX)
    ssh-keygen -q -t ed25519 -N '' -f "$keys/host"
    ssh-keygen -q -t ed25519 -N '' -f "$keys/client"
    printf '[127.0.0.1]:42022 %s\n' "$(cat "$keys/host.pub")" > "$keys/known"
    printf 'restrict %s\n' "$(cat "$keys/client.pub")" > "$keys/auth"
    mkdir -p /run/sshd
    /usr/sbin/sshd -D -f /dev/null -h "$keys/host" -p 42022 -o ListenAddress=127.0.0.1 \
        -o PidFile="$keys/pid" -o AuthorizedKeysFile="$keys/auth" -o UsePAM=yes \
        -o PasswordAuthentication=no -o AuthenticationMethods=publickey -o PermitRootLogin=prohibit-password \
        -E "$keys/log" &
    daemon=$!
    trap 'kill "$daemon" 2>/dev/null || :; rm -rf -- "$keys"' EXIT
    for _ in {1..30}; do [[ -s $keys/pid ]] && break; sleep 0.2; done
    ssh() { command ssh -F /dev/null -o BatchMode=yes -o UserKnownHostsFile="$keys/known" -i "$keys/client" "$@"; }
    tx_move_args root@127.0.0.1 42022
    if ! tx_move_pull > "$lab/transfer.gz"; then
        tail -n 5 "$keys/log" | sed -E 's/[A-Za-z0-9+\/=]{22,}/.../g' >&2
        exit 1
    fi
    gzip -t "$lab/transfer.gz"
    echo 'Online export over authenticated SSH OK'
)
check
"$manager" uninstall --plan
if "$manager" uninstall <<< NO; then exit 1; fi
check
"$manager" uninstall <<< UNINSTALL
[[ ! -e $base && ! -e /var/lib/3x-caddy && ! -L $manager && -f /var/backups/3x-caddy/$manual/ready ]]
echo 'Verified retention, selective restore, service management and uninstall OK'
# Reuse the runner as an empty target. Replay the exact bytes delivered over SSH.
sed -e '/^tx_main "\$@"/i tx_move_pull() { cat "$CACHE/../transfer.gz"; }' "$lab/install.sh.test" > "$lab/move.sh"
migrate() { bash "$lab/move.sh" --migrate --from 127.0.0.1; }
cp "$lab/transfer.gz" "$lab/good.gz"
truncate -s 42 "$lab/transfer.gz"
if migrate > "$lab/bad-move" 2>&1; then exit 1; fi
[[ ! -e $base && ! -e /var/lib/3x-caddy ]]
mv "$lab/good.gz" "$lab/transfer.gz"
bash "$lab/move.sh" --migrate --from 127.0.0.1 --plan
if bash "$lab/move.sh" --import "$bundle" --plan <<< wrong > "$lab/wrong" 2>&1; then exit 1; fi
grep -q '解密失败' "$lab/wrong"
bash "$lab/move.sh" --import "$bundle" --plan <<< "$pass"
[[ ! -e $base && ! -e /var/lib/3x-caddy && ! -e /etc/systemd/system/tx-panel.service ]]
sed '/^    tx_move_compare$/i\    echo corrupt >> "$BASE/www/index.html"' "$lab/move.sh" > "$lab/move-fail.sh"
if bash "$lab/move-fail.sh" --migrate --from 127.0.0.1 > "$lab/fail-move" 2>&1; then exit 1; fi
if ! grep -q '网站内容与快照不一致' "$lab/fail-move"; then tail -n 12 "$lab/fail-move"; exit 1; fi
[[ ! -e $base && ! -e /var/lib/3x-caddy && ! -e /etc/systemd/system/tx-panel.service ]]
echo 'Truncated transfer rejected and failed deployment cleaned up OK'
migrate
check
(cd "$base" && sha256sum -c "$lab/origin-files")
cmp "$base/access.txt" "$lab/pre-move"
[[ $(stat -c %a "$base/www/private-test.txt") == 600 && $(stat -c %a "$base/access.txt") == 600 ]]
"$manager" check
[[ -x $base/xray-linux-amd64 && $(readlink "${db%/*}/bin/xray-linux-amd64") == "$base/xray-linux-amd64" ]]
echo 'Migration preserved credentials, subscription, links, ECH, TLS and website OK'
"$manager" uninstall <<< UNINSTALL
sed '/^tx_main "\$@"/i tx_download() { exit 91; }' "$lab/install.sh.test" > "$lab/offline"
bash "$lab/offline" --import "$bundle" <<< "$pass"
check
cmp "$base/access.txt" "$lab/pre-move"
(cd "$base" && sha256sum -c "$lab/origin-files")
"$manager" doctor
"$manager" domain panel web.example.com --plan
cmp "$base/access.txt" "$lab/pre-move"
sed '/^    tx_update_selection;$/a\    tx_die "simulated switch error"' "$base/install.sh" > "$lab/switch-error"
grep -q 'simulated switch error' "$lab/switch-error"
if bash "$lab/switch-error" domain panel web.example.com <<< CHANGE > "$lab/sw-log" 2>&1; then exit 1; fi
if ! grep -q 'simulated switch error' "$lab/sw-log"; then tail -n 8 "$lab/sw-log"; exit 1; fi
cmp "$base/access.txt" "$lab/pre-move"
"$manager" check
"$manager" domain panel web.example.com <<< CHANGE
cmp <(sed -n '2,4p' "$base/access.txt") <(sed -n '2,4p' "$lab/pre-move")
grep -q '^面板 https://web.example.com/' "$base/access.txt"
head -n 3 "$base/access.txt" > "$lab/new-panel"
"$manager" domain node next.example.com <<< CHANGE
cmp <(head -n 3 "$base/access.txt") "$lab/new-panel"
cmp <(sed -n '4p' "$base/access.txt") <(sed -n '4s/node.example.com/next.example.com/p' "$lab/pre-move")
[[ $(sql "SELECT count(*) FROM hosts WHERE address='node.example.com';") == 0 ]]
"$manager" doctor
echo 'Offline deployment without downloads, domain rollback and independent changes OK'
"$manager" uninstall <<< UNINSTALL
# Cancel the custom path before dependency changes, then use the two-domain entry.
printf '2\npanel.example.com\nnode.example.com\n\nn\n3\n\n\nn\n' | bash "$lab/install.sh.test" > "$lab/cancel"
grep -q '已取消' "$lab/cancel"
[[ ! -e $base && ! -e /var/lib/3x-caddy && ! -L $manager ]]
printf 'panel.example.com\nnode.example.com\n' | bash "$lab/install.sh.test" --auto > "$lab/new-install"
"$manager" version
"$manager" check
db=$(sed -n 's!^Environment=XUI_DB_FOLDER=!!p' /etc/systemd/system/tx-panel.service)/x-ui.db
[[ $(sql 'SELECT group_concat(tag) FROM (SELECT tag FROM inbounds WHERE enable=1 ORDER BY tag)') == in-1,in-2,in-9 ]]
printf '0\n' | "$manager" > "$lab/new-menu"
printf '1\n' | bash "$lab/install.sh.test" > "$lab/again"
grep -q '异常 0 项' "$lab/again"
printf '2\n' | bash "$lab/install.sh.test" > "$lab/preview"
grep -q '保留  Hysteria2' "$lab/preview"
grep -q '4/4' "$lab/new-install"
echo 'Cancel, fresh two-domain install, repeated entry and update preview OK'
