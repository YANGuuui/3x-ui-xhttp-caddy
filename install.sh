#!/usr/bin/env bash
# 3X-UI + Caddy, Debian/Ubuntu, Bash 5+. Keep the entry point at EOF for piped use.

tx_init() {
    BASE=/opt/3x-caddy
    STATE=/var/lib/3x-caddy
    UNITS=/etc/systemd/system
    EDGE=tx-caddy
    PANEL=tx-panel
    XUI=3.12.0
    CADDY=2.11.9
    LOOP=127.0.0.1
    WEB=32107
    SUB=32108
    LABEL=('' VLESS-XHTTP-TLS Hysteria2 TUIC-v5 VLESS-WS-TLS VLESS-gRPC-TLS Trojan-WS-TLS VMess-WS-TLS Shadowsocks)
    PROTO=('' vless hysteria tuic vless vless trojan vmess shadowsocks)
    NET=('' xhttp hysteria tuic ws grpc ws ws tcp)
    PORT=(0 32111 8443 9443 32114 32115 32116 32117 10443)
    KEYS=()
    TMP=''
    INSTALLING=0
    PREPARING=0
}

tx_die() { printf '错误：%s\n' "$*" >&2; exit 1; }

tx_cleanup() {
    local rc=$?
    set +e
    if ((rc && PREPARING)); then systemctl stop "$PANEL" 2>/dev/null; fi
    if [[ $TMP == /opt/.tx-setup.?????????? || $TMP == /run/tx-setup.?????????? ]]; then
        rm -rf -- "$TMP"
    fi
    if ((rc && INSTALLING)) && [[ -f $BASE/pending ]]; then
        printf '安装尚未完成。修复后用 bash %s/install.sh --resume 继续。\n' "$BASE" >&2
    fi
}

tx_domain() {
    local name=$1 label
    local -a labels
    [[ ${#name} -le 253 && $name =~ ^[a-z0-9.-]+\.[a-z]+$ && $name != *..* ]] || return 1
    IFS=. read -ra labels <<< "$name"
    for label in "${labels[@]}"; do
        [[ $label =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || return 1
    done
}

tx_select() {
    local selection=${1:-1,2,3} k
    local -a input
    selection=${selection//，/,}
    [[ $selection != all ]] || selection=1,2,3,4,5,6,7,8
    [[ $selection =~ ^[1-8,\ ]+$ ]] || tx_die '协议编号应在 1 到 8 之间。'
    read -ra input <<< "${selection//,/ }"
    KEYS=()
    for k in "${input[@]}"; do
        [[ $k =~ ^[1-8]$ ]] || tx_die '请用逗号或空格分隔协议编号。'
        if [[ " ${KEYS[*]} " != *" $k "* ]]; then KEYS+=("$k"); fi
    done
    ((${#KEYS[@]})) || tx_die '请选择至少一项。'
}

tx_ports() {
    local k
    TCP=(80 443)
    UDP=()
    LOCAL_PORTS=("$WEB" "$SUB" 62789)
    CERT=0
    for k in "${KEYS[@]}"; do
        case $k in
            2|3) UDP+=("${PORT[k]}"); CERT=1 ;;
            8) TCP+=("${PORT[k]}"); UDP+=("${PORT[k]}") ;;
            *) LOCAL_PORTS+=("${PORT[k]}") ;;
        esac
    done
    printf '公网 TCP  %s\n公网 UDP  %s\n' "${TCP[*]}" "${UDP[*]:-无}"
}

tx_random() { openssl rand -hex "$1"; }

tx_questions() {
    local k confirm
    if [[ -z $PANEL_HOST || $AUTO == 0 ]]; then
        if [[ ! -t 0 && ( ${BASH_SOURCE[0]-} == main || -z ${BASH_SOURCE[0]-} ) ]]; then
            exec </dev/tty || tx_die '请使用交互终端或指定 --auto --domains 面板域名 节点域名。'
        fi
    fi
    if [[ -z $PANEL_HOST ]]; then
        read -rp '面板域名：' PANEL_HOST
        read -rp '节点域名：' NODE
    fi
    PANEL_HOST=${PANEL_HOST,,}
    NODE=${NODE,,}
    PANEL_HOST=${PANEL_HOST%.}
    NODE=${NODE%.}
    if ! tx_domain "$PANEL_HOST" || ! tx_domain "$NODE"; then tx_die '请输入两个纯域名，不含协议、端口或路径。'; fi
    [[ $PANEL_HOST != "$NODE" ]] || tx_die '两个域名必须不同。'
    if [[ -z $SELECTION && $AUTO == 0 ]]; then
        for k in {1..8}; do printf '  %d. %s\n' "$k" "${LABEL[k]}"; done
        read -rp '选择协议（逗号分隔，all 全选，回车默认 1,2,3）：' SELECTION
    fi
    tx_select "$SELECTION"
    printf '面板 %s   节点 %s\n' "$PANEL_HOST" "$NODE"
    for k in "${KEYS[@]}"; do printf '  + %s\n' "${LABEL[k]}"; done
    tx_ports
    [[ $MODE != plan ]] || return 0
    tx_preflight
    LOGIN='' PASS=''
    if (( ! AUTO )); then
        read -rp '面板账号（回车随机生成）：' LOGIN
        read -rsp '面板密码（回车随机生成）：' PASS
        printf '\n'
        if [[ -n $PASS ]]; then
            read -rsp '确认面板密码：' confirm
            printf '\n'
            [[ $confirm == "$PASS" ]] || tx_die '两次密码不同。'
        fi
    fi
    if [[ -z $LOGIN ]]; then LOGIN=admin_$(tx_random 5); fi
    if [[ -z $PASS ]]; then PASS=$(tx_random 18); fi
    [[ $LOGIN =~ ^[A-Za-z0-9_-]{3,32}$ ]] || tx_die '账号限 3–32 位字母、数字、下划线或短横线。'
    [[ ${#PASS} -ge 12 && ${#PASS} -le 72 && $PASS != ' '* && $PASS != *' ' && ! $PASS =~ [[:cntrl:]] ]] ||
        tx_die '密码需 12–72 字节，不能含控制字符或首尾空格。'
}

tx_deps() {
    local pkg status
    local -a missing=()
    for pkg in ca-certificates curl jq openssl sqlite3 apache2-utils iproute2 util-linux \
               coreutils tar gzip passwd libc-bin gawk diffutils; do
        status=$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null || :)
        [[ $status == 'install ok installed' ]] || missing+=("$pkg")
    done
    if ((${#missing[@]})); then
        printf '自动安装依赖：%s\n' "${missing[*]}"
        (umask 022; export DEBIAN_FRONTEND=noninteractive
         apt-get update </dev/null
         apt-get install -y --no-install-recommends "${missing[@]}" </dev/null)
    fi
}

tx_check_clean() {
    local p name state
    for p in "$BASE" "$STATE" /etc/x-ui /usr/local/x-ui; do
        [[ ! -e $p && ! -L $p ]] || tx_die "已存在 $p，不会覆盖已有安装。"
    done
    for name in "$PANEL" "$EDGE"; do
        if getent passwd "$name" >/dev/null || getent group "$name" >/dev/null; then
            tx_die "已有同名账号或组 $name"
        fi
    done
    for name in tx-cert.timer tx-cert.service tx-panel.service tx-caddy.service x-ui.service caddy.service; do
        state=$(systemctl show --property=LoadState --value "$name" || :)
        [[ $state == not-found && ! -L $UNITS/$name ]] || tx_die "已存在服务或无法检查 $name"
    done
}

tx_preflight() {
    local a b p
    a=$(getent ahosts "$PANEL_HOST" | awk '{print $1}' | sort -u) || tx_die '面板域名解析失败。'
    b=$(getent ahosts "$NODE" | awk '{print $1}' | sort -u) || tx_die '节点域名解析失败。'
    printf '面板解析 %s\n节点解析 %s\n' "$a" "$b"
    [[ -n $(comm -12 <(printf '%s\n' "$a") <(printf '%s\n' "$b")) ]] ||
        tx_die '两个域名没有共同 IP，请检查 DNS 并关闭 CDN 代理。'
    if grep -Eiq '^(0\.|127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[01])\.|::1$|fe80:|f[cd][a-f0-9]{2}:)' <<< "$a"$'\n'"$b"; then
        tx_die '发现内网或本机解析，请检查 DNS。'
    fi
    for p in "${TCP[@]}" "${LOCAL_PORTS[@]}" 11111; do
        [[ -z $(ss -H -lnt "sport = :$p") ]] || tx_die "TCP $p 已被占用。"
    done
    for p in "${UDP[@]}"; do
        [[ -z $(ss -H -lnu "sport = :$p") ]] || tx_die "UDP $p 已被占用。"
    done
}

tx_download() {
    local url=$1 output=$2 sha=$3
    printf '下载并校验 %s\n' "${url##*/}"
    curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 \
        --max-time 480 -o "$output" "$url"
    printf '%s  %s\n' "$sha" "$output" | sha256sum -c - || tx_die '发布包摘要不匹配。'
}

tx_packages() {
    local arch xhash chash p
    case $(uname -m) in
        x86_64)
            arch=amd64
            xhash=1ec662ba9339c97e827e8f6ddf6f3487421203dc95151bb587f68399416bafd2
            chash=5b8cb7faf8726a2028ad96a66e54e6e81e8f361bc6175e5d22bbd997cc5177fb ;;
        aarch64)
            arch=arm64
            xhash=0c86dbb958849a92f0c80203267b74055cb1783066fba5570784ab30b82d10c3
            chash=5e377cff994fc9362a6fcf695c53f226cfca3a3ef85bd3a3687cf252d6310165 ;;
        *) tx_die '仅支持 amd64 / arm64。' ;;
    esac
    tx_download "https://github.com/MHSanaei/3x-ui/releases/download/v$XUI/x-ui-linux-$arch.tar.gz" "$TMP/ui.tgz" "$xhash"
    tx_download "https://github.com/caddyserver/caddy/releases/download/v$CADDY/caddy_${CADDY}_linux_${arch}.tar.gz" "$TMP/caddy.tgz" "$chash"
    mkdir "$TMP/release"
    tar -xzf "$TMP/ui.tgz" -C "$TMP" --no-same-owner x-ui/x-ui "x-ui/bin/xray-linux-$arch" \
        x-ui/bin/{geoip,geosite}{,_IR,_RU}.dat
    tar -xzf "$TMP/caddy.tgz" -C "$TMP" --no-same-owner caddy
    install -m755 "$TMP/caddy" "$TMP/x-ui/x-ui" "$TMP/x-ui/bin/xray-linux-$arch" "$TMP/release/"
    for p in "$TMP"/x-ui/bin/*.dat; do install -m644 "$p" "$TMP/release/"; done
}

tx_caddyfile() {
    local k path upstream
    cat <<'GLOBAL'
{
    admin off
    servers {
        protocols h1 h2
    }
}
GLOBAL
    if [[ ${1:-} == bootstrap ]]; then
        printf '%s {\n    respond 404\n}\n' "$PANEL_HOST" "$NODE"
        return
    fi
    cat <<SITES
$PANEL_HOST {
    handle /$ADMIN_PATH/* {
        reverse_proxy $LOOP:$WEB
    }
    handle {
        respond 404
    }
}
$NODE {
    handle /$SUB_PATH/* {
        reverse_proxy $LOOP:$SUB
    }
SITES
    for k in "${KEYS[@]}"; do
        path=/${ROUTE[k]}
        upstream=$LOOP:${PORT[k]}
        case ${NET[k]} in
            xhttp|grpc) printf '    handle %s/* {\n        reverse_proxy h2c://%s {\n            flush_interval -1\n        }\n    }\n' "$path" "$upstream" ;;
            ws) printf '    handle %s {\n        reverse_proxy %s\n    }\n' "$path" "$upstream" ;;
        esac
    done
    printf '    handle {\n        respond 404\n    }\n}\n'
}


tx_inbound() {
    local k=$1 bind=${2:-} pass=''
    if [[ $k == 8 ]]; then pass=$(tx_random 16); fi
    printf '%s\n' "$pass" | jq -Rcn --arg k "$k" --arg label "${LABEL[k]}" \
        --arg proto "${PROTO[k]}" --arg net "${NET[k]}" --argjson port "${PORT[k]}" \
        --arg bind "$bind" --arg node "$NODE" --arg path "${ROUTE[k]}" --arg tls "$TLS" '
      input as $pass |
      {enable:true,expiryTime:0,total:0,remark:$label,protocol:$proto,port:$port,
       tag:("in-"+$k),sniffing:{enabled:false},listen:$bind,
       settings:{clients:[]},streamSettings:{network:$net,security:"none"}}
      | if $proto=="vless" then .settings.decryption="none" else . end
      | if $net=="xhttp" then .listen="127.0.0.1" |
          .streamSettings.xhttpSettings={path:("/"+$path+"/"),mode:"auto"}
        elif $net=="grpc" then .listen="127.0.0.1" | .streamSettings.grpcSettings={serviceName:$path}
        elif $net=="ws" then .listen="127.0.0.1" | .streamSettings.wsSettings={path:("/"+$path)}
        elif $net=="hysteria" then .settings.version=2 |
          .streamSettings += {security:"tls",hysteriaSettings:{version:2},
            tlsSettings:{serverName:$node,alpn:["h3"],certificates:[
              {certificateFile:($tls+"/node.crt"),keyFile:($tls+"/node.key")}]}}
        elif $net=="tuic" then .streamSettings={} |
          .settings.server={certificate:($tls+"/node.crt"),private_key:($tls+"/node.key"),
            sni:$node,congestion_control:"bbr",alpn:["h3"],udp_relay_mode:"native",zero_rtt_handshake:false}
        else .settings += {method:"chacha20-ietf-poly1305",network:"tcp,udp",password:$pass} end'
}

tx_host() {
    local k=$1 id=$2
    jq -cn --arg label "${LABEL[k]}" --arg name "$NODE" --argjson id "$id" \
        --argjson port "${PORT[k]}" --arg net "${NET[k]}" '
        {inboundIds:[$id],hosts:[$name],remark:$label,port:$port,security:"same"}
        | if ($net=="ws" or $net=="xhttp" or $net=="grpc") then
            . + {security:"tls",sni:$name,hostHeader:$name,port:443,
                 alpn:[(if $net=="ws" then "http/1.1" else "h2" end)]}
          else . end'
}

tx_client() {
    local uuid auth password email
    uuid=$(cat /proc/sys/kernel/random/uuid)
    auth=$(tx_random 18)
    password=$(tx_random 18)
    email=user-$(tx_random 5)
    printf '%s\n' "$uuid" "$auth" "$password" "$email" "$SUB_ID" |
        jq -Rcn --argjson ids "$1" '
        [inputs] as $v | {inboundIds:$ids,client:{id:$v[0],auth:$v[1],password:$v[2],
        email:$v[3],subId:$v[4],enable:true,security:"auto",method:"chacha20-ietf-poly1305",flow:""}}'
}

tx_api() {
    local route=$1
    local -a args=()
    if [[ $route != csrf-token ]]; then args+=(--data-binary @-); fi
    curl -q -fsS --noproxy '*' -m 35 -b "$TMP/cookies" -c "$TMP/cookies" \
        -H 'Accept: application/json' -H 'Content-Type: application/json' \
        -H 'X-Requested-With: XMLHttpRequest' -H "@$TMP/csrf" "${args[@]}" \
        "http://$LOOP:$WEB/$ADMIN_PATH/$route" -o "$TMP/response" || return 1
    jq -e '.success==true' "$TMP/response" >/dev/null || tx_die "面板 API $route 失败，请检查 tx-panel 日志。"
}

tx_login() {
    local ready=0
    : > "$TMP/csrf"
    : > "$TMP/cookies"
    for _ in {1..30}; do
        if tx_api csrf-token 2>/dev/null; then ready=1; break; fi
        sleep 1
    done
    ((ready)) || tx_die '等待面板 API 超时。'
    jq -er '"X-CSRF-Token: "+.obj' "$TMP/response" > "$TMP/csrf"
    printf '%s\n' "$LOGIN" "$PASS" | jq -Rcn '[inputs] | {username:.[0],password:.[1]}' | tx_api login
    tx_api csrf-token
    jq -er '"X-CSRF-Token: "+.obj' "$TMP/response" > "$TMP/csrf"
}

tx_configure() {
    local bind=$1 k id ids=''
    tx_login
    for k in "${KEYS[@]}"; do
        printf '创建 %s\n' "${LABEL[k]}"
        tx_inbound "$k" "$bind" | tx_api panel/api/inbounds/add
        id=$(jq -er '.obj.id | select(type=="number" and .>0)' "$TMP/response")
        ids+="${ids:+,}$id"
        tx_host "$k" "$id" | tx_api panel/api/hosts/add
    done
    tx_client "[$ids]" | tx_api panel/api/clients/add
}

tx_seed() {
    local dir=$1 hash
    (
        cd "$dir" || exit 1
        XUI_DB_FOLDER="$dir" XUI_BIN_FOLDER="$dir/bin" XUI_LOG_FOLDER="$dir" \
            "$BASE/x-ui" setting -port "$WEB" -webBasePath "/$ADMIN_PATH/" -listenIP "$LOOP" >/dev/null
    )
    local db=$dir/x-ui.db
    [[ -f $db && $(sqlite3 "$db" 'SELECT count(*) FROM users;') == 0 ]] || tx_die '面板数据库不是新库。'
    [[ $(sqlite3 "$db" "SELECT count(*) FROM settings WHERE (key='webListen' AND value='$LOOP')
        OR (key='webPort' AND value='$WEB') OR (key='webBasePath' AND value='/$ADMIN_PATH/');") == 3 ]] ||
        tx_die '面板初始设置检查失败。'
    hash=$(printf '%s\n' "$PASS" | htpasswd -niBC 12 "$LOGIN")
    hash=${hash#*:}
    [[ $hash =~ ^\$2[aby]\$12\$[./A-Za-z0-9]{53}$ ]] || tx_die 'bcrypt 生成失败。'
    # All interpolated values have restricted alphabets; no plaintext password reaches SQLite.
    sqlite3 -bail "$db" <<SQL
BEGIN IMMEDIATE;
INSERT INTO users(username,password) VALUES('$LOGIN','$hash');
DELETE FROM settings WHERE key IN ('subListen','subPort','subPath','subEnable','subURI','subEncrypt');
INSERT INTO settings(key,value) VALUES
 ('subListen','$LOOP'),('subPort','$SUB'),('subPath','/$SUB_PATH/'),('subEnable','true'),
 ('subURI','https://$NODE/$SUB_PATH/'),('subEncrypt','true');
COMMIT;
SQL
}

tx_unit() {
    local user=$1 dir=${2:-}
    cat <<UNIT
[Unit]
Description=$user for 3x-caddy
After=network-online.target
Wants=network-online.target

[Service]
User=$user
Group=$user
WorkingDirectory=$STATE/$user
UMask=0077
Restart=on-failure
RestartSec=4
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
NoNewPrivileges=yes
ReadWritePaths=$STATE/$user
UNIT
    if [[ $user == "$EDGE" ]]; then
        cat <<EDGEUNIT
ExecStart=$BASE/caddy run --config $BASE/Caddyfile --adapter caddyfile
Environment=XDG_DATA_HOME=$STATE/$EDGE
Environment=XDG_CONFIG_HOME=$STATE/$EDGE
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
EDGEUNIT
    else
        cat <<PANELUNIT
ExecStart=$BASE/x-ui
Environment=XUI_DB_FOLDER=$dir
Environment=XUI_LOG_FOLDER=$dir
Environment=XUI_BIN_FOLDER=$dir/bin
Environment=XRAY_VMESS_AEAD_FORCED=false
PANELUNIT
    fi
    printf '\n[Install]\nWantedBy=multi-user.target\n'
}

tx_services() {
    local user home
    install -d -m755 "$STATE" "$TLS"
    for user in "$EDGE" "$PANEL"; do
        home=$STATE/$user
        if ! getent passwd "$user" >/dev/null; then
            useradd --system --user-group --no-create-home --home-dir "$home" --shell /usr/sbin/nologin "$user"
        fi
        [[ $(id -u "$user") != 0 && $(getent passwd "$user" | cut -d: -f6-7) == "$home:/usr/sbin/nologin" ]] ||
            tx_die "服务账号 $user 异常。"
        install -d -m700 -o "$user" -g "$user" "$home"
    done
    tx_unit "$EDGE" > "$TMP/unit"
    install -m644 "$TMP/unit" "$UNITS/$EDGE.service"
    systemctl daemon-reload
}

tx_timer() {
    cat > "$TMP/sync.service" <<UNIT
[Unit]
Description=Sync renewed node certificate
After=tx-caddy.service

[Service]
Type=oneshot
ExecStart=/bin/bash $BASE/install.sh --sync-cert
TimeoutStartSec=120
UNIT
    cat > "$TMP/sync.timer" <<'TIMER'
[Unit]
Description=Check Caddy node certificate every hour

[Timer]
OnBootSec=3min
OnUnitActiveSec=1h
RandomizedDelaySec=2min

[Install]
WantedBy=timers.target
TIMER
    install -m644 "$TMP/sync.service" "$UNITS/tx-cert.service"
    install -m644 "$TMP/sync.timer" "$UNITS/tx-cert.timer"
    systemctl daemon-reload
    systemctl enable --now tx-cert.timer
}

tx_https() {
    local name=$1 route=$2
    # The subscription path stays off the process command line.
    printf 'url = "https://%s/%s"\n' "$name" "$route" |
        curl -q -sS --noproxy '*' -m 8 --resolve "$name:443:$LOOP" -A v2rayN/7.0 \
            --config - -o "$TMP/body" -w '%{http_code}'
}

tx_sync() {
    local mode=$1 fingerprint public private
    tx_domain "$NODE" || tx_die '节点域名无效。'
    timeout 15 openssl s_client -connect "$LOOP:443" -servername "$NODE" -verify_hostname "$NODE" \
        -verify_return_error -showcerts </dev/null > "$TMP/peer" 2>/dev/null
    fingerprint=$(openssl x509 -in "$TMP/peer" -noout -fingerprint -sha256)
    if [[ -s $TLS/applied && -s $TLS/node.key && -s $TLS/node.crt && $(<"$TLS/applied") == "$fingerprint" ]]; then
        return 0
    fi
    # Never read a Caddy-controlled symlink as root. The helper runs as tx-caddy.
    runuser -u "$EDGE" -- /bin/bash -c '
        set -eu
        for file in "$1"/*/"$2/$2.crt"; do
            [[ -f $file ]] || continue
            [[ $(openssl x509 -in "$file" -noout -fingerprint -sha256) == "$3" ]] || continue
            cat "$file" "${file%.crt}.key"
            exit 0
        done
        exit 1
    ' bash "$STATE/$EDGE/caddy/certificates" "$NODE" "$fingerprint" > "$TMP/pair"
    awk '/BEGIN CERTIFICATE/{p=1} p; /END CERTIFICATE/{p=0}' "$TMP/pair" > "$TMP/node.crt"
    awk '/BEGIN .*PRIVATE KEY/{p=1} p; /END .*PRIVATE KEY/{p=0}' "$TMP/pair" > "$TMP/node.key"
    [[ $(openssl x509 -in "$TMP/node.crt" -noout -fingerprint -sha256) == "$fingerprint" ]] ||
        tx_die '在线证书与存储不匹配。'
    public=$(openssl x509 -in "$TMP/node.crt" -noout -pubkey)
    private=$(openssl pkey -in "$TMP/node.key" -passin pass: -pubout)
    [[ -n $public && $public == "$private" ]] || tx_die '证书和私钥不匹配。'
    install -m640 -g "$PANEL" "$TMP/node.crt" "$TLS/node.crt.new"
    install -m640 -g "$PANEL" "$TMP/node.key" "$TLS/node.key.new"
    mv -f "$TLS/node.crt.new" "$TLS/node.crt"
    mv -f "$TLS/node.key.new" "$TLS/node.key"
    if [[ $mode == renew ]]; then systemctl try-restart "$PANEL"; fi
    printf '%s\n' "$fingerprint" > "$TLS/applied"
}


tx_save() {
    local k
    ADMIN_PATH=$(tx_random 12)
    SUB_PATH=$(tx_random 12)
    SUB_ID=$(tx_random 16)
    {
        printf '%s\n' "$PANEL_HOST" "$NODE" "${KEYS[*]}" "$LOGIN" "$PASS" "$ADMIN_PATH" "$SUB_PATH" "$SUB_ID"
        for k in {1..8}; do printf 'p%s\n' "$(tx_random 10)"; done
    } > "$TMP/release/pending"
    printf '%s\n' "$NODE" > "$TMP/release/node"
    # A piped installation has no source file. Save functions only, never the shell environment.
    {
        printf '%s\n' '#!/usr/bin/env bash'
        declare -f tx_init tx_die tx_cleanup tx_domain tx_select tx_ports tx_random tx_questions \
            tx_deps tx_check_clean tx_preflight tx_download tx_packages tx_caddyfile tx_inbound \
            tx_host tx_client tx_api tx_login tx_configure tx_seed tx_unit tx_services tx_timer \
            tx_https tx_sync tx_save tx_load tx_activate tx_start_panel tx_listening tx_validate \
            tx_deploy tx_main
        printf '%s\n' 'tx_main "$@"'
    } > "$TMP/release/install.sh"
    bash -n "$TMP/release/install.sh"
    chmod 700 "$TMP/release/install.sh"
    chmod 755 "$TMP/release"
    mv -T "$TMP/release" "$BASE"
}

tx_load() {
    local -a values
    local k
    mapfile -t values < "$BASE/pending"
    [[ ${#values[@]} == 16 ]] || tx_die '未完成安装的状态文件已损坏。'
    PANEL_HOST=${values[0]} NODE=${values[1]} LOGIN=${values[3]} PASS=${values[4]}
    ADMIN_PATH=${values[5]} SUB_PATH=${values[6]} SUB_ID=${values[7]}
    if ! tx_domain "$PANEL_HOST" || ! tx_domain "$NODE"; then tx_die '记录的域名无效。'; fi
    [[ $LOGIN =~ ^[a-zA-Z0-9_-]{3,32}$ && $ADMIN_PATH =~ ^[a-f0-9]{24}$ &&
       $SUB_PATH =~ ^[a-f0-9]{24}$ && $SUB_ID =~ ^[a-f0-9]{32}$ ]] || tx_die '记录的安装参数无效。'
    for k in {1..8}; do
        ROUTE[k]=${values[k+7]}
        [[ ${ROUTE[k]} =~ ^p[a-f0-9]{20}$ ]] || tx_die '路径记录无效。'
    done
    tx_select "${values[2]}"
    tx_ports
}

tx_activate() {
    tx_caddyfile "$1" > "$TMP/Caddyfile"
    install -g "$EDGE" -m640 "$TMP/Caddyfile" "$BASE/Caddyfile.new"
    mv -f "$BASE/Caddyfile.new" "$BASE/Caddyfile"
    systemctl restart "$EDGE"
}

tx_start_panel() {
    local job dir tmpdb
    job=setup-$(tx_random 6)
    dir=$STATE/$PANEL/$job
    tmpdb=$TMP/db
    mkdir -p "$tmpdb/bin"
    ln -s "$BASE"/xray-linux-* "$BASE"/*.dat "$tmpdb/bin/"
    tx_seed "$tmpdb"
    chown -hR "$PANEL:$PANEL" "$tmpdb"
    mv -T "$tmpdb" "$dir"
    tx_unit "$PANEL" "$dir" > "$TMP/unit"
    install -m644 "$TMP/unit" "$UNITS/$PANEL.service"
    systemctl daemon-reload
    PREPARING=1
    systemctl start "$PANEL"
    # Direct listeners use the system wildcard. HTTP transports stay on loopback.
    tx_configure ''
    systemctl restart "$PANEL"
    touch "$BASE/configured"
    PREPARING=0
}

tx_listening() {
    local p
    for p in "${LOCAL_PORTS[@]}" "${TCP[@]}"; do
        [[ -n $(ss -H -lnt "sport = :$p") ]] || return 1
    done
    for p in "${UDP[@]}"; do
        [[ -n $(ss -H -lnu "sport = :$p") ]] || return 1
    done
    return 0
}

tx_validate() {
    local k scheme line json net address match
    local -a links
    base64 -d < "$TMP/body" > "$TMP/links"
    mapfile -t links < "$TMP/links"
    ((${#links[@]} == ${#KEYS[@]})) || tx_die '订阅数量与选择不符。'
    for k in "${KEYS[@]}"; do
        net=${NET[k]}
        scheme=${PROTO[k]}
        match=0
        for line in "${links[@]}"; do
            [[ $line != *[[:cntrl:]]* ]] || tx_die '订阅内容包含控制字符。'
            case $k in
                2) [[ $line == hysteria2://*@"$NODE:8443?"* ]] || continue ;;
                3) [[ $line == tuic://*@"$NODE:9443?"* ]] || continue ;;
                8) [[ $line == ss://*@"$NODE:10443"* ]] || continue ;;
                7)
                    [[ $line == vmess://* ]] || continue
                    address=${line#vmess://}
                    while (( ${#address} % 4 )); do address+='='; done
                    json=$(printf '%s' "$address" | base64 -d)
                    jq -e --arg name "$NODE" --arg path "/${ROUTE[k]}" \
                       '.add==$name and (.port|tonumber)==443 and .tls=="tls" and .net=="ws" and .path==$path' \
                       <<< "$json" >/dev/null || continue ;;
                *)
                    [[ $line == "$scheme://"*@"$NODE:443?"* && $line == *"type=$net"* &&
                       $line == *'security=tls'* && $line == *"sni=$NODE"* &&
                       $line == *"${ROUTE[k]}"* ]] || continue ;;
            esac
            match=1
            break
        done
        ((match)) || tx_die "订阅中缺少有效的 ${LABEL[k]} 链接。"
    done
}

tx_deploy() {
    local deadline
    tx_load
    tx_services
    if [[ ! -f $BASE/configured ]]; then
        if [[ -f $UNITS/$PANEL.service ]]; then systemctl stop "$PANEL"; fi
        tx_activate bootstrap
        printf '等待 Caddy 为两个域名签发证书，最长约 5 分钟…\n'
        deadline=$((SECONDS+300))
        until [[ $(tx_https "$PANEL_HOST" '' 2>/dev/null || :) == 404 &&
                 $(tx_https "$NODE" '' 2>/dev/null || :) == 404 ]]; do
            ((SECONDS < deadline)) || tx_die '证书未就绪，检查 DNS、80/443 和 tx-caddy 日志。'
            sleep 3
        done
        if ((CERT)); then tx_sync initial; fi
        tx_start_panel
    fi
    systemctl enable --now "$PANEL" "$EDGE"
    tx_activate live
    deadline=$((SECONDS+60))
    until tx_listening && [[ $(tx_https "$PANEL_HOST" "$ADMIN_PATH/" 2>/dev/null || :) == 200 &&
                            $(tx_https "$NODE" "$SUB_PATH/$SUB_ID" 2>/dev/null || :) == 200 ]]; do
        ((SECONDS < deadline)) || tx_die '端口、面板或订阅未就绪，请检查服务日志。'
        sleep 2
    done
    tx_validate
    if ((CERT)); then tx_timer; fi
    {
        printf '面板 https://%s/%s/\n账号 %s\n密码 %s\n' "$PANEL_HOST" "$ADMIN_PATH" "$LOGIN" "$PASS"
        printf '订阅 https://%s/%s/%s\n\n' "$NODE" "$SUB_PATH" "$SUB_ID"
        cat "$TMP/links"
        printf '\n'
    } > "$TMP/report"
    install -m600 "$TMP/report" "$BASE/access.txt"
    rm -f -- "$BASE/pending"
    printf '\n本机 HTTPS、订阅及端口检查通过。请用外部客户端验证公网连接。\n仅 root 可读的安装记录：%s/access.txt\n\n' "$BASE"
    cat "$BASE/access.txt"
}

tx_main() {
    set +x
    set -Eeuo pipefail
    umask 077
    export LC_ALL=C
    tx_init
    MODE=install AUTO=0 SELECTION='' PANEL_HOST='' NODE=''
    while (($#)); do
        case $1 in
            --auto) AUTO=1 ;;
            --plan) MODE=plan ;;
            --domains) (($# >= 3)) || tx_die '缺少域名。'; PANEL_HOST=$2; NODE=$3; shift 2 ;;
            --protocols) (($# >= 2)) || tx_die '缺少协议编号。'; SELECTION=$2; shift ;;
            --resume) MODE=resume ;;
            --sync-cert) MODE=sync ;;
            --help|-h)
                printf '%s\n' 'bash install.sh [--auto] [--domains PANEL NODE] [--protocols 1,2,3|all] [--plan]' \
                    'bash /opt/3x-caddy/install.sh --resume'
                return 0 ;;
            *) tx_die "不支持的参数 $1" ;;
        esac
        shift
    done
    if [[ $MODE == plan ]]; then tx_questions; return 0; fi
    ((BASH_VERSINFO[0] >= 5)) || tx_die '需要 Bash 5 或更高版本。'
    ((EUID == 0)) || tx_die '请通过 root 或 sudo 运行。'
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin
    [[ -d /run/systemd/system && -f /etc/os-release ]] || tx_die '需要运行 systemd 的 Linux。'
    grep -Eq '^ID="?(ubuntu|debian)"?$' /etc/os-release || tx_die '仅支持 Debian 或 Ubuntu。'
    TLS=$BASE/tls
    cd / || exit 1
    trap tx_cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    if [[ $MODE == install ]]; then tx_check_clean; fi
    if [[ $MODE != sync ]]; then tx_deps; fi
    exec 9>/run/3x-caddy.lock
    flock -n 9 || tx_die '另一个安装或证书同步任务正在运行。'
    if [[ $MODE == sync ]]; then
        TMP=$(mktemp -d /run/tx-setup.XXXXXXXXXX)
        read -r NODE < "$BASE/node"
        tx_sync renew
        return 0
    fi
    [[ -d /opt ]] || install -d -m755 /opt
    TMP=$(mktemp -d /opt/.tx-setup.XXXXXXXXXX)
    if [[ $MODE == install ]]; then
        tx_check_clean
        tx_questions
        tx_packages
        tx_save
    else
        [[ -f $BASE/pending && ! -e $BASE/access.txt ]] || tx_die '没有需要恢复的安装。'
    fi
    INSTALLING=1
    tx_deploy
}

if [[ -z ${BASH_SOURCE[0]-} || ${BASH_SOURCE[0]-} == "$0" ]]; then tx_main "$@"; exit 0; fi
