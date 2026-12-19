#!/usr/bin/env bash
# No installs, DNS queries, systemd changes or privileged calls.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
source ./install.sh
lab=$(mktemp -d)
trap 'rm -rf -- "$lab"' EXIT
reset_guide() {
    tx_init
    BASE=$lab/app STATE=$lab/state BACKUPS=$lab/backups
    MODE=install AUTO=0 SELECTION='' PANEL_HOST='' NODE=''
}
reset_guide
mkdir "$BASE" "$BACKUPS"
tx_welcome <<< $'x\n' > "$lab/welcome"
[[ $AUTO == 1 && $MODE == install && -z $SELECTION && ! -e $STATE ]]
tx_questions <<< $'https://host/invalid\n  HTTPS://PANEL.EXAMPLE.COM./  \npanel.example.com\nnode.example.com' > "$lab/quick"
[[ $PANEL_HOST == panel.example.com && $NODE == node.example.com && ${KEYS[*]} == '1 2 9' && $SITE == blog && $ECH == 0 ]]
grep -q '只重填节点域名' "$lab/quick"
reset_guide
tx_welcome <<< 2 > /dev/null
tx_questions <<< $'panel.example.com\nnode.example.com\n10\n1,9\nmaybe\ny\n7\n3\nab\nadmin-ok\nshort\nnot-a-real-password\ndoes-not-match\nnot-a-real-password\nnot-a-real-password\ny' > "$lab/custom" 2>&1
[[ ${KEYS[*]} == '1 9' && $SITE == docs && $ECH == 1 && $LOGIN == admin-ok && $PASS == not-a-real-password ]]
if grep -Eq 'not-a-real-password|admin-ok' "$lab/custom"; then exit 1; fi
grep -q '两次密码不同' "$lab/custom"
grep -q '密码需' "$lab/custom"
reset_guide
tx_questions <<< $'panel.example.com\nnode.example.com\n2\n5\n\n\nr\np.example.org\nn.example.org\n1\nn\n2\n\n\ny' > "$lab/review"
[[ $PANEL_HOST == p.example.org && $SITE == gallery && ${KEYS[*]} == 1 ]]
reset_guide
tx_welcome <<< 3 > /dev/null
[[ $MODE == migrate ]]
tx_move_args '' '' <<< $'-oops\nadmin@192.0.2.55\n70000\n2222' > "$lab/move"
[[ $MOVE_USER == admin && $MOVE_HOST == 192.0.2.55 && $MOVE_PORT == 2222 ]]
reset_guide
touch "$BASE/pending"
tx_welcome <<< 1 > /dev/null
[[ $MODE == resume ]]
touch "$BACKUPS/pending"
tx_welcome <<< 1 > /dev/null
[[ $MODE == update && $AUTO == 1 ]]
rm -f "$BASE/pending" "$BACKUPS/pending"
touch "$BASE/configured"
echo record > "$BASE/access.txt"
tx_welcome <<< 2 > /dev/null
[[ $MODE == update && $AUTO == 1 && $PLAN == 1 ]]
reset_guide
(
    tx_select ''
    tx_ports >/dev/null
    ss() { if [[ $* == *':443' || $* == *':8443' ]]; then echo busy; fi; }
    if (tx_free_ports) > "$lab/busy" 2>&1; then exit 1; fi
    grep -q 'TCP 443' "$lab/busy"
    grep -q 'UDP 8443' "$lab/busy"
    ss() { return 0; }
    tx_dns_check() { [[ $NODE == node.example.com ]]; }
    tx_preflight <<< $'2\npanel.example.com\nnode.example.com' >/dev/null
    [[ $NODE == node.example.com ]]
)
if bash install.sh --auto --plan --domains '' node.example.com >/dev/null 2>&1; then exit 1; fi
if bash install.sh --auto --plan --domains panel.example.com panel.example.com >/dev/null 2>&1; then exit 1; fi
if bash install.sh --plan --auto --domains p.example.com n.example.com --ech --no-ech >/dev/null 2>&1; then exit 1; fi
if bash install.sh --detect --site docs >/dev/null 2>&1; then exit 1; fi
if bash install.sh --resume --domains panel.example.com node.example.com >/dev/null 2>&1; then exit 1; fi
if [[ $(uname -s) == Linux ]]; then
    (
        # Simulate deletion during the first walk. Its partial size must not leak into the retry.
        du() {
            if [[ ! -f $lab/walk ]]; then touch "$lab/walk"; echo '999999999 partial'; return 1; fi
            echo '200 complete'
        }
        df() { echo 'fs 200000 50000 150000 25% /'; }
        sleep() { :; }
        tx_space
        [[ -e $lab/walk ]]
        du() { echo '1 partial'; return 1; }
        if (tx_space) >/dev/null 2>&1; then exit 1; fi
    )
fi
# Exercise the real curl | bash input path with an independent controlling TTY.
if [[ $(uname -s) == Linux ]] && command -v script >/dev/null; then
    printf 'panel.example.com\nnode.example.com\n' |
        timeout 15 script -qec 'cat install.sh | bash -s -- --plan --auto' /dev/null > "$lab/tty"
    grep -q '面板  panel.example.com' "$lab/tty"
    grep -q '节点  node.example.com' "$lab/tty"
    printf '1,9\nn\n3\n' |
        timeout 15 script -qec 'cat install.sh | bash -s -- --plan --domains panel.example.com node.example.com' /dev/null > "$lab/tty-custom"
    grep -q 'CSS 手册 (docs)' "$lab/tty-custom"
    grep -q '公网 UDP  无' "$lab/tty-custom"
fi
echo 'Guided setup, input retries, migration, recovery and port checks OK'
