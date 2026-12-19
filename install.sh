#!/usr/bin/env bash
# 3X-UI + Caddy, Linux with systemd, Bash 5+. Keep the entry point at EOF for piped use.

tx_init() {
    VERSION=2.3.0
    MIGRATING=0
    MOVE_FROM='' MOVE_SSH_PORT='' MOVE_FILE=''
    ENTRY=/usr/local/bin/3x
    REUSE=0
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
    DEFAULT_PROTOCOLS=1,2,9
    REALITY_TARGET=$LOOP:443
    LABEL=('' VLESS-XHTTP-TLS Hysteria2 TUIC-v5 VLESS-WS-TLS VLESS-gRPC-TLS Trojan-WS-TLS VMess-WS-TLS Shadowsocks VLESS-REALITY-Vision)
    PROTO=('' vless hysteria tuic vless vless trojan vmess shadowsocks vless)
    NET=('' xhttp hysteria tuic ws grpc ws ws tcp tcp)
    PORT=(0 32111 8443 9443 32114 32115 32116 32117 10443 11443)
    KEYS=()
    TMP=''
    INSTALLING=0
    PREPARING=0
    BACKUPS=/var/backups/3x-caddy
    STOPPING=0
    PLAN=0
    ECH=0
    ECH_SET=0
    ECH_LIST=''
    ECH_IDS=''
    SITE=blog
    SITE_SET=0
    SITE_DIR=''
    DNS_MAX=6
    DNS_DELAY=10
}

# Management commands share the installer lock and the existing subscription.
tx_link() {
    if [[ -L $ENTRY && $(readlink "$ENTRY") == "$BASE/install.sh" ]]; then
        if [[ $1 == remove ]]; then rm -- "$ENTRY"; fi
    elif [[ -e $ENTRY || -L $ENTRY ]]; then
        printf '%s 已被占用，保留原文件。请运行 sudo bash %s/install.sh menu\n' "$ENTRY" "$BASE" >&2
    elif [[ $1 == add ]]; then
        mkdir -p /usr/local/bin
        ln -s "$BASE/install.sh" "$ENTRY"
    fi
}

tx_context() {
    tx_inventory
    KEYS=("${OLD_KEYS[@]}")
    SITE=$CURRENT_SITE ECH=$CURRENT_ECH
    tx_ports >/dev/null
}

tx_fetch_links() {
    local n
    for n in {1..15}; do
        if [[ $(tx_https "$NODE" "$SUB_PATH/$SUB_ID" 2>/dev/null || :) == 200 ]]; then
            tx_validate
            return 0
        fi
        sleep 1
    done
    tx_die '订阅暂不可用，请检查面板和 Caddy。'
}

tx_report() {
    {
        head -n 4 "$BASE/access.txt"
        if [[ $SITE != none ]]; then printf '\n网站 https://%s/  (%s)\n' "$NODE" "$SITE"; fi
        printf '\n'
        cat "$TMP/links"
        printf '\n'
    } > "$TMP/report"
    install -m600 "$TMP/report" "$BASE/access.txt.new"
    mv -fT "$BASE/access.txt.new" "$BASE/access.txt"
}

tx_refresh_links() {
    MODE=update
    tx_context
    if ((ECH)); then tx_ech_read "$STATE/$EDGE/caddy/ech/configs"; fi
    tx_fetch_links
    tx_report
}

tx_status() {
    local unit state name k
    tx_platform /etc
    printf '\n3X-UI + Caddy v%s  ·  %s  ·  %s\n' "$VERSION" "$PLATFORM" "$(uname -m)"
    printf '组件目标版本   3X-UI %s   Caddy %s\n' "$XUI" "$CADDY"
    for unit in "$PANEL" "$EDGE" tx-cert.timer; do
        state=$(systemctl is-active "$unit" 2>/dev/null || :)
        printf '  %-16s %s\n' "$unit" "$state"
    done
    name=none
    if [[ -s $BASE/site ]]; then read -r name < "$BASE/site"; fi
    printf '网站 %s    ECH %s\n' "$name" "$(if [[ -s $BASE/ech-state ]]; then echo 开启; else echo 关闭; fi)"
    (
        tx_context
        for k in "${KEYS[@]}"; do printf '  %s\n' "${LABEL[k]}"; done
        tx_db "SELECT printf('入站累计上传 %.2f GiB    下载 %.2f GiB',sum(up)/1073741824.0,sum(down)/1073741824.0) FROM inbounds;"
    )
    awk '/^MemTotal:/ {m=$2} /^MemAvailable:/ {printf "内存已用 %.0f / %.0f MiB\n",(m-$2)/1024,m/1024}' /proc/meminfo
    df -h --output=target,avail,pcent "$BASE" "$STATE" | awk '!seen[$0]++'
}

tx_result() {
    if [[ $1 == ok ]]; then printf '[通过] %s\n' "$2"
    else printf '[异常] %s\n' "$2"; failures=$((failures+1)); fi
}

tx_health() {
    local failures=0 unit host status=404 stored addr code
    MODE=update PLAN=1
    tx_context
    printf '本机检查（公网 TCP、UDP 和客户端握手需从外部验证）\n'
    for unit in "$PANEL" "$EDGE"; do
        if systemctl is-active --quiet "$unit"; then tx_result ok "$unit"; else tx_result fail "$unit"; fi
    done
    if ((CERT || ECH)); then
        if systemctl is-active --quiet tx-cert.timer && ! systemctl is-failed --quiet tx-cert.service; then
            tx_result ok '证书与 ECH 同步定时器'
        else tx_result fail '请检查 tx-cert.timer 和 tx-cert.service'; fi
    fi
    if [[ $(tx_db 'PRAGMA quick_check;') == ok ]]; then tx_result ok 'SQLite 数据库'; else tx_result fail 'SQLite 数据库'; fi
    if tx_listening; then tx_result ok 'TCP / UDP 监听'; else tx_result fail '存在未监听的端口'; fi
    for host in "$PANEL_HOST" "$NODE"; do
        addr=$(tx_resolve "$host" || :)
        if [[ -n $addr ]]; then tx_result ok "DNS 可解析 $host"; else tx_result fail "DNS $host"; fi
        if timeout 10 openssl s_client -connect "$LOOP:443" -servername "$host" -verify_hostname "$host" \
             -verify_return_error </dev/null > "$TMP/cert" 2>/dev/null &&
             openssl x509 -in "$TMP/cert" -checkend 0 -noout >/dev/null 2>&1; then
            tx_result ok "TLS $host $(openssl x509 -in "$TMP/cert" -enddate -noout)"
            if ! openssl x509 -in "$TMP/cert" -checkend 604800 -noout >/dev/null; then
                printf '[提示] %s 证书将在 7 天内到期，请核对 Caddy 续签日志。\n' "$host"
            fi
            if [[ $host == "$NODE" && $CERT == 1 ]]; then
                if [[ -s $TLS/node.crt && -s $TLS/node.key &&
                      $(openssl x509 -in "$TMP/cert" -fingerprint -sha256 -noout) == "$(openssl x509 -in "$TLS/node.crt" -fingerprint -sha256 -noout)" ]]; then
                    if openssl pkey -in "$TLS/node.key" -passin pass: -pubout > "$TMP/pub" 2>/dev/null &&
                        openssl x509 -in "$TLS/node.crt" -pubkey -noout | cmp -s - "$TMP/pub"; then
                        tx_result ok 'UDP 节点证书和密钥一致'
                    else tx_result fail 'UDP 密钥与证书不匹配，请核对备份及同步服务'; fi
                else tx_result fail 'UDP 节点证书不同步'; fi
            fi
        else tx_result fail "TLS $host 验证失败，请检查证书有效期、域名、信任链和 443 监听"; fi
    done
    if [[ $SITE != none ]]; then status=200; fi
    if [[ $(tx_https "$NODE" '' || :) == "$status" ]] && { [[ $SITE == none ]] || cmp -s "$TMP/body" "$BASE/www/index.html"; }; then
        tx_result ok "网站 $SITE · HTTP $status"
    else tx_result fail '网站内容或状态码异常'; fi
    if [[ $(tx_https "$PANEL_HOST" "$ADMIN_PATH/" || :) == 200 ]] && grep -qi '<html' "$TMP/body"; then
        tx_result ok '面板登录页'
    else tx_result fail '面板登录页'; fi
    if ((ECH)); then
        if ECH_LIST=$(tx_ech_read "$STATE/$EDGE/caddy/ech/configs"; printf '%s' "$ECH_LIST") &&
            read -r _ _ _ stored < "$BASE/ech-state" && [[ -n $ECH_LIST && $stored == "$ECH_LIST" ]]; then
            tx_result ok "ECH 配置一致，上次写入 $(stat -c %y "$BASE/ech-state")"
        else tx_result fail 'ECH 配置未同步，请执行 3x sync'; fi
    fi
    code=$(tx_https "$NODE" "$SUB_PATH/$SUB_ID" 2>/dev/null || :)
    if [[ $code != 200 ]]; then
        case $code in
            404|403|401) tx_result fail "订阅 HTTP $code，请核对订阅路径、客户状态和访问权限" ;;
            5??) tx_result fail "订阅 HTTP $code，请检查 $PANEL、反向代理与本机 $SUB 端口" ;;
            *) tx_result fail "订阅请求失败（${code:-无响应}），请检查本机 TLS 和 Caddy 路由" ;;
        esac
    elif (tx_validate); then
        tx_result ok "订阅覆盖 ${#KEYS[@]} 个受管入站"
        if ! diff -q <(grep -E '^(vless|hysteria2|tuic|ss|trojan|vmess)://' "$BASE/access.txt" | sort) \
              <(sort "$TMP/links") >/dev/null; then
            tx_result fail '本地链接与订阅不同，请执行 3x sync'
        fi
    else tx_result fail '订阅内容或 ECH 参数异常'; fi
    printf '本机检查完成，异常 %d 项。\n' "$failures"
    ((failures == 0))
}

tx_qr() {
    local index=${1:-0} line
    local -a links
    [[ $index =~ ^[0-9]{1,3}$ ]] || tx_die '请指定订阅编号 0 或链接序号。'
    index=$((10#$index))
    tx_refresh_links
    mapfile -t links < "$TMP/links"
    ((index <= ${#links[@]})) || tx_die '序号超出本次订阅范围。'
    if ((index)); then line=${links[index-1]}; else line="https://$NODE/$SUB_PATH/$SUB_ID"; fi
    if ! command -v qrencode >/dev/null; then
        tx_platform /etc
        tx_manager
        tx_install_deps qrencode >&2 || tx_die '请从系统可信仓库安装 qrencode。也可使用 3x links。'
    fi
    printf '%s' "$line" | qrencode -t UTF8 -m 2 -l M
}

tx_logs() {
    # Only disclose timestamps, units, priority and event categories by default.
    journalctl --no-pager -u "$PANEL" -u "$EDGE" -u tx-cert.service -n 60 -o json |
        jq -r '[((.__REALTIME_TIMESTAMP|tonumber)/1000000|floor|todate), (._SYSTEMD_UNIT//.UNIT//"-"),
          ("p"+(.PRIORITY//"?")), ((.MESSAGE|tostring|ascii_downcase) |
            if test("failed|error|fatal|panic") then "错误" elif test("timeout|timed out") then "超时"
            elif test("certificate|acme") then "证书" elif test("restart|start|listen") then "启动"
            elif test("stop|exit") then "停止" elif test("login|auth") then "认证" else "其他" end)] | @tsv'
}

tx_service() {
    case ${1:-status} in
        status) tx_status ;;
        restart|start)
            systemctl "$1" "$EDGE" "$PANEL"
            if [[ -e $BASE/uses-node-cert || -s $BASE/ech-state ]]; then systemctl start tx-cert.timer; fi ;;
        stop)
            tx_confirm STOP '将停止面板、网站和节点。'
            tx_stop_stack ;;
        *) tx_die '用法 3x service [status|start|stop|restart]' ;;
    esac
}

tx_confirm() {
    local answer
    printf '%s\n' "$2"
    printf '输入 %s 确认，其他输入取消：' "$1"
    read -r answer && [[ $answer == "$1" ]] || tx_die '已取消。'
}

tx_space() {
    local dir free needed sizes attempt
    if awk '$5 ~ /^\/(opt|var\/lib)\/3x-caddy(\/|$)/ {found=1} END{exit !found}' /proc/self/mountinfo; then
        tx_die '安装或状态目录下存在挂载点，不能安全地替换目录。'
    fi
    # The running panel atomically replaces temporary configuration files.
    # Never use a partial du result if one disappeared during traversal.
    for attempt in 1 2 3; do
        if sizes=$(du -sk "$BASE" "$STATE" "$@" 2>/dev/null); then break; fi
        ((attempt < 3)) || tx_die '无法完整统计安装目录大小，请检查文件权限、磁盘和面板运行状态。'
        sleep 1
    done
    needed=$(awk '{s+=$1} END{printf "%.0f",s+131072}' <<< "$sizes")
    for dir in "$BASE" "$STATE" "$BACKUPS"; do
        [[ -d $dir ]] || dir=/var
        free=$(df -Pk "$dir" | awk 'END {print $4}')
        [[ $free =~ ^[0-9]+$ ]] && ((free >= needed)) || tx_die "$dir 可用空间不足，需预留 $needed KiB。"
    done
}

tx_digest() (
    cd "$1"
    find app state units -type f -print0 | sort -z | xargs -0 -r sha256sum --
    find app state units -type l -printf '%p\t%l\0' | sort -z | sha256sum
    if [[ -f timer ]]; then echo timer; fi
)

tx_verify_backup() {
    local dir name=$1
    [[ $name =~ ^(manual|update)-[a-zA-Z0-9]{10}$ ]] || tx_die '备份名称无效。'
    dir=$BACKUPS/$name
    [[ ! -L $dir && -f $dir/ready && -s $dir/app/access.txt && -s $dir/units/$PANEL.service &&
       -s $dir/units/$EDGE.service && -d $dir/state/$PANEL && -s $dir/manifest ]] ||
        tx_die '未找到带完整性记录的 v2 备份。'
    tx_digest "$dir" > "$TMP/checksum"
    cmp -s "$TMP/checksum" "$dir/manifest" || tx_die '备份完整性校验失败，未执行恢复。'
    printf '备份 %s 校验通过。\n' "$name"
}

tx_backups() {
    local dir label
    for dir in "$BACKUPS"/{manual,update}-*; do
        [[ -d $dir && ! -L $dir && -f $dir/ready ]] || continue
        label='旧版（仅手动恢复）'
        if [[ -s $dir/manifest ]]; then label='可校验'; fi
        printf '%-20s %s  %s  %s\n' "${dir##*/}" "$(date -r "$dir/ready" '+%F %T')" "$(du -sh "$dir" | cut -f1)" "$label"
    done
}

tx_prune() {
    local name count=0
    while read -r name; do
        [[ $name =~ ^update-[a-zA-Z0-9]{10}$ && ! -L $BACKUPS/$name && -s $BACKUPS/$name/manifest &&
           -f $BACKUPS/$name/ready && ! -e $BACKUPS/$name/protected ]] || continue
        count=$((count+1))
        if ((count>3)); then
            printf '清理旧的自动备份 %s\n' "$name"
            rm -rf -- "${BACKUPS:?}/$name"
        fi
    done < <(find "$BACKUPS" -mindepth 1 -maxdepth 1 -type d -name 'update-*' -printf '%T@ %f\n' | sort -rn | cut -d' ' -f2)
}

tx_backup_manual() {
    local dir
    tx_context
    tx_snapshot manual
    touch "$SNAP/protected"
    tx_start_old
    STOPPING=0
    dir=$BACKUPS/manual-${SNAP##*-}
    mv -T -- "$SNAP" "$dir"
    printf '已创建手动备份 %s，自动清理会保留此目录。\n' "$dir"
}

tx_rollback() {
    local target=$BACKUPS/$1
    tx_verify_backup "$1"
    tx_context
    tx_space "$target"
    tx_confirm RESTORE '将恢复整个程序、网站、证书和数据库。恢复点之后的账号与流量变更仅保存在新备份中。'
    tx_snapshot
    tx_apply_snapshot "$target"
    tx_start_services "$target"
    tx_context
    if ((ECH)); then tx_ech_read "$STATE/$EDGE/caddy/ech/configs"; fi
    MODE=update
    tx_fetch_links
    local n
    for n in {1..15}; do if tx_listening; then break; fi; sleep 1; done
    tx_listening || tx_die '恢复后监听检查失败。'
    [[ $(tx_https "$PANEL_HOST" "$ADMIN_PATH/") == 200 ]] || tx_die '恢复后面板检查失败。'
    if grep -q '^tx_link ()' "$BASE/install.sh"; then tx_link add
    else tx_link remove; printf '已还原旧版安装器，需要再次升级才能使用 3x。\n'; fi
    rm -f "$BACKUPS/pending"
    STOPPING=0
    printf '已恢复 %s。恢复前的备份 %s\n' "$1" "$SNAP"
}

tx_uninstall() {
    local user file unit
    tx_context
    for user in "$PANEL" "$EDGE"; do
        [[ $(id -u "$user") != 0 && $(getent passwd "$user" | cut -d: -f6) == "$STATE/$user" &&
           $(getent passwd "$user" | cut -d: -f7) -ef $(command -v nologin) ]] || tx_die '服务账号异常。'
        grep -q "^User=$user$" "$UNITS/$user.service" && grep -q "^ExecStart=$BASE/" "$UNITS/$user.service" ||
            tx_die '服务不属于本安装。'
    done
    [[ ! -L $STATE && ! -L $BASE && -f $BASE/configured ]] || tx_die '目录异常。'
    (
        shopt -s dotglob nullglob
        for file in "$BASE"/*; do
            case ${file##*/} in
                Caddyfile|access.txt|caddy|configured|ech-state|geo*.dat|install.sh|node|site|tls|uses-node-cert|www|x-ui|xray-linux-*|components) ;;
                *) tx_die '安装目录存在额外文件，请先移出再卸载。' ;;
            esac
        done
        for file in "$STATE"/*; do
            [[ $file == "$STATE/$PANEL" || $file == "$STATE/$EDGE" ]] || tx_die '状态目录存在额外文件。'
        done
    )
    printf '将停用并删除 tx-panel、tx-caddy、tx-cert 及专用账号和 3x。\n将删除 %s 和 %s，保留 %s 下的完整备份。\n' "$BASE" "$STATE" "$BACKUPS"
    if [[ ${1:-} == --plan ]]; then return 0; fi
    tx_confirm UNINSTALL '包括当前数据库、证书、网站和链接。请先保存必要的信息。'
    tx_snapshot manual
    touch "$SNAP/protected"
    tx_verify_backup "${SNAP##*/}"
    mv -T "$SNAP" "$BACKUPS/manual-${SNAP##*-}"
    rm -f "$BACKUPS/pending"
    STOPPING=0
    systemctl disable "$PANEL" "$EDGE"
    if [[ -f $UNITS/tx-cert.timer ]]; then systemctl disable tx-cert.timer; fi
    for unit in "$PANEL.service" "$EDGE.service" tx-cert.service tx-cert.timer; do rm -f -- "$UNITS/$unit"; done
    systemctl daemon-reload
    tx_link remove
    for user in "$PANEL" "$EDGE"; do userdel "$user"; done
    rm -rf -- /opt/3x-caddy /var/lib/3x-caddy
    printf '已卸载，完整备份保留在 %s/manual-%s。\n' "$BACKUPS" "${SNAP##*-}"
}

tx_menu() {
    local choice arg
    while :; do
        bash "$BASE/install.sh" status || printf '状态读取失败，请检查服务或备份。\n'
        printf '%s\n' \
            '────────────────────────────────────────────' \
            ' 1  面板与订阅（含初始密码）   2  最新节点链接' \
            ' 3  订阅或节点二维码           4  协议、网站与 ECH' \
            ' 5  一键健康检查               6  同步证书与链接' \
            ' 7  预览更新                   8  保留配置升级' \
            ' 9  创建备份                  10  查看与校验备份' \
            '11  恢复指定备份              12  服务管理' \
            '13  日志摘要                  14  安全卸载' \
            '15  更换 VPS 的迁移指引       16  单独更换域名' \
            '17  导出加密迁移包            18  故障诊断' ' 0  退出'
        read -rp '请选择：' choice || return 0
        arg=''
        case $choice in
            0) return 0 ;;
            1) set -- info ;;
            2) set -- links ;;
            3) read -rp '输入 0 显示订阅，或输入节点序号：' arg; set -- qr "${arg:-0}" ;;
            4) set -- configure ;;
            5) set -- check ;;
            6) set -- sync ;;
            7) set -- preview ;;
            8) set -- update ;;
            9) read -rp '备份会短暂停服，继续？[y/N] ' arg; [[ ${arg,,} == y ]] || continue; set -- backup ;;
            10) bash "$BASE/install.sh" backups || continue
                read -rp '输入要校验的备份名称，回车返回：' arg; [[ -n $arg ]] || continue; set -- verify "$arg" ;;
            11) bash "$BASE/install.sh" backups || continue
                read -rp '输入要恢复的备份名称：' arg; [[ -n $arg ]] || continue; set -- restore "$arg" ;;
            12) read -rp '操作 start / stop / restart / status：' arg; set -- service "${arg:-status}" ;;
            13) set -- logs ;;
            14) set -- uninstall ;;
            15) set -- migrate ;;
            16) set -- domain ;;
            17) set -- export ;;
            18) set -- doctor ;;
            *) printf '请输入菜单中的编号。\n'; continue ;;
        esac
        bash "$BASE/install.sh" "$@" || printf '操作未完成。\n'
        [[ -f $BASE/install.sh ]] && grep -q '^tx_link ()' "$BASE/install.sh" || return 0
        read -rp '回车返回菜单…' arg || return 0
    done
}

tx_manage() {
    set +x
    set -Eeuo pipefail
    umask 077
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
    tx_init
    TLS=$BASE/tls MODE=manage AUTO=1
    local op=$1 arg=${2:-}
    case $op in
        version) printf '3x v%s · 3X-UI %s · Caddy %s\n' "$VERSION" "$XUI" "$CADDY"; return 0 ;;
        migrate) tx_move_help; return 0 ;;
        help) printf '%s\n' '3x menu | status | check | sync | info | links | qr [序号] | logs | migrate' \
            '3x doctor | domain panel|node 新域名 [--plan] | export [--data-only]' \
            '3x configure | preview | update [--protocols 1,2,9] [--site docs] [--ech|--no-ech]' \
            '3x service [start|stop|restart|status] | backup | backups | verify 名称 | restore 名称 | uninstall [--plan]'; return 0 ;;
    esac
    ((EUID == 0)) || tx_die '请用 sudo 运行。'
    [[ -f $BASE/configured && -f $BASE/access.txt && ! -L $BASE && ! -L $STATE ]] || tx_die '找不到完整安装。'
    cd /
    case $op in
        menu) tx_menu; return 0 ;;
        preview) tx_latest --update --auto --plan; return 0 ;;
        update) shift; tx_latest --update --auto "$@"; return 0 ;;
        configure) tx_main --update; return 0 ;;
    esac
    if [[ $op == export ]]; then
        TMP=$(mktemp -d /opt/.tx-setup.XXXXXXXXXX)
    else
        exec 9>/run/3x-caddy.lock
        flock -n 9 || tx_die '另一个管理任务正在运行。'
        TMP=$(mktemp -d /run/tx-setup.XXXXXXXXXX)
    fi
    trap tx_cleanup EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    if [[ -e $BACKUPS/pending && $op != logs && $op != backups && $op != status ]]; then
        tx_die '升级未完成，请用 --update 恢复。'
    fi
    case $op in
        status) tx_status ;;
        check) tx_health ;;
        doctor) tx_doctor ;;
        domain) shift; tx_change_domain "$@" ;;
        export) (($# <= 2)) || tx_die '请用 3x export [--data-only]'; tx_export_bundle "$arg" ;;
        sync)
            read -r NODE < "$BASE/node"
            tx_renew
            tx_refresh_links
            if systemctl is-failed --quiet tx-cert.service; then systemctl reset-failed tx-cert.service; fi
            printf '证书、ECH 与链接已检查并同步。\n' ;;
        info) printf '仅在私密终端查看，初始密码可能已修改。\n'; head -n 4 "$BASE/access.txt" ;;
        links) tx_refresh_links; cat -n "$TMP/links" ;;
        qr) tx_qr "${arg:-0}" ;;
        backup) tx_backup_manual ;;
        backups) tx_backups ;;
        verify) tx_verify_backup "$arg" ;;
        restore) tx_rollback "$arg" ;;
        service) tx_service "$arg" ;;
        logs) tx_logs ;;
        uninstall) [[ $# == 1 || ( $# == 2 && $arg == --plan ) ]] || tx_die '请用 3x uninstall [--plan]'; tx_uninstall "$arg" ;;
        *) tx_die '未知操作，请运行 3x help。' ;;
    esac
}

tx_entry() {
    case ${1:-} in
        --update|--upgrade) tx_latest "$@" ;;
        --*|-h) tx_main "$@" ;;
        '') tx_manage menu ;;
        *) tx_manage "$@" ;;
    esac
}

tx_reuse() {
    local key=$1
    [[ -f $BASE/components && ! -L $BASE/components && $(head -n 1 "$BASE/components") == "$key" ]] || return 1
    (cd "$BASE" && tail -n +2 components | sha256sum --status --strict -c -) || return 1
    [[ -x $BASE/caddy && -x $BASE/x-ui && -x $BASE/xray-linux-$ARCH ]]
}

tx_fast_update() {
    [[ $REUSE == 1 && $SITE_SET == 0 && $ECH == "$CURRENT_ECH" && ${KEYS[*]} == "${OLD_KEYS[*]}" ]] || return 1
    cmp -s "$TMP/Caddyfile" "$BASE/Caddyfile" || return 1
    cmp -s <(tx_unit "$EDGE") "$UNITS/$EDGE.service" || return 1
    cmp -s <(tx_unit "$PANEL" "$STATE/$PANEL/$JOB") "$UNITS/$PANEL.service" || return 1
    return 0
}

# The sender is streamed over SSH. It can read an unmodified v2.0 installation.
# Only snapshot data crosses the wire. Never source the remote installer.
tx_move_export() (
    set -euo pipefail
    umask 077
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
    local base=/opt/3x-caddy state=/var/lib/3x-caddy dir job work file db link attempt
    ((EUID == 0)) || { echo '旧机需要 root 或免密 sudo。' >&2; exit 1; }
    exec 8>/run/3x-caddy.lock
    flock -n 8 || { echo '旧机管理任务正在执行。' >&2; exit 1; }
    [[ -f $base/configured && ! -e $base/pending && ! -e /var/backups/3x-caddy/pending &&
       -s $base/access.txt && -s $base/node && -s $base/Caddyfile && -s $base/components ]] ||
        { echo '需要已完成安装的 v2.0 或更高版本，且没有待恢复任务。' >&2; exit 1; }
    dir=$(sed -n 's/^Environment=XUI_DB_FOLDER=//p' /etc/systemd/system/tx-panel.service)
    job=${dir##*/}
    [[ $job =~ ^setup-[a-f0-9]{12}$ && $dir == "$state/tx-panel/$job" &&
       ! -L $state && ! -L $state/tx-panel && ! -L $state/tx-caddy &&
       ! -L $dir && ! -L $dir/bin && -s $dir/x-ui.db && ! -L $dir/x-ui.db ]] || exit 1
    work=$(mktemp -d /var/tmp/tx-export.XXXXXXXXXX)
    trap 'rm -rf -- "$work"' EXIT
    trap 'exit 1' HUP INT TERM
    cd "$work"
    mkdir app
    if [[ -n ${1:-} ]]; then
        mkdir app/payload
        cp "$1/ui.tgz" "$1/caddy.tgz" app/payload/
    fi
    printf '%s\n' "$job" > job
    head -n 1 "$base/components" | cut -d' ' -f1,2 > versions
    for file in access.txt node Caddyfile site www tls ech-state uses-node-cert configured; do
        if [[ -e $base/$file ]]; then cp -a -- "$base/$file" app/; fi
    done
    # Discard partial copies if a live file vanished, then start with an empty directory.
    for attempt in 1 2 3; do
        mkdir state
        if cp -a -- "$state/tx-caddy" "$state/tx-panel" state/ 2>copy-error; then break; fi
        if ((attempt == 3)); then cat copy-error >&2; exit 1; fi
        rm -rf -- "${work:?}/state"
        sleep 1
    done
    db=state/tx-panel/$job/x-ui.db
    # Rebuild only the installer's per-architecture symlinks on the destination.
    while IFS= read -r -d '' link; do
        case $link in
            state/tx-panel/setup-*/bin/*)
                case $(readlink "$link") in
                    /opt/3x-caddy/xray-linux-*|/opt/3x-caddy/geo*.dat) rm -- "$link" ;;
                esac ;;
        esac
    done < <(find state -type l -print0)
    if [[ -n $(find app state ! -type f ! -type d -print -quit) ]]; then
        echo '发现自定义软链接或特殊文件，请先处理。' >&2; exit 1
    fi
    rm -f -- "$db" "$db-wal" "$db-shm" "$db-journal"
    # Take a transactional snapshot including committed WAL changes, without stopping the source.
    cd /
    runuser -u tx-panel -- /bin/bash -c '
        set -euo pipefail
        umask 077
        tmp=$(mktemp -d /var/tmp/tx-sqlite.XXXXXXXXXX)
        trap "rm -rf -- \"$tmp\"" EXIT
        sqlite3 -batch -bail -readonly "$1" ".timeout 15000" ".backup $tmp/panel.db" >/dev/null
        [[ $(sqlite3 -readonly "$tmp/panel.db" "PRAGMA quick_check;") == ok ]]
        cat "$tmp/panel.db"
    ' bash "$dir/x-ui.db" > "$work/$db"
    cd "$work"
    find app state job versions -type f -print0 | sort -z | xargs -0 sha256sum -- > manifest
    tar --hard-dereference -cf - app state job versions manifest | gzip -1
)

tx_move_args() {
    local host=$1 port=$2 ask=0 user
    if [[ -z $host ]]; then
        ask=1
        tx_input
        printf '%s\n' '请连接旧机的 SSH 地址。使用 root 或能免密执行 sudo 的账号。' \
            '请先保留两个域名的原解析，等目标机校验完成再切换。'
    fi
    while :; do
        if ((ask)); then tx_read host '旧机地址（IP 或 用户名@IP，默认 root）：'; fi
        user=root
        if [[ $host == *@* ]]; then user=${host%%@*}; host=${host#*@}; fi
        if [[ $user =~ ^[a-zA-Z_][a-zA-Z0-9_.-]{0,31}$ &&
            ( $host =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ || $host =~ ^[a-fA-F0-9:]*:[a-fA-F0-9:]+$ ) ]]; then
            break
        fi
        ((ask)) || tx_die '请提供 SSH 主机名或 IP，端口单独填写。'
        printf '旧机地址无效。请只填主机名或 IP，端口在下一步填写。\n'
    done
    while :; do
        if ((ask)) && [[ -z $2 ]]; then tx_read port '旧机 SSH 端口 [22]：'; fi
        port=${port:-22}
        if [[ $port =~ ^[1-9][0-9]{0,4}$ ]] && ((port<=65535)); then break; fi
        ((ask)) && [[ -z $2 ]] || tx_die 'SSH 端口无效。'
        printf '端口需为 1 到 65535 之间的整数。\n'
    done
    MOVE_USER=$user MOVE_HOST=$host MOVE_PORT=$port
    printf '迁移来源  %s@%s  SSH %s\n' "$MOVE_USER" "$MOVE_HOST" "$MOVE_PORT"
}

tx_move_pull() {
    local remote='bash -s'
    if [[ $MOVE_USER != root ]]; then remote='sudo -n bash -s'; fi
    # Keep passwords and keys in the SSH client. Require normal host-key verification.
    { declare -f tx_move_export; printf '\ntx_move_export\n'; } |
        ssh -T -o StrictHostKeyChecking=ask -o ForwardAgent=no -o ClearAllForwardings=yes \
            -o ConnectTimeout=20 -o ServerAliveInterval=20 -p "$MOVE_PORT" -l "$MOVE_USER" \
            -- "$MOVE_HOST" "$remote"
}

tx_move_unpack() (
    set -euo pipefail
    local job src_xui src_caddy dir=$TMP/incoming
    mkdir "$dir"
    # Extract as an unprivileged user in an otherwise inaccessible staging directory.
    cd "$dir"
    chown nobody .
    # Preserve the source website's public-read bits without enabling extra permissions.
    umask 022
    gzip -dc "$TMP/transfer.gz" | runuser -u nobody -- tar -xf - --no-same-owner --no-same-permissions --keep-old-files
    umask 077
    chown root:root .
    [[ -z $(find . ! -type d ! -type f -print -quit) && -z $(find . -type f -links +1 -print -quit) ]] ||
        tx_die '迁移数据含有不安全的文件类型。'
    [[ -s manifest && -s job && -s versions && -f app/configured && -s app/node &&
       -s app/access.txt && -s app/Caddyfile && -d state/tx-caddy && -d state/tx-panel ]] ||
        tx_die '迁移数据不完整。'
    read -r job < job
    read -r src_xui src_caddy < versions
    [[ $job =~ ^setup-[a-f0-9]{12}$ && -s state/tx-panel/$job/x-ui.db && -d state/tx-panel/$job/bin ]] ||
        tx_die '面板目录无效。'
    [[ $src_xui == "$XUI" && $src_caddy == "$CADDY" ]] ||
        tx_die '源和目标的组件版本不同，请先在旧机更新到对应版本。'
    find app state job versions -type f -print0 | sort -z | xargs -0 sha256sum -- > "$TMP/expected"
    cmp -s manifest "$TMP/expected" || tx_die '迁移数据摘要不一致。'
    chown -R root:root app state
    chmod -R u=rwX,go= state
    find app -mindepth 1 -maxdepth 1 ! -name www -exec chmod -R u=rwX,go= {} +
    printf '已验证迁移文件清单。\n'
)


tx_move_cancel() {
    local unit user
    [[ $BASE == /opt/3x-caddy && $STATE == /var/lib/3x-caddy &&
       $TMP == /opt/.tx-setup.?????????? && -f $STATE/${TMP##*/} ]] || return 0
    printf '目标机验证失败，正在撤回本次创建的服务。旧机不受影响。\n' >&2
    for unit in tx-cert.timer tx-cert.service "$PANEL.service" "$EDGE.service"; do
        [[ -f $UNITS/$unit ]] || continue
        systemctl disable --now "$unit" >/dev/null 2>&1 || systemctl stop "$unit" 2>/dev/null
        rm -f -- "$UNITS/$unit"
    done
    systemctl daemon-reload
    for user in "$PANEL" "$EDGE"; do
        if [[ $(getent passwd "$user" | cut -d: -f6) == "$STATE/$user" ]]; then userdel "$user"; fi
    done
    if [[ -f $BASE/${TMP##*/} ]]; then rm -rf --one-file-system -- "$BASE"; fi
    rm -rf --one-file-system -- "$STATE"
}

tx_move_deploy() {
    local src=$TMP/incoming job file user deadline code=404
    read -r job < "$src/job"
    for file in access.txt node Caddyfile site www tls ech-state uses-node-cert configured; do
        if [[ -e $src/app/$file ]]; then mv -T "$src/app/$file" "$TMP/release/$file"; fi
    done
    if [[ -d $TMP/release/www ]]; then
        find "$TMP/release/www" -type d -exec chmod u=rwx,go-w {} +
        find "$TMP/release/www" -type f -exec chmod u=rw,go-wx {} +
    fi
    chmod 755 "$TMP/release"
    tx_write_script
    tx_check_clean
    mkdir -m755 "$STATE"
    touch "$STATE/${TMP##*/}" "$TMP/release/${TMP##*/}"
    MIGRATING=1
    mv -T "$TMP/release" "$BASE"
    tx_services # Build local service accounts and the unit, never import remote units.
    for user in "$EDGE" "$PANEL"; do
        cp -a -- "$src/state/$user/." "$STATE/$user/"
        chown -R "$user:$user" "$STATE/$user"
        chmod 700 "$STATE/$user"
    done
    chown root:"$EDGE" "$BASE/Caddyfile"
    chmod 640 "$BASE/Caddyfile"
    for file in "$BASE/tls/node.key" "$BASE/tls/node.crt"; do
        if [[ -f $file ]]; then chown root:"$PANEL" "$file"; chmod 640 "$file"; fi
    done
    ln -s "$BASE"/xray-linux-* "$BASE"/*.dat "$STATE/$PANEL/$job/bin/"
    tx_unit "$PANEL" "$STATE/$PANEL/$job" > "$TMP/unit"
    install -m644 "$TMP/unit" "$UNITS/$PANEL.service"
    systemctl daemon-reload
    MODE=update
    tx_context
    [[ $(tx_db 'PRAGMA quick_check;') == ok ]] || tx_die '目标机数据库校验失败。'
    tx_ports
    tx_free_ports
    systemctl start "$EDGE"
    if [[ $SITE != none ]]; then code=200; fi
    deadline=$((SECONDS+60))
    # tx_https saves the most recent body. Keep the site response for cmp.
    until [[ $(tx_https "$PANEL_HOST" '' 2>/dev/null || :) == 404 &&
             $(tx_https "$NODE" '' 2>/dev/null || :) == "$code" ]]; do
        ((SECONDS < deadline)) || tx_die '原证书或 Caddy 配置无法在新机使用，暂不要切换 DNS。'
        sleep 2
    done
    if [[ $SITE != none ]]; then cmp -s "$TMP/body" "$BASE/www/index.html" || tx_die '首页不匹配。'; fi
    if ((CERT)); then tx_sync initial; fi
    if ((ECH)); then tx_ech_read "$STATE/$EDGE/caddy/ech/configs"; fi
    tx_update_verify
    tx_move_compare
    systemctl enable "$EDGE" "$PANEL"
    tx_link add
    MIGRATING=0
    rm -f -- "$BASE/${TMP##*/}" "$STATE/${TMP##*/}"
    printf '迁移完成。目标机 HTTPS、面板、订阅和端口通过本机校验。\n'
    printf '请把 %s 和 %s 的 A / AAAA 记录切换到新机，并检查云防火墙。\n' "$PANEL_HOST" "$NODE"
    printf '请用原账号、原订阅从外网验证，再停用旧机。快照后的变更不会自动合并。\n'
}

tx_migrate() {
    local pkg
    tx_check_clean
    [[ ! -e $BACKUPS/pending ]] || tx_die '目标机存在未完成的升级。'
    if [[ -z $MOVE_FILE ]] && ! command -v ssh >/dev/null; then
        if ((PLAN)); then tx_die '预检需要 SSH 客户端。'; fi
        case $FAMILY in
            apt) pkg=openssh-client ;;
            rpm) pkg=openssh-clients ;;
            arch) pkg=openssh ;;
        esac
        tx_install_deps "$pkg"
    fi
    id nobody >/dev/null 2>&1 || tx_die '目标系统缺少 nobody 用户，无法隔离解包。'
    if [[ -n $MOVE_FILE ]]; then
        printf '\n[2/4] 解密并校验迁移包。\n'
        tx_gpg import
    else
        printf '\n[2/4] 连接旧机，请核对 SSH 主机密钥指纹，暂时停止修改配置。\n'
        tx_move_pull > "$TMP/transfer.gz" || tx_die 'SSH 传输失败，请检查地址、主机指纹、端口和权限。'
    fi
    tx_move_unpack
    tx_move_probe
    if ((PLAN)); then printf '预检结束，未部署服务，未切换 DNS。\n'; return 0; fi
    printf '\n[3/4] 准备并验证目标架构的组件。\n'
    tx_packages
    printf '\n[4/4] 导入数据并检查本机 HTTPS、面板和订阅。\n'
    tx_move_deploy
}

tx_move_help() {
    printf '%s\n' '在空白新 VPS 上以 root 运行以下命令，按提示连接本机。' \
        'curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --migrate' \
        '新机追加 --plan 可单独预检。也可在本机运行 sudo 3x export，安全复制加密包和 install.sh 到新机。' \
        'sudo bash install.sh --import /root/migration.gpg [--plan]' \
        '本机无需停服。请等新机校验通过后再切换两个域名。'
}

tx_http_get() {
    local url=$1 file=$2 accept=$3 attempt
    for attempt in 1 2 3; do
        if curl -qfsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 480 \
            -H "Accept: $accept" -o "$file.part" "$url" && [[ -s $file.part ]]; then
            mv -f "$file.part" "$file" || return 1
            return 0
        fi
        rm -f -- "$file.part"
        if ((attempt < 3)); then
            printf 'GitHub 下载失败，%s 秒后重试。\n' "$attempt" >&2
            sleep "$attempt"
        fi
    done
    return 1
}

tx_fetch() {
    local url=$1 file=$2 repo endpoint name id alt accept=application/octet-stream
    if tx_http_get "$url" "$file" "$accept"; then return 0; fi
    printf '正在切换到 GitHub 官方 API。\n' >&2
    if [[ $url =~ ^https://raw\.githubusercontent\.com/YANGuuui/3x-ui-xhttp-caddy/([a-f0-9]{40})/(sites/[a-z]+/[A-Za-z0-9_.-]+)$ ]]; then
        alt="https://api.github.com/repos/YANGuuui/3x-ui-xhttp-caddy/contents/${BASH_REMATCH[2]}?ref=${BASH_REMATCH[1]}"
        accept=application/vnd.github.raw+json
    else
        if [[ $url =~ ^https://github\.com/(MHSanaei/3x-ui|caddyserver/caddy)/releases/download/(v[0-9.]+)/([A-Za-z0-9_.-]+)$ ]]; then
            repo=${BASH_REMATCH[1]} endpoint=tags/${BASH_REMATCH[2]} name=${BASH_REMATCH[3]}
        elif [[ $url =~ ^https://github\.com/YANGuuui/3x-ui-xhttp-caddy/releases/latest/download/(install\.sh|SHA256SUMS)$ ]]; then
            repo=YANGuuui/3x-ui-xhttp-caddy endpoint=latest name=${BASH_REMATCH[1]}
        else tx_die '下载地址没有受信的备用来源。'; fi
        tx_http_get "https://api.github.com/repos/$repo/releases/$endpoint" "$file.json" application/vnd.github+json ||
            tx_die 'GitHub 发布信息不可用，请检查网络或 API 限额。'
        id=$(jq -er --arg n "$name" '.assets[] | select(.name==$n) | .id' "$file.json") || tx_die '找不到发布文件。'
        [[ $id =~ ^[1-9][0-9]*$ ]] || tx_die '发布文件 ID 无效。'
        rm -f "$file.json"
        alt="https://api.github.com/repos/$repo/releases/assets/$id"
    fi
    tx_http_get "$alt" "$file" "$accept" || tx_die '两个 GitHub 地址均无法下载，请检查网络。'
}

tx_doctor() {
    local unit p proto rows local_ips host addr
    MODE=update PLAN=1
    for unit in "$EDGE" "$PANEL"; do
        if ! systemctl is-active --quiet "$unit"; then
            printf '[异常] %s 未运行，请用 journalctl -u %s -n 30 检查启动错误。\n' "$unit" "$unit"
        elif ! systemctl is-enabled --quiet "$unit"; then
            printf '[提示] %s 未启用开机自启。\n' "$unit"
        fi
    done
    if ! (tx_context); then
        tx_die '无法读取受管配置，请核对面板数据库、服务单元与 access.txt。'
    fi
    tx_context
    tx_ports
    for proto in tcp udp; do
        local -a ports=()
        if [[ $proto == tcp ]]; then ports=("${TCP[@]}" "${LOCAL_PORTS[@]}"); else ports=("${UDP[@]}"); fi
        for p in "${ports[@]}"; do
            rows=$(ss -H -ln"${proto:0:1}" "sport = :$p" || :)
            if [[ -z $rows ]]; then
                unit=$PANEL
                if [[ $p == 80 || $p == 443 ]]; then unit=$EDGE; fi
                printf '[异常] %s %s 没有监听，请检查 %s 的日志与端口配置。\n' "${proto^^}" "$p" "$unit"
            fi
        done
    done
    local_ips=$(tx_local_ips || :)
    for host in "$PANEL_HOST" "$NODE"; do
        addr=$(tx_resolve "$host" || :)
        if [[ -z $addr ]]; then printf '[异常] %s 无解析结果，请核对 A / AAAA 和系统解析器。\n' "$host"
        else
            while read -r p; do
                if ! grep -Fxq "$p" <<< "$local_ips"; then
                    printf '[提示] %s 解析到 %s，本机接口未列出此地址。请核对 CDN、NAT 或过期记录。\n' "$host" "$p"
                fi
            done <<< "$addr"
        fi
    done
    tx_health
}

# Edit only the named site labels and Caddy's own ECH directive.
tx_change_domain() {
    local kind=${1:-} new=${2:-} flag=${3:-} old old_node old_panel addr deadline code=404 k id
    [[ $# -le 3 && ( -z $flag || $flag == --plan ) ]] || tx_die '用法 3x domain panel|node 新域名 [--plan]'
    PLAN=1 MODE=update
    tx_context
    old_node=$NODE old_panel=$PANEL_HOST
    printf '现有面板 %s，节点 %s\n' "$PANEL_HOST" "$NODE"
    if [[ -z $kind ]]; then tx_read kind '更换 1 面板域名 / 2 节点域名：'; fi
    case $kind in
        1|panel) old=$PANEL_HOST ;;
        2|node) old=$NODE ;;
        *) tx_die '请选择 panel 或 node。' ;;
    esac
    if [[ -z $new ]]; then tx_read new '已解析到本机的新域名：'; fi
    new=$(tx_normalize_host "$new") || tx_die '新域名格式无效。'
    [[ $new != "$NODE" && $new != "$PANEL_HOST" ]] || tx_die '请选择与当前两个域名不同的新域名。'
    printf '计划将 %s 换为 %s，保留账号、密码、路径、用户和节点密钥。\n' "$old" "$new"
    if [[ $old == "$NODE" ]]; then
        printf '节点、网站和订阅的主机名将变化。需重新导入订阅。面板地址不变。\n'
        NODE=$new
    else
        printf '只有面板地址变化，订阅网址不变。若启用 ECH，请在切换后刷新订阅。\n'
        PANEL_HOST=$new
    fi
    awk -v old="$old" -v new="$new" -v ech="$ECH" -v panel="$old_panel" '
        $1==old && $2=="{" && NF==2 {sub(/^[[:space:]]*[^[:space:]]+/,new); sites++}
        $1=="ech" && $2==old && NF==2 {print "    ech " new; keys++;next}
        {print}
        END {if (sites!=1 || (old==panel && ech && keys!=1)) exit 1}
    ' "$BASE/Caddyfile" > "$TMP/Caddyfile" || tx_die 'Caddyfile 含自定义域名配置，无法安全修改。'
    addr=$(tx_resolve "$new" || :)
    [[ -n $addr ]] || tx_die '新域名尚未解析。请先配置 DNS。'
    printf '解析结果 %s\n' "${addr//$'\n'/ }"
    printf '请确认新域名指向本机，签发证书时建议使用仅 DNS。切换会短暂停服，原域名不再由脚本提供服务。\n'
    if [[ $flag == --plan ]]; then return 0; fi
    tx_confirm CHANGE '将创建完整备份并检查新域名的证书和订阅。'
    PLAN=0
    tx_snapshot
    install -g "$EDGE" -m640 "$TMP/Caddyfile" "$BASE/Caddyfile"
    systemctl start "$EDGE"
    if [[ $SITE != none ]]; then code=200; fi
    printf '等待新域名证书和 HTTPS，最长约 5 分钟…\n'
    deadline=$((SECONDS+300))
    until [[ $(tx_https "$PANEL_HOST" '' 2>/dev/null || :) == 404 &&
             $(tx_https "$NODE" '' 2>/dev/null || :) == "$code" ]]; do
        ((SECONDS < deadline)) || tx_die '新域名 HTTPS 验证失败，将恢复原服务。'
        sleep 2
    done
    if [[ $SITE != none ]]; then cmp -s "$TMP/body" "$BASE/www/index.html" || tx_die '首页校验失败。'; fi
    if ((CERT)); then tx_sync initial; fi
    if ((ECH)); then tx_ech_read "$STATE/$EDGE/caddy/ech/configs"; fi
    if [[ $old == "$old_node" ]]; then
        for k in "${!IN_ID[@]}"; do
            id=${IN_ID[k]}
            tx_db "UPDATE hosts SET address='$new',
                sni=CASE WHEN sni='$old' THEN '$new' ELSE sni END,
                snis=replace(snis,'\"$old\"','\"$new\"'),
                host_header=CASE WHEN host_header='$old' THEN '$new' ELSE host_header END
                WHERE id=${HOST_ID[k]} AND inbound_id=$id AND address='$old';"
            case $k in
                2) tx_db "UPDATE inbounds SET stream_settings=json_set(stream_settings,'$.tlsSettings.serverName','$new')
                    WHERE id=$id AND json_extract(stream_settings,'$.tlsSettings.serverName')='$old';" ;;
                3) tx_db "UPDATE inbounds SET settings=json_set(settings,'$.server.sni','$new')
                    WHERE id=$id AND json_extract(settings,'$.server.sni')='$old';" ;;
                9) tx_db "UPDATE inbounds SET stream_settings=json_set(stream_settings,'$.realitySettings.serverNames[0]','$new')
                    WHERE id=$id AND json_extract(stream_settings,'$.realitySettings.serverNames[0]')='$old';" ;;
            esac
        done
        tx_db "UPDATE settings SET value=replace(value,'https://$old/','https://$new/') WHERE key='subURI' AND value LIKE 'https://$old/%';"
        printf '%s\n' "$NODE" > "$BASE/node"
    fi
    tx_update_selection
    {
        printf '面板 https://%s/%s/\n' "$PANEL_HOST" "$ADMIN_PATH"
        sed -n '2,3p' "$BASE/access.txt"
        printf '订阅 https://%s/%s/%s\n' "$NODE" "$SUB_PATH" "$SUB_ID"
    } > "$TMP/header"
    install -m600 "$TMP/header" "$BASE/access.txt"
    tx_context
    tx_update_verify
    if [[ $old == "$old_node" ]] && grep -Fq "@$old:" "$TMP/links"; then
        tx_die '订阅仍含旧地址，已停止切换。'
    fi
    rm -f -- "$BACKUPS/pending"
    STOPPING=0
    printf '域名切换完成。请在私密终端运行 sudo 3x info 获取最新地址。备份 %s\n' "$SNAP"
    tx_prune
}

tx_gpg() {
    local purpose=$1 secret repeat
    if ! command -v gpg >/dev/null; then
        if ((PLAN)); then tx_die '预检需要 gpg，请先安装 GnuPG。'; fi
        tx_platform /etc
        tx_manager
        if [[ $FAMILY == rpm ]]; then tx_install_deps gnupg2; else tx_install_deps gnupg; fi
    fi
    mkdir -m700 "$TMP/gpg"
    tx_input
    tx_read secret '迁移包口令（输入不回显）：' secret
    [[ -n $secret ]] || tx_die '口令不能为空。'
    local -a opts=(--no-options --homedir "$TMP/gpg" --batch --pinentry-mode loopback --passphrase-fd 3 --no-symkey-cache)
    if [[ $purpose == export ]]; then
        ((${#secret} >= 12)) || tx_die '请设置至少 12 字节的独立强口令。'
        tx_read repeat '再输入一次迁移包口令：' secret
        [[ $secret == "$repeat" ]] || tx_die '两次口令不一致。'
        gpg "${opts[@]}" --symmetric --cipher-algo AES256 --compress-algo none \
            --output "$TMP/migration.gpg" "$TMP/transfer.gz" 3<<<"$secret" || tx_die '加密失败，未输出迁移包。'
    else
        gpg "${opts[@]}" --output "$TMP/transfer.gz" --decrypt "$MOVE_FILE" 3<<<"$secret" ||
            tx_die '解密失败，请核对口令和迁移包完整性。'
    fi
}

tx_export_bundle() {
    local bundle='' dest
    case ${1:-} in
        '') tx_packages export; bundle=$TMP ;;
        --data-only) printf '仅导出数据。导入时需要联网下载组件。\n' ;;
        *) tx_die '用法 3x export [--data-only]' ;;
    esac
    printf '正在创建在线快照，源服务器继续运行。请妥善保存口令。\n'
    tx_move_export "$bundle" > "$TMP/transfer.gz"
    tx_gpg export
    install -d -m700 "$BACKUPS"
    dest=$(mktemp -d "$BACKUPS/export-XXXXXXXXXX")
    install -m600 "$TMP/migration.gpg" "$dest/migration.gpg"
    printf '加密迁移包 %s/migration.gpg\n复制到新机后先运行 sudo bash install.sh --import /root/migration.gpg --plan\n' "$dest"
}

# Compare stable fields, excluding connection counters and runtime timestamps.
tx_identity() {
    tx_db "SELECT id,hex(username),hex(password) FROM users ORDER BY id;
        SELECT id,hex(email),hex(sub_id),hex(uuid),hex(password),hex(auth),hex(flow),hex(secret),limit_ip,limit_hwid,enable,total_gb,expiry_time FROM clients ORDER BY id;
        SELECT client_id,inbound_id,hex(flow_override) FROM client_inbounds ORDER BY client_id,inbound_id;
        SELECT id,hex(tag),protocol,port,enable,exclude_from_sub,total,expiry_time,hex(settings),hex(stream_settings) FROM inbounds ORDER BY id;
        SELECT id,inbound_id,hex(address),port,hex(sni),hex(snis),hex(ech_config_list),hex(host_header),hex(path),is_disabled,is_hidden FROM hosts ORDER BY id;
        SELECT key,hex(value) FROM settings WHERE key IN ('subURI','subPath','webBasePath','subEnable') ORDER BY key;" | sha256sum
}

tx_site_hash() (
    cd "$BASE"
    if [[ -d www ]]; then find www -type f -print0 | sort -z | xargs -0 -r sha256sum --; fi
    sha256sum Caddyfile node
    head -n 4 access.txt | sha256sum
)

tx_move_probe() (
    set -euo pipefail
    local src=$TMP/incoming job tmpdb need free part
    local BASE=$TMP/incoming/app PANEL=nobody PLAN=1
    read -r job < "$src/job"
    tmpdb=$(mktemp -d /var/tmp/tx-probe.XXXXXXXXXX)
    trap 'rm -rf -- "$tmpdb"' EXIT
    local STATE=$tmpdb UNITS=$tmpdb
    mkdir -p "$tmpdb/$PANEL/$job"
    install -m600 -o nobody "$src/state/tx-panel/$job/x-ui.db" "$tmpdb/$PANEL/$job/x-ui.db"
    chown nobody "$tmpdb/$PANEL/$job"
    chmod 700 "$tmpdb/$PANEL/$job"
    printf 'Environment=XUI_DB_FOLDER=%s\n' "$tmpdb/$PANEL/$job" > "$tmpdb/$PANEL.service"
    chmod 711 "$tmpdb" "$tmpdb/$PANEL"
    tx_context
    [[ $(tx_db 'PRAGMA quick_check;') == ok ]] || tx_die '快照数据库校验失败。'
    tx_identity > "$TMP/identity"
    tx_site_hash > "$TMP/site-hash"
    tx_db "SELECT 'i'||id,up,down FROM inbounds UNION ALL SELECT 'c'||id,up,down FROM client_traffics ORDER BY 1;" > "$TMP/counters"
    printf '快照中的面板 %s，节点 %s，网站 %s，受管入站 %d 个。\n' "$PANEL_HOST" "$NODE" "$SITE" "${#KEYS[@]}"
    tx_ports
    tx_free_ports
    if [[ $SITE != none && ! -s $BASE/www/index.html ]]; then tx_die '快照缺少网站首页。'; fi
    if ((CERT)); then
        openssl x509 -in "$BASE/tls/node.crt" -noout -checkend 0 >/dev/null || tx_die '节点证书缺失或已过期。'
    fi
    if [[ -d $BASE/payload ]]; then tx_packages verify; fi
    for part in /opt /var/lib; do
        need=$(du -sk "$src/state" | awk '{print $1+131072}')
        if [[ $part == /opt ]]; then need=$((need+1048576)); fi
        free=$(df -Pk "$part" | awk 'END {print $4}')
        ((free >= need)) || tx_die "$part 空间不足，建议预留 $need KiB。"
    done
    printf '迁移预检通过，已核对组件版本、磁盘、端口、数据库和文件摘要。\n'
)

tx_move_compare() {
    tx_identity > "$TMP/live-identity"
    tx_site_hash > "$TMP/live-site"
    tx_db "SELECT 'i'||id,up,down FROM inbounds UNION ALL SELECT 'c'||id,up,down FROM client_traffics ORDER BY 1;" > "$TMP/live-counters"
    cmp -s "$TMP/identity" "$TMP/live-identity" || tx_die '账号、客户、订阅或入站配置与快照不一致。'
    cmp -s "$TMP/site-hash" "$TMP/live-site" || tx_die '面板记录、域名、Caddy 或网站内容与快照不一致。'
    awk -F'|' '
        function lower(a,b) {return length(a)!=length(b) ? length(a)<length(b) : "x" a < "x" b}
        NR==FNR {up[$1]=$2;down[$1]=$3;next}
        ($1 in up) {
            if (lower($2,up[$1]) || lower($3,down[$1])) exit 1
            delete up[$1]
        }
        END {for (key in up) exit 1}' "$TMP/counters" "$TMP/live-counters" ||
        tx_die '迁移后入站或客户流量记录缺失或发生回退。'
    printf '一致性验证通过。账号、客户、订阅、节点、入站流量及网站已核对。\n'
}

tx_die() { printf '错误：%s\n' "$*" >&2; exit 1; }

tx_cleanup() {
    local rc=$?
    set +e
    if ((rc && MIGRATING)); then tx_move_cancel; fi
    if ((rc && STOPPING)); then
        trap - INT TERM HUP
        ( set -e; tx_restore )
        if (($?)); then printf '自动恢复失败，请检查备份 %s 和服务日志。\n' "$SNAP" >&2; fi
    fi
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
    local selection=${1:-$DEFAULT_PROTOCOLS} k
    local -a input
    selection=${selection//，/,}
    [[ $selection != all ]] || selection=1,2,3,4,5,6,7,8,9
    [[ $selection =~ ^[1-9,\ ]+$ ]] || tx_die '协议编号应在 1 到 9 之间。'
    read -ra input <<< "${selection//,/ }"
    KEYS=()
    for k in "${input[@]}"; do
        [[ $k =~ ^[1-9]$ ]] || tx_die '请用逗号或空格分隔协议编号。'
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
            9) TCP+=("${PORT[k]}") ;;
            8) TCP+=("${PORT[k]}"); UDP+=("${PORT[k]}") ;;
            *) LOCAL_PORTS+=("${PORT[k]}") ;;
        esac
    done
    printf '公网 TCP  %s\n公网 UDP  %s\n' "${TCP[*]}" "${UDP[*]:-无}"
}

tx_random() { openssl rand -hex "$1"; }

tx_ech_choice() {
    local ans
    if [[ " ${KEYS[*]} " =~ \ [14567]\  ]]; then
        if (( ! AUTO && ! ECH_SET )); then
            while :; do
                tx_read ans "开启 ECH？需客户端支持并定期刷新订阅，外层域名为 $PANEL_HOST [y/N]："
                case ${ans,,} in
                    y|yes) ECH=1; break ;;
                    n|no|'') ECH=0; break ;;
                    *) printf '请输入 y 或 n。\n' ;;
                esac
            done
        fi
    elif (( ECH )); then
        tx_die 'ECH 需要至少选择一个通过 Caddy 的 TLS 节点（1、4、5、6 或 7）。'
    fi
    if [[ ${MODE:-} == install || ${MODE:-} == plan ]]; then return 0; fi
    if ((ECH)); then
        printf 'ECH 开启（实验功能）。外层 SNI 为 %s，使用 TLS 1.3，客户端需支持订阅中的 ech 参数。\n' "$PANEL_HOST"
    else
        printf 'ECH 关闭。\n'
    fi
}

tx_site_choice() {
    local ask=0 value
    if (( ! SITE_SET && ! AUTO )); then
        ask=1
        printf '%s\n' '节点域名首页' \
            '  1. 山邮 · 轻量个人博客（约 10 KB，无 JS）' \
            '  2. 远地点 · 影像画廊（约 2.3 MB，分类和大图浏览）' \
            '  3. 色纸 · 交互式 CSS 手册（约 14 KB，实时预览和导出）' \
            '  4. 自定义静态目录（仅限公开文件）' \
            '  5. 不部署网站（返回 404）'
    fi
    while :; do
        value=$SITE
        if ((ask)); then
            if [[ ${MODE:-} == update ]]; then
                tx_read value "回车保留 $CURRENT_SITE 和现有文件，重新选择会替换网站："
                if [[ -z $value ]]; then SITE=$CURRENT_SITE; return 0; fi
            else
                tx_read value '网站类型 [1]：'
            fi
        fi
        case $value in
            ''|1|blog) SITE=blog ;;
            2|gallery) SITE=gallery ;;
            3|docs) SITE=docs ;;
            4|custom) SITE=custom ;;
            5|none) SITE=none ;;
            *)
                ((ask)) || tx_die '网站类型应为 1–5 或 blog、gallery、docs、custom、none。'
                printf '请输入 1 到 5，或直接回车。\n'
                continue ;;
        esac
        if [[ $SITE == custom ]]; then
            while :; do
                if [[ -z $SITE_DIR && $AUTO == 0 ]]; then
                    tx_read value '静态目录绝对路径（需包含 index.html）：'
                else
                    value=$SITE_DIR
                fi
                if [[ $value == /* && -d $value && ! -L $value ]] &&
                   value=$(realpath -e -- "$value") && [[ $value != / && -s $value/index.html &&
                       -f $value/index.html && ! -L $value/index.html ]]; then
                    SITE_DIR=$value
                    break
                fi
                [[ $AUTO == 0 && -z $SITE_DIR ]] || tx_die '请用 --site-dir 指定包含非空 index.html 的静态目录绝对路径。'
                printf '目录不可用，请检查绝对路径和 index.html，不能使用符号链接。\n'
            done
        elif [[ -n $SITE_DIR ]]; then
            tx_die '--site-dir 仅可配合 --site custom 使用。'
        fi
        if [[ ${MODE:-} == update ]]; then SITE_SET=1; fi
        return 0
    done
}

tx_site_manifest() {
    cat <<'FILES'
blog 945245d55ee2fc2dbc634bf11ad4aa572174f29796592c956ce1cfad978919d8 index.html
docs 8d22f0a31ff4ea6a186f9459a481a935a2f90b25d8476001038451bc805fd056 index.html
gallery 4f2b15430781292584128f405d4d4187e9e42de8d9c94e88b5c84091aa6cace8 AS11-36-5335.webp
gallery 57b96e82058d5219083842e0cb3dcb1da8c06be962f0e8d1bd197be1e783e03c AS11-37-5447.webp
gallery 33543d00960e2fb76184edf7f3f9ba06c56656a5e89c91aea271d9cc9654e323 AS11-40-5850.webp
gallery b29e5669532de0024848f39302f405d634b89470171896599661d7d58a023e8e AS11-40-5878.webp
gallery e4932720bb412e5755de86a393bfad0844a40b6c3fa7250ecd85b0fcf9a34bea AS11-40-5903.webp
gallery 3cf959999f4fd08e7e057ce927ea08a8c920e3ed8517342d461ec61161b2a38b AS11-40-5927.webp
gallery 87d428a7696b9deaf21a7cc912407be03001c0902342f0a8a16bdb996d2a03b8 AS11-40-5948.webp
gallery 5370ebbfe63aa9f2bbf138e1879d8934a72cdfcdc5f0b8b5256a3c0c3b77f9ef AS11-40-5961.webp
gallery ab1c20b39c192a678b977faca44c9edc5ddbf80451a47fb49661ee823a94f91d AS11-44-6552.webp
gallery 36f886c47be2528d55817d10997a0b0594256ba2e10a2b66058b74f506308ec1 AS11-44-6581.webp
gallery f9a5976b3f21188e7f1b1bfab6edcc5efd3524d2fb877593a56a14ea78027ad5 index.html
FILES
}

tx_custom_site() {
    local root=$1 file rel
    [[ $root != "$SITE_DIR"/* ]] || tx_die '请单独准备静态目录，不能包含安装临时目录。'
    find -P "$SITE_DIR" -mindepth 1 -print0 > "$TMP/site-files"
    while IFS= read -r -d '' file; do
        rel=${file#"$SITE_DIR"/}
        if [[ /$rel == */.* || -L $file || $rel =~ [[:cntrl:]] ]]; then
            tx_die '静态目录中不能有隐藏文件、符号链接或包含控制字符的文件名。'
        elif [[ -d $file ]]; then
            install -d -m755 -- "$root/$rel"
        elif [[ -f $file && $(stat -c %h -- "$file") == 1 &&
                ${rel,,} =~ \.(html?|css|m?js|json|webmanifest|xml|txt|ico|svg|webp|avif|jpe?g|png|gif|woff2?|ttf|otf|mp[34]|webm|ogg|pdf)$ ]]; then
            install -m644 -- "$file" "$root/$rel"
        else
            tx_die "自定义目录中存在非公开资源类型或硬链接：$rel"
        fi
    done < "$TMP/site-files"
}

tx_install_site() {
    local root=$TMP/release/www kind hash file
    local rev=1570769b2b06ce943c45294f08b5d3aa4cf2557a
    local url=https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/$rev/sites
    printf '%s\n' "$SITE" > "$TMP/release/site"
    [[ $SITE != none ]] || return 0
    install -d -m755 "$root"
    if [[ $SITE == custom ]]; then
        tx_custom_site "$root"
    else
        while read -r kind hash file; do
            [[ $kind == "$SITE" ]] || continue
            tx_download "$url/$kind/$file" "$root/$file" "$hash"
            chmod 644 "$root/$file"
        done < <(tx_site_manifest)
    fi
    [[ -s $root/index.html ]] || tx_die '网站缺少 index.html。'
}

# Piped installs read the program from stdin. Switch to the terminal only
# when an answer is actually needed. File-based automation can pipe answers.
tx_input() {
    if [[ ! -t 0 && ( ${BASH_SOURCE[0]-} == main || -z ${BASH_SOURCE[0]-} ) ]]; then
        exec </dev/tty || tx_die '无法打开终端。无人值守安装请指定 --auto --domains 面板域名 节点域名。'
    fi
}

tx_read() {
    local -a flags=(-r)
    if [[ ${3:-} == secret ]]; then flags+=(-s); fi
    IFS= read "${flags[@]}" -p "$2" "$1" || tx_die '输入已结束，操作未继续。'
    if [[ ${3:-} == secret ]]; then printf '\n'; fi
}

tx_welcome() {
    local choice state=fresh default=0
    tx_input
    printf '\n3X-UI + Caddy  ·  v%s\n\n' "$VERSION"
    if [[ -f $BACKUPS/pending ]]; then
        state=rollback
        printf '%s\n' '上次升级中断。先恢复原服务，确认正常后再升级。' '  1  恢复升级前的状态'
    elif [[ -f $BASE/pending && ! -e $BASE/access.txt ]]; then
        state=resume
        printf '%s\n' '检测到未完成的安装。继续会复用已保存的域名和配置。' '  1  继续安装'
    elif [[ -f $BASE/configured && -s $BASE/access.txt ]]; then
        state=installed
        printf '%s\n' '已安装，现有配置会保留。' \
            '  1  查看本机健康状态' '  2  预览升级与当前配置' '  3  升级或重新配置' '  4  打开管理菜单'
    else
        default=1
        printf '%s\n' '  1  快速安装   仅需两个域名，随机生成面板账号和密码' \
            '     XHTTP + TLS、Hysteria2、REALITY + Vision，博客首页，ECH 关闭' \
            '  2  自定义安装   选择协议、网站、ECH 和面板凭据' \
            '  3  从旧 VPS 迁入   先迁移，校验通过后再切换 DNS' \
            '  4  只检测系统与防火墙' '  5  导入加密迁移包'
    fi
    printf '  0  退出\n'
    while :; do
        tx_read choice "请选择 [$default]："
        case "$state:${choice:-$default}" in
            *:0) printf '已退出。\n'; exit 0 ;;
            fresh:1) AUTO=1; return ;;
            fresh:2) return ;;
            fresh:3) MODE=migrate; return ;;
            fresh:4) tx_detect; exit 0 ;;
            fresh:5) tx_read MOVE_FILE '迁移包绝对路径：'; [[ -n $MOVE_FILE ]] || tx_die '缺少文件路径。'; MODE=migrate; return ;;
            resume:1) MODE=resume; return ;;
            rollback:1) MODE=update; AUTO=1; return ;;
            installed:1) tx_manage check; exit 0 ;;
            installed:2) MODE=update; PLAN=1; AUTO=1; return ;;
            installed:3) MODE=update; return ;;
            installed:4)
                if [[ -f $BASE/install.sh ]] && grep -q '^tx_manage ()' "$BASE/install.sh"; then
                    tx_manage menu
                    exit 0
                fi
                printf '当前版本没有管理菜单，请先选择 3 升级。\n' ;;
            *) printf '请输入上方列出的编号。\n' ;;
        esac
    done
}

tx_normalize_host() {
    local value=${1,,}
    value=${value#"${value%%[![:space:]]*}"}
    value=${value%"${value##*[![:space:]]}"}
    case $value in
        http://*|https://*) value=${value#*://} ;;
    esac
    value=${value%/}
    value=${value%.}
    tx_domain "$value" || return 1
    printf '%s\n' "$value"
}

tx_ask_domains() {
    local raw
    printf '%s\n' '请先把两个不同域名解析到本机。使用 Cloudflare 时，首次安装请选「仅 DNS」。' \
        '面板域名用于登录。节点域名用于订阅和网站。没有可用 IPv6 时请移除 AAAA 记录。'
    while :; do
        tx_read raw '面板域名（例如 panel.example.com）：'
        if PANEL_HOST=$(tx_normalize_host "$raw"); then break; fi
        printf '面板域名无效，请去掉端口、路径或查询参数。\n'
    done
    while :; do
        tx_read raw '节点域名（例如 node.example.com）：'
        if ! NODE=$(tx_normalize_host "$raw"); then
            printf '节点域名无效，请输入域名，不要填写 IP 或访问路径。\n'
        elif [[ $NODE == "$PANEL_HOST" ]]; then
            printf '节点域名不能与面板域名相同，请只重填节点域名。\n'
        else break; fi
    done
}

tx_protocol_prompt() {
    local default=$1 k mark port
    printf '\n协议选择  ·  * 表示回车采用的选项\n'
    for k in {1..9}; do
        mark=' '
        if [[ " ${default//,/ } " == *" $k "* ]]; then mark='*'; fi
        case $k in
            2|3) port="UDP ${PORT[k]}" ;;
            8) port="TCP + UDP ${PORT[k]}" ;;
            9) port="TCP ${PORT[k]}" ;;
            *) port='TCP 443' ;;
        esac
        printf '  %s %d  %-22s %s\n' "$mark" "$k" "${LABEL[k]}" "$port"
    done
    if [[ ${MODE:-} == update ]]; then
        printf '请选择最终要启用的全部协议。未选中的原入站会停用，数据仍保留。\n'
    fi
    while :; do
        tx_read SELECTION "输入编号（例如 1,2,9，all 全选）[$default]："
        SELECTION=${SELECTION:-$default}
        if (tx_select "$SELECTION"); then
            if ((ECH_SET && ECH)) && [[ ! $SELECTION =~ [14567] && $SELECTION != all ]]; then
                printf '已指定 --ech，请至少选择一个支持的协议（1、4、5、6、7）。\n'
                continue
            fi
            return 0
        fi
    done
}

tx_credentials() {
    local confirm
    LOGIN='' PASS=''
    (( ! AUTO )) || return 0
    printf '\n面板凭据  ·  两项均可直接回车随机生成。密码输入时不会显示。\n'
    while :; do
        tx_read LOGIN '账号（3–32 位字母、数字、下划线或短横线）：'
        [[ -z $LOGIN || $LOGIN =~ ^[a-zA-Z0-9_-]{3,32}$ ]] && break
        printf '账号格式无效，请重新输入或直接回车。\n'
    done
    while :; do
        tx_read PASS '密码（12–72 字节）：' secret
        [[ -n $PASS ]] || break
        if [[ ${#PASS} -lt 12 || ${#PASS} -gt 72 || $PASS == ' '* || $PASS == *' ' || $PASS =~ [[:cntrl:]] ]]; then
            printf '密码需 12–72 字节，不能含控制字符或首尾空格。\n'
            continue
        fi
        tx_read confirm '再次输入密码：' secret
        [[ $confirm == "$PASS" ]] && break
        printf '两次密码不同，请重新设置密码。\n'
    done
}

tx_summary() {
    local k title
    case $SITE in
        blog) title='山邮 · 轻量博客' ;;
        gallery) title='远地点 · 影像画廊' ;;
        docs) title='色纸 · CSS 手册' ;;
        custom) title=自定义静态网站 ;;
        none) title='关闭，首页返回 404' ;;
    esac
    printf '\n── 安装清单 ──\n'
    printf '面板  %s\n节点  %s\n网站  %s (%s)\n' "$PANEL_HOST" "$NODE" "$title" "$SITE"
    if [[ $SITE == custom ]]; then printf '公开目录  %s\n' "$SITE_DIR"; fi
    if ((ECH)); then printf 'ECH   开启（实验功能），外层域名 %s，需兼容客户端并定期刷新订阅\n' "$PANEL_HOST"
    else printf 'ECH   关闭\n'; fi
    for k in "${KEYS[@]}"; do printf '  + %s\n' "${LABEL[k]}"; done
    tx_ports
    printf '请在云安全组和本机防火墙放行以上端口，保留 SSH。脚本不会修改防火墙。\n'
    if [[ $MODE != plan ]]; then
        printf '面板账号 %s，密码 %s。安装完成后请保存凭据。\n' \
            "$(if [[ -n $LOGIN ]]; then echo 已设置; else echo 随机生成; fi)" \
            "$(if [[ -n $PASS ]]; then echo 已设置; else echo 随机生成; fi)"
    fi
}

tx_questions() {
    local answer have_domains=$PANEL_HOST preset=$SELECTION fixed_site=$SITE fixed_dir=$SITE_DIR fixed_ech=$ECH
    if [[ -z $PANEL_HOST || $AUTO == 0 ]]; then tx_input; fi
    if [[ -n $PANEL_HOST ]]; then
        PANEL_HOST=$(tx_normalize_host "$PANEL_HOST") || tx_die '面板域名无效。'
        NODE=$(tx_normalize_host "$NODE") || tx_die '节点域名无效。'
        [[ $NODE != "$PANEL_HOST" ]] || tx_die '两个域名必须不同。'
    fi
    while :; do
        if [[ -z $have_domains ]]; then tx_ask_domains; fi
        SELECTION=$preset SITE=$fixed_site SITE_DIR=$fixed_dir ECH=$fixed_ech
        if [[ -z $SELECTION && $AUTO == 0 ]]; then tx_protocol_prompt "$DEFAULT_PROTOCOLS"; fi
        tx_select "$SELECTION"
        tx_ech_choice
        tx_site_choice
        if [[ $MODE != plan ]]; then tx_credentials; fi
        tx_summary
        if [[ $MODE == plan ]]; then
            printf '仅预览。未安装依赖、检查 DNS 或启动服务。\n'
            return 0
        fi
        if ((AUTO)); then return 0; fi
        while :; do
            tx_read answer '开始安装？[Y] 继续 / [r] 重新填写 / [n] 取消：'
            case ${answer,,} in
                y|yes|'') return 0 ;;
                r) break ;;
                n|no) printf '已取消，尚未安装依赖或创建服务。\n'; exit 0 ;;
                *) printf '请输入 y、r 或 n。\n' ;;
            esac
        done
    done
}

# Read release metadata as data. ID_LIKE alone does not prove compatibility.
tx_platform() {
    local etc=$1 file key value id='' ver='' name='' os
    file=$etc/os-release
    [[ -r $file ]] || file=$etc/../usr/lib/os-release
    [[ -r $file ]] || tx_die '找不到 os-release。'
    while IFS='=' read -r key value || [[ -n $key ]]; do
        value=${value#\"}; value=${value%\"}
        value=${value#\'}; value=${value%\'}
        case $key in
            ID) id=${value,,} ;;
            VERSION_ID) ver=$value ;;
            NAME) name=$value ;;
        esac
    done < "$file"
    [[ $ver =~ ^[a-zA-Z0-9._-]*$ ]] || tx_die '系统版本格式异常。'
    case $id in
        debian|ubuntu|armbian)
            os=$id
            if [[ $id != armbian && -f $etc/armbian-release ]]; then os="Armbian ($id)"; fi
            FAMILY=apt ;;
        rocky|almalinux|centos|centos-stream)
            if [[ $id == centos && $name != 'CentOS Stream'* ]]; then tx_die '仅支持 CentOS Stream 9 或 10。'; fi
            [[ ${ver%%.*} == 9 || ${ver%%.*} == 10 ]] || tx_die '仅支持 Rocky、AlmaLinux、CentOS Stream 的 9 或 10 系。'
            os=$id
            if [[ $id == centos ]]; then os='CentOS Stream'; fi
            FAMILY=rpm ;;
        fedora)
            [[ ! -e $etc/../run/ostree-booted ]] || tx_die '暂不支持不可变的 Fedora Atomic 系统。'
            os=Fedora FAMILY=rpm ;;
        arch|archarm) os='Arch Linux' FAMILY=arch ;;
        *) tx_die '不支持此发行版，请查看 README 中的系统列表。' ;;
    esac
    PLATFORM="$os${ver:+ $ver}"
}

tx_manager() {
    local tool
    local -a choices
    case $FAMILY in
        apt) choices=(apt-get) ;;
        rpm) choices=(dnf dnf5 yum) ;;
        arch) choices=(pacman) ;;
        *) tx_die '无法确定软件包类型。' ;;
    esac
    for tool in "${choices[@]}"; do
        if command -v "$tool" >/dev/null; then PM=$tool; return 0; fi
    done
    tx_die "$PLATFORM 缺少适用的包管理器（${choices[*]}）。"
}

tx_machine() {
    local machine=$1
    case $machine in
        x86_64) ARCH=amd64 ;;
        aarch64|arm64) ARCH=arm64 ;;
        *) tx_die '仅支持 x86_64 / aarch64，请使用 64 位系统。' ;;
    esac
    if command -v getconf >/dev/null && [[ $(getconf LONG_BIT) == 32 ]]; then
        tx_die '检测到 32 位用户空间，请使用完整的 64 位系统。'
    fi
}

tx_probe() {
    if command -v timeout >/dev/null; then timeout 5 "$@"; else "$@"; fi
}

tx_firewall() {
    local output cmd service unknown=0 checked=0
    local -a active=() inactive=()
    if command -v firewall-cmd >/dev/null; then
        if output=$(tx_probe firewall-cmd --state 2>&1) && [[ $output == running ]]; then
            active+=(firewalld)
        elif [[ $output == 'not running' ]]; then
            inactive+=(firewalld)
            checked=1
        elif [[ -d /run/systemd/system ]] && tx_probe systemctl is-active --quiet firewalld 2>/dev/null; then
            active+=(firewalld)
        else
            unknown=1
        fi
    fi
    if command -v ufw >/dev/null; then
        if output=$(tx_probe ufw status 2>/dev/null); then
            case $output in
                'Status: active'*) active+=(UFW) ;;
                'Status: inactive'*) inactive+=(UFW); checked=1 ;;
                *) unknown=1 ;;
            esac
        else
            unknown=1
        fi
    fi
    # Do not report the backend of UFW/firewalld as a second manager.
    if (( ! ${#active[@]} )); then
        if command -v nft >/dev/null; then
            if output=$(tx_probe nft list ruleset 2>/dev/null); then
                checked=1
                if [[ $output =~ hook[[:space:]]+(input|ingress)[[:space:]] ]]; then active+=(nftables); fi
            else
                unknown=1
            fi
        fi
        if (( ! ${#active[@]} )); then
            for cmd in iptables-save ip6tables-save; do
                command -v "$cmd" >/dev/null || continue
                if output=$(tx_probe "$cmd" 2>/dev/null); then
                    checked=1
                    if [[ $output == *':INPUT DROP '* || $output == *'-A INPUT '* ]]; then active+=("${cmd%-save}"); fi
                else
                    unknown=1
                fi
            done
        fi
    fi
    if (( ! ${#active[@]} )) && [[ -d /run/systemd/system ]]; then
        for service in firewalld nftables iptables ip6tables; do
            if tx_probe systemctl is-active --quiet "$service" 2>/dev/null; then active+=("$service.service"); fi
        done
    fi
    if ((${#inactive[@]})); then printf '未运行的防火墙管理器：%s\n' "${inactive[*]}"; fi
    if ((${#active[@]})); then
        printf '防火墙检测：%s\n' "${active[*]}"
    elif ((unknown || !checked)); then
        printf '防火墙检测：无法确认（工具缺失、查询失败或权限不足）。\n'
    else
        printf '防火墙检测：未在可查询的配置中发现活动入站规则。\n'
    fi
    printf '仅检测，不更改规则。请核对主机防火墙和云安全组，保留 SSH 端口。\n'
}

tx_detect() {
    tx_platform /etc
    tx_machine "$(uname -m)"
    tx_manager
    printf '系统 %s · 架构 %s · 包管理器 %s\n' "$PLATFORM" "$ARCH" "$PM"
    if [[ -d /run/systemd/system ]]; then printf 'systemd 正在运行。\n'; else printf '未发现运行中的 systemd，无法部署服务。\n'; fi
    if [[ -r /sys/fs/selinux/enforce && $(</sys/fs/selinux/enforce) == 1 ]]; then
        printf 'SELinux 强制模式已启用，将保留现有策略。\n'
    fi
    tx_firewall
}

tx_install_deps() (
    umask 022
    case $PM in
        apt-get)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update </dev/null
            apt-get install -y --no-install-recommends "$@" </dev/null ;;
        dnf|dnf5|yum)
            "$PM" -y --setopt=install_weak_deps=False install "$@" </dev/null ;;
        pacman)
            # Never refresh the sync DB alone or upgrade the entire host implicitly.
            pacman -S --needed --noconfirm "$@" </dev/null ||
                tx_die 'Pacman 安装失败。请检查镜像和签名，必要时完成 pacman -Syu 后重试。' ;;
        *) tx_die '未知的包管理器。' ;;
    esac
)

tx_trust_store() {
    local path
    for path in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/cert.pem; do
        if [[ -s $path ]]; then return 0; fi
    done
    return 1
}

tx_deps() {
    local cmd pkg
    local -a missing=()
    local -A packages=(
        [curl]=curl [openssl]=openssl [jq]=jq [tar]=tar [gzip]=gzip [awk]=gawk
        [find]=findutils [xargs]=findutils [diff]=diffutils [cmp]=diffutils [grep]=grep [sed]=sed
        [flock]=util-linux [runuser]=util-linux [nologin]=util-linux
    )
    case $FAMILY in
        apt) packages+=([sqlite3]=sqlite3 [htpasswd]=apache2-utils [ss]=iproute2 [ip]=iproute2 [useradd]=passwd [getent]=libc-bin [nologin]=login) ;;
        rpm) packages+=([sqlite3]=sqlite [htpasswd]=httpd-tools [ss]=iproute [ip]=iproute [useradd]=shadow-utils [getent]=glibc-common) ;;
        arch) packages+=([sqlite3]=sqlite [htpasswd]=apache [ss]=iproute2 [ip]=iproute2 [useradd]=shadow [getent]=glibc) ;;
    esac
    for cmd in df du readlink base64 chmod chown cp cut date head id install ln mktemp mv od realpath rm sha256sum sort stat tail timeout tr uname wc; do
        packages[$cmd]=coreutils
    done
    if ! tx_trust_store; then missing+=(ca-certificates); fi
    for cmd in "${!packages[@]}"; do
        command -v "$cmd" >/dev/null && continue
        pkg=${packages[$cmd]}
        if [[ " ${missing[*]} " != *" $pkg "* ]]; then missing+=("$pkg"); fi
    done
    if ((${#missing[@]})); then
        if ((PLAN)); then tx_die "预检缺少依赖，请先安装 ${missing[*]}"; fi
        printf '自动安装依赖：%s\n' "${missing[*]}"
        tx_install_deps "${missing[@]}"
        hash -r
    fi
    for cmd in "${!packages[@]}"; do command -v "$cmd" >/dev/null || tx_die "仍缺少命令 $cmd（${packages[$cmd]}）。"; done
    tx_trust_store || tx_die '没有找到系统 CA 证书。'
    [[ $(sqlite3 :memory: "SELECT json_valid('{}');") == 1 ]] || tx_die 'SQLite 缺少 JSON 支持。'
}

tx_check_clean() {
    local p name state
    [[ ! -e $BACKUPS/pending ]] || tx_die '有未完成的升级，请先运行 --update 恢复原服务。'
    [[ ! -f $BASE/pending ]] || tx_die '安装中断，请用 sudo bash /opt/3x-caddy/install.sh --resume 继续。'
    if [[ -f $BASE/configured && -s $BASE/access.txt ]]; then
        tx_die '已安装，不会覆盖现有数据。请用 sudo 3x 管理，升级请用 --update --auto。迁移命令应在空白新机执行。'
    fi
    for p in "$BASE" "$STATE" /etc/x-ui /usr/local/x-ui; do
        [[ ! -e $p && ! -L $p ]] || tx_die "已存在 $p，不会覆盖已有安装。"
    done
    for name in "$PANEL" "$EDGE"; do
        if command -v getent >/dev/null && { getent passwd "$name" >/dev/null || getent group "$name" >/dev/null; }; then
            tx_die "已有同名账号或组 $name"
        fi
    done
    for name in tx-cert.timer tx-cert.service tx-panel.service tx-caddy.service x-ui.service caddy.service; do
        state=$(systemctl show --property=LoadState --value "$name" || :)
        [[ $state == not-found && ! -L $UNITS/$name ]] || tx_die "已存在服务或无法检查 $name"
    done
}

tx_resolve() {
    timeout 6 getent ahosts "$1" | awk 'NF {print $1}' | sort -u
}

tx_public_dns() {
    local type result
    for type in A AAAA; do
        result=$(curl -qfsS --noproxy '*' --resolve cloudflare-dns.com:443:1.1.1.1 \
            --connect-timeout 3 --max-time 5 -H 'accept: application/dns-json' \
            "https://cloudflare-dns.com/dns-query?name=$1&type=$type") || return 1
        jq -r 'if .Status!=0 or .TC==true then error("DNS response unavailable")
               else .Answer[]? | select(.type==1 or .type==28) | .data end' <<< "$result" || return 1
    done
}

tx_local_ips() {
    ip -j address show scope global | jq -r '.[].addr_info[]? | .local' | sort -u
}

tx_dns_pair() {
    local a=$1 b=$2
    [[ -n $a && -n $b ]] || return 1
    if grep -Eiq '^(0\.|127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.|198\.1[89]\.|::1?$|fe[89ab][0-9a-f]:|f[cd][a-f0-9]{2}:)' <<< "$a"$'\n'"$b"; then
        return 1
    fi
    [[ -n $(comm -12 <(sort -u <<< "$a") <(sort -u <<< "$b")) ]]
}

tx_dns_check() {
    local a b pa pb ips n addr valid
    for ((n=1; n<=DNS_MAX; n++)); do
        a=$(tx_resolve "$PANEL_HOST") || a=''
        b=$(tx_resolve "$NODE") || b=''
        printf 'DNS [%d/%d] %s → %s，%s → %s\n' "$n" "$DNS_MAX" "$PANEL_HOST" \
            "${a:-未解析}" "$NODE" "${b:-未解析}"
        if tx_dns_pair "$a" "$b"; then
            if ips=$(tx_local_ips 2>/dev/null) && [[ -n $ips ]]; then
                while IFS= read -r addr; do
                    if ! grep -Fxq -- "$addr" <<< "$ips"; then
                        printf '提示：解析结果 %s 未出现在本机网卡上。若未使用 NAT，请核对 A / AAAA 记录和 CDN 状态。\n' "$addr"
                        break
                    fi
                done <<< "$a"$'\n'"$b"
            fi
            return 0
        fi
        if ((n>=3)); then
            printf '连续解析异常，用 Cloudflare 公共 DNS 复核两个域名（不修改系统 DNS）…\n'
            if pa=$(tx_public_dns "$PANEL_HOST" 2>/dev/null) &&
               pb=$(tx_public_dns "$NODE" 2>/dev/null) &&
               tx_dns_pair "$pa" "$pb" && ips=$(tx_local_ips); then
                valid=1
                while IFS= read -r addr; do
                    grep -Fxq -- "$addr" <<< "$ips" || valid=0
                done <<< "$pa"$'\n'"$pb"
                if ((valid)); then
                    printf '公共 DNS 确认两条记录均指向本机。系统缓存尚未更新，继续安装。\n'
                    return 0
                fi
            fi
        fi
        if ((n<DNS_MAX)); then
            printf '%d 秒后重试…\n' "$DNS_DELAY"
            sleep "$DNS_DELAY"
        fi
    done
    printf 'DNS 仍未通过。请检查 A / AAAA 记录、灰云设置及 DNS 缓存。\n' >&2
    return 1
}

tx_preflight() {
    local reply
    tx_free_ports
    until tx_dns_check; do
        (( ! AUTO )) || tx_die '修正 DNS 后重新运行安装命令。'
        while :; do
            tx_read reply 'DNS 检查未通过，1 重新检测 / 2 修改域名 / 0 退出 [0]：'
            case ${reply:-0} in
                1) break ;;
                2) tx_ask_domains; tx_summary; break ;;
                0) printf '已退出，未创建服务。\n'; exit 0 ;;
                *) printf '请输入 0、1 或 2。\n' ;;
            esac
        done
    done
}

tx_free_ports() {
    local p rows
    local -a busy=()
    for p in "${TCP[@]}" "${LOCAL_PORTS[@]}" 11111; do
        rows=$(ss -H -lnt "sport = :$p") || tx_die '无法查询 TCP 监听端口。'
        if [[ -n $rows ]]; then busy+=("TCP $p"); fi
    done
    for p in "${UDP[@]}"; do
        rows=$(ss -H -lnu "sport = :$p") || tx_die '无法查询 UDP 监听端口。'
        if [[ -n $rows ]]; then busy+=("UDP $p"); fi
    done
    if ((${#busy[@]})); then
        printf '端口已被占用\n' >&2
        printf '  %s\n' "${busy[@]}" >&2
        tx_die '请用 sudo ss -lntup 核对进程，释放冲突端口或调整协议后重试。未停止现有服务。'
    fi
}

tx_download() {
    local url=$1 output=$2 sha=$3
    printf '下载并校验 %s\n' "${url##*/}"
    tx_fetch "$url" "$output"
    printf '%s  %s\n' "$sha" "$output" | sha256sum -c - || tx_die '发布包摘要不匹配。'
}

tx_packages() {
    local arch xhash chash p key
    tx_machine "$(uname -m)"
    arch=$ARCH
    case $arch in
        amd64)
            xhash=1ec662ba9339c97e827e8f6ddf6f3487421203dc95151bb587f68399416bafd2
            chash=5b8cb7faf8726a2028ad96a66e54e6e81e8f361bc6175e5d22bbd997cc5177fb ;;
        arm64)
            xhash=0c86dbb958849a92f0c80203267b74055cb1783066fba5570784ab30b82d10c3
            chash=5e377cff994fc9362a6fcf695c53f226cfca3a3ef85bd3a3687cf252d6310165 ;;
    esac
    key="$XUI $CADDY $arch $xhash $chash"
    if [[ ${MODE:-} == update ]] && tx_reuse "$key"; then
        REUSE=1
        mkdir "$TMP/release"
        printf '3X-UI、Xray、数据文件及 Caddy 摘要匹配，跳过下载。\n'
        return 0
    fi
    if [[ -d $TMP/incoming/app/payload ]]; then
        (cd "$TMP/incoming/app/payload" && printf '%s  ui.tgz\n%s  caddy.tgz\n' "$xhash" "$chash" | sha256sum -c -) ||
            tx_die '组件摘要或 CPU 架构不匹配，跨架构请使用 --data-only。'
        [[ ${1:-} != verify ]] || return 0
        mv "$TMP/incoming/app/payload/"{ui,caddy}.tgz "$TMP/"
    else
        tx_download "https://github.com/MHSanaei/3x-ui/releases/download/v$XUI/x-ui-linux-$arch.tar.gz" "$TMP/ui.tgz" "$xhash"
        tx_download "https://github.com/caddyserver/caddy/releases/download/v$CADDY/caddy_${CADDY}_linux_${arch}.tar.gz" "$TMP/caddy.tgz" "$chash"
    fi
    [[ ${1:-} != export ]] || return 0
    mkdir "$TMP/release"
    tar -xzf "$TMP/ui.tgz" -C "$TMP" --no-same-owner x-ui/x-ui "x-ui/bin/xray-linux-$arch" \
        x-ui/bin/{geoip,geosite}{,_IR,_RU}.dat
    tar -xzf "$TMP/caddy.tgz" -C "$TMP" --no-same-owner caddy
    install -m755 "$TMP/caddy" "$TMP/x-ui/x-ui" "$TMP/x-ui/bin/xray-linux-$arch" "$TMP/release/"
    for p in "$TMP"/x-ui/bin/*.dat; do install -m644 "$p" "$TMP/release/"; done
    (cd "$TMP/release"; printf '%s\n' "$key"; sha256sum x-ui xray-linux-* caddy ./*.dat) > "$TMP/release/components"
}

tx_caddyfile() {
    local k path upstream
    printf '{\n'
    if ((ECH)); then printf '    ech %s\n' "$PANEL_HOST"; fi
    cat <<'GLOBAL'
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
        [[ $k == [14567] ]] || continue
        path=/${ROUTE[k]}
        upstream=$LOOP:${PORT[k]}
        case ${NET[k]} in
            xhttp|grpc) printf '    handle %s/* {\n        reverse_proxy h2c://%s {\n            flush_interval -1\n        }\n    }\n' "$path" "$upstream" ;;
            ws) printf '    handle %s {\n        reverse_proxy %s\n    }\n' "$path" "$upstream" ;;
        esac
    done
    if [[ $SITE == none ]]; then
        printf '    handle {\n        respond 404\n    }\n}\n'
    else
        cat <<STATIC
    handle {
        root * "$BASE/www"
        encode zstd gzip
        header X-Content-Type-Options nosniff
        header Referrer-Policy no-referrer
        file_server
    }
}
STATIC
    fi
}


tx_reality_keys() {
    local -a xray=("$BASE"/xray-linux-*)
    ((${#xray[@]} == 1)) || return 1
    "${xray[0]}" x25519
}

tx_inbound() {
    local k=$1 bind=${2:-} pass=''
    if [[ $k == 8 ]]; then pass=$(tx_random 16); fi
    # Keep the private key off argv. The pinned Xray emits PrivateKey and Password (PublicKey).
    if [[ $k == 9 ]]; then
        pass=$(tx_reality_keys) || tx_die '生成 REALITY 密钥失败。'
        pass+=$'\n'$(tx_random 8)
    fi
    printf '%s\n' "$pass" | jq -Rcn --arg k "$k" --arg title "${LABEL[k]}" \
        --arg proto "${PROTO[k]}" --arg net "${NET[k]}" --argjson port "${PORT[k]}" \
        --arg bind "$bind" --arg node "$NODE" --arg path "${ROUTE[k]-}" --arg tls "$TLS" --arg target "$REALITY_TARGET" '
      input as $pass |
      {enable:true,expiryTime:0,total:0,remark:$title,protocol:$proto,port:$port,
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
        elif $k=="9" then
          ($pass | sub("^PrivateKey: *";"")) as $priv |
          (input | sub("^Password \\(PublicKey\\): *";"")) as $pub |
          (last(inputs)) as $sid |
          if ([$priv,$pub] | all(test("^[A-Za-z0-9_-]{43}$"))) and ($sid|test("^[a-f0-9]{16}$")) then
            .streamSettings += {security:"reality",tcpSettings:{header:{type:"none"}},
              realitySettings:{show:false,target:$target,xver:0,serverNames:[$node],
                privateKey:$priv,shortIds:[$sid],settings:{publicKey:$pub,fingerprint:"chrome",spiderX:"/"}}}
          else error("Invalid REALITY key material") end
        else .settings += {method:"chacha20-ietf-poly1305",network:"tcp,udp",password:$pass} end'
}

tx_host() {
    local k=$1 id=$2
    jq -cn --arg title "${LABEL[k]}" --arg name "$NODE" --argjson id "$id" \
        --argjson port "${PORT[k]}" --arg net "${NET[k]}" --arg ech "$ECH_LIST" '
        {inboundIds:[$id],hosts:[$name],remark:$title,port:$port,security:"same"}
        | if ($net=="ws" or $net=="xhttp" or $net=="grpc") then
            . + {security:"tls",sni:$name,hostHeader:$name,port:443,
                 alpn:[(if $net=="ws" then "http/1.1" else "h2" end)]}
          else . end
        | if .security=="tls" and $ech!="" then .echConfigList=$ech else . end'
}

tx_client() {
    local uuid auth password email flow=''
    # 3X-UI filters the shared client's flow per inbound. Only #9 supports Vision.
    if [[ " ${KEYS[*]} " == *' 9 '* ]]; then flow=xtls-rprx-vision; fi
    uuid=$(cat /proc/sys/kernel/random/uuid)
    auth=$(tx_random 18)
    password=$(tx_random 18)
    email=user-$(tx_random 5)
    printf '%s\n' "$uuid" "$auth" "$password" "$email" "$SUB_ID" |
        jq -Rcn --argjson ids "$1" --arg flow "$flow" '
        [inputs] as $v | {inboundIds:$ids,client:{id:$v[0],auth:$v[1],password:$v[2],
        email:$v[3],subId:$v[4],enable:true,security:"auto",method:"chacha20-ietf-poly1305",flow:$flow}}'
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
    local bind=$1 k id ids='' host_id
    ECH_IDS=''
    tx_login
    for k in "${KEYS[@]}"; do
        printf '创建 %s\n' "${LABEL[k]}"
        tx_inbound "$k" "$bind" | tx_api panel/api/inbounds/add
        id=$(jq -er '.obj.id | select(type=="number" and .>0)' "$TMP/response")
        ids+="${ids:+,}$id"
        tx_host "$k" "$id" | tx_api panel/api/hosts/add
        if ((ECH)) && [[ $k == [14567] ]]; then
            host_id=$(jq -er '.obj[0].id | select(type=="number" and .>0)' "$TMP/response")
            ECH_IDS+="${ECH_IDS:+,}$host_id"
        fi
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
    local user home shell
    shell=$(command -v nologin)
    [[ $shell == /* && -x $shell ]] || tx_die '找不到 nologin。'
    install -d -m755 "$STATE" "$TLS"
    for user in "$EDGE" "$PANEL"; do
        home=$STATE/$user
        if ! getent passwd "$user" >/dev/null; then
            useradd --system --user-group --no-create-home --home-dir "$home" --shell "$shell" "$user"
        fi
        [[ $(id -u "$user") != 0 && $(getent passwd "$user" | cut -d: -f6) == "$home" &&
           $(getent passwd "$user" | cut -d: -f7) -ef $shell ]] ||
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
OnActiveSec=3min
OnUnitActiveSec=1h
RandomizedDelaySec=2min

[Install]
WantedBy=timers.target
TIMER
    if systemctl is-failed --quiet tx-cert.service; then
        systemctl reset-failed tx-cert.service
    fi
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


# Caddy stores one ECHConfig per key. Xray expects a length-prefixed
# ECHConfigList. Read only the current public config as the Caddy user.
tx_as() {
    local user=$1
    shift
    runuser -u "$user" -- "$@"
}

tx_ech_read() {
    local root=$1 size header
    tx_as "$EDGE" /bin/bash -c '
        set -eu
        for file in "$1"/*/config.bin; do
            [[ -f $file && ! -L $file ]] || continue
            jq -e "(.replaced == null) and (.created != null)" "${file%/*}/meta.json" >/dev/null || continue
            grep -aqF -- "$2" "$file" || continue
            head -c 4097 "$file"
            exit 0
        done
        exit 1
    ' bash "$root" "$PANEL_HOST" > "$TMP/ech.bin" || tx_die '无法读取 Caddy 的 ECH 公开配置。'
    size=$(wc -c < "$TMP/ech.bin")
    header=$(od -An -N4 -tx1 "$TMP/ech.bin" | tr -d '[:space:]')
    ((size>40 && size<=4096)) && [[ $header == "fe0d$(printf '%04x' "$((size-4))")" ]] ||
        tx_die 'ECH 配置格式错误，请检查 Caddy 版本。'
    ECH_LIST=$({ printf '%b' "$(printf '\\x%02x\\x%02x' "$((size/256))" "$((size%256))")"; cat "$TMP/ech.bin"; } | base64 -w0)
}

tx_ech_refresh() {
    local db=$1 ids=$2 old=$3 new=$4 count
    [[ $ids =~ ^[0-9]+(,[0-9]+)*$ && $old =~ ^[A-Za-z0-9+/]+=*$ && $new =~ ^[A-Za-z0-9+/]+=*$ ]] ||
        tx_die 'ECH 同步参数无效。'
    tx_domain "$NODE" || tx_die 'ECH 节点域名无效。'
    [[ $old != "$new" ]] || return 0
    # Restrict rotation to our own host rows. Never overwrite a manual edit.
    count=$(tx_as "$PANEL" sqlite3 -bail "$db" <<SQL
.timeout 5000
BEGIN IMMEDIATE;
UPDATE hosts SET ech_config_list='$new'
 WHERE id IN ($ids) AND address='$NODE' AND port=443 AND ech_config_list='$old';
SELECT count(*) FROM hosts WHERE id IN ($ids) AND address='$NODE' AND port=443 AND ech_config_list='$new';
COMMIT;
SQL
    )
    local -a expected
    IFS=, read -ra expected <<< "$ids"
    [[ $count == "${#expected[@]}" ]] || tx_die '未找到可更新的 ECH 主机记录，请检查面板中的手动改动。'
}

tx_renew() {
    local job ids old
    if [[ -f $BASE/uses-node-cert ]]; then tx_sync renew; fi
    [[ -f $BASE/ech-state ]] || return 0
    IFS=' ' read -r PANEL_HOST job ids old < "$BASE/ech-state"
    tx_domain "$PANEL_HOST" || tx_die 'ECH 外层域名记录损坏。'
    [[ $job =~ ^setup-[0-9a-f]{12}$ ]] || tx_die 'ECH 数据库目录无效。'
    tx_ech_read "$STATE/$EDGE/caddy/ech/configs"
    if [[ $old != "$ECH_LIST" ]]; then
        tx_ech_refresh "$STATE/$PANEL/$job/x-ui.db" "$ids" "$old" "$ECH_LIST"
        systemctl try-restart "$PANEL"
        tx_refresh_links
        printf '%s %s %s %s\n' "$PANEL_HOST" "$job" "$ids" "$ECH_LIST" > "$BASE/ech-state.new"
        mv -f "$BASE/ech-state.new" "$BASE/ech-state"
    fi
}

# In-place update. The database, not the password snapshot, is authoritative.
tx_db() {
    local -a args=()
    if ((PLAN)); then args+=(-readonly); fi
    printf '%s\n' '.timeout 5000' "$1" | tx_as "$PANEL" sqlite3 -batch -bail "${args[@]}" "$DB"
}

tx_inventory() {
    local first fourth job rows k id enabled proto port route host
    [[ -d $BASE && ! -L $BASE && -f $BASE/configured && ! -e $BASE/pending &&
       -s $BASE/access.txt && -s $BASE/Caddyfile && -s $BASE/node ]] ||
        tx_die '未找到已完成的脚本安装。中断的首次安装请使用 --resume。'
    job=$(sed -n 's/^Environment=XUI_DB_FOLDER=//p' "$UNITS/$PANEL.service")
    JOB=${job##*/}
    [[ $JOB =~ ^setup-[a-f0-9]{12}$ && $job == "$STATE/$PANEL/$JOB" && -s $job/x-ui.db ]] ||
        tx_die '无法确认面板数据库目录。'
    DB=$job/x-ui.db
    read -r NODE < "$BASE/node"
    first=$(head -n 1 "$BASE/access.txt")
    fourth=$(sed -n '4p' "$BASE/access.txt")
    [[ $first =~ ^面板\ https://([^/]+)/([a-f0-9]{24})/$ ]] || tx_die '面板地址记录异常。'
    PANEL_HOST=${BASH_REMATCH[1]} ADMIN_PATH=${BASH_REMATCH[2]}
    tx_domain "$PANEL_HOST" && tx_domain "$NODE" || tx_die '已安装域名无效。'
    [[ $fourth =~ ^订阅\ https://([^/]+)/([a-f0-9]{24})/([a-f0-9]{32})$ ]] ||
        tx_die '无法识别原订阅记录。'
    [[ ${BASH_REMATCH[1]} == "$NODE" ]] || tx_die '订阅域名与节点域名不同。'
    SUB_PATH=${BASH_REMATCH[2]} SUB_ID=${BASH_REMATCH[3]}
    [[ $(tx_db "SELECT count(*) FROM settings WHERE
        (key='webBasePath' AND value='/$ADMIN_PATH/') OR (key='subPath' AND value='/$SUB_PATH/');") == 2 ]] ||
        tx_die '面板或订阅路径已经手动更改，请核对 access.txt。'
    CLIENT_ID=$(tx_db "SELECT id FROM clients WHERE sub_id='$SUB_ID';")
    [[ $CLIENT_ID =~ ^[1-9][0-9]*$ ]] || tx_die '找不到初始订阅对应的唯一客户。'
    CURRENT_SITE=none
    if [[ -f $BASE/site ]]; then read -r CURRENT_SITE < "$BASE/site"; fi
    [[ $CURRENT_SITE =~ ^(none|blog|gallery|docs|custom)$ ]] || tx_die '网站记录异常。'
    CURRENT_ECH=0
    if [[ -s $BASE/ech-state ]]; then CURRENT_ECH=1; fi
    OLD_KEYS=() IN_ID=() HOST_ID=() ROUTE=()
    # Match only installer tags attached to the original subscription.
    rows=$(tx_db "SELECT substr(i.tag,4),i.id,i.enable,i.protocol,i.port,
        CASE WHEN json_valid(i.stream_settings) THEN coalesce(
            json_extract(i.stream_settings,'$.xhttpSettings.path'),
            json_extract(i.stream_settings,'$.wsSettings.path'),
            json_extract(i.stream_settings,'$.grpcSettings.serviceName'),'') ELSE '' END,
        (SELECT group_concat(h.id) FROM hosts h WHERE h.inbound_id=i.id AND h.address='$NODE'
            AND h.port=CASE WHEN i.tag IN ('in-1','in-4','in-5','in-6','in-7') THEN 443 ELSE i.port END)
        FROM inbounds i JOIN client_inbounds ci ON ci.inbound_id=i.id
        WHERE ci.client_id=$CLIENT_ID AND i.tag GLOB 'in-[1-9]' ORDER BY i.id;")
    while IFS='|' read -r k id enabled proto port route host; do
        [[ $k =~ ^[1-9]$ && $id =~ ^[1-9][0-9]*$ && $enabled =~ ^[01]$ &&
           $port =~ ^[1-9][0-9]{0,4}$ && $host =~ ^[1-9][0-9]*$ ]] ||
            tx_die '无法唯一识别脚本管理的入站及外部地址。'
        [[ $proto == "${PROTO[k]}" && -z ${IN_ID[k]-} ]] || tx_die '原入站与协议编号不匹配。'
        IN_ID[k]=$id HOST_ID[k]=$host PORT[k]=$port
        if [[ $k == [14567] ]]; then
            route=${route#/}; route=${route%/}
            [[ $route =~ ^[A-Za-z0-9_-]{1,128}$ ]] || tx_die '无法安全复用现有传输路径。'
            ROUTE[k]=$route
        fi
        if ((enabled)); then OLD_KEYS+=("$k"); fi
    done <<< "$rows"
    ((${#OLD_KEYS[@]}>0)) || tx_die '当前没有启用的受管协议。'
}

tx_update_choices() {
    local k reply='' before="${OLD_KEYS[*]}" action installed=旧版 MODE=update
    if (( ! AUTO )); then
        tx_input
        if [[ -z $SELECTION ]]; then tx_protocol_prompt "$before"; fi
    fi
    tx_select "${SELECTION:-$before}"
    if ((SITE_SET || ! AUTO)); then
        if ((! SITE_SET)) && [[ -n $SITE_DIR ]]; then tx_die '--site-dir 需指定 --site custom。'; fi
        tx_site_choice
    else
        [[ -z $SITE_DIR ]] || tx_die '--site-dir 需指定 --site custom。'
        SITE=$CURRENT_SITE
    fi
    if (( ! ECH_SET )); then
        ECH=$CURRENT_ECH
        if [[ ! " ${KEYS[*]} " =~ \ [14567]\  ]]; then
            ECH=0
        elif (( ! AUTO )); then
            while :; do
                tx_read reply "开启 ECH？y 开启 / n 关闭 / 回车保留（当前 $CURRENT_ECH，1 为开）："
                case ${reply,,} in
                    y|yes) ECH=1; break ;;
                    n|no) ECH=0; break ;;
                    '') break ;;
                    *) printf '请输入 y、n 或直接回车。\n' ;;
                esac
            done
        fi
        ECH_SET=1
    fi
    tx_ech_choice
    if [[ -r $BASE/install.sh ]]; then
        installed=$(sed -n 's/^    VERSION=\([0-9.]*\).*/v\1/p' "$BASE/install.sh")
    fi
    printf '管理脚本 %s → v%s\n' "${installed:-旧版}" "$VERSION"
    if [[ -s $BASE/components ]]; then
        awk 'NR==1 {print "已装版本 3X-UI " $1 " · Caddy " $2}' "$BASE/components"
    fi
    printf '目标版本 3X-UI %s · Caddy %s\n面板 %s，节点 %s\n' "$XUI" "$CADDY" "$PANEL_HOST" "$NODE"
    printf '网站 %s → %s（%s）\n' "$CURRENT_SITE" "$SITE" "$(if ((SITE_SET)); then echo 替换; else echo 保留; fi)"
    NEW_KEYS=()
    for k in "${KEYS[@]}"; do
        action=保留
        if [[ -z ${IN_ID[k]-} ]]; then
            action=新增
            NEW_KEYS+=("$k")
            ROUTE[k]=p$(tx_random 10)
        elif [[ " $before " != *" $k "* ]]; then
            action=重新启用
        fi
        printf '  %s  %s\n' "$action" "${LABEL[k]}"
    done
    for k in "${OLD_KEYS[@]}"; do
        if [[ " ${KEYS[*]} " != *" $k "* ]]; then printf '  停用（保留记录）  %s\n' "${LABEL[k]}"; fi
    done
    tx_ports
    if (( ! AUTO && ! PLAN )); then
        tx_read reply '应用变更可能短暂重启服务，继续？[Y/n] '
        case ${reply,,} in ''|y|yes) ;; *) printf '已取消。\n'; exit 0 ;; esac
    fi
}

# Snapshots are private and kept outside the application and public site.
tx_stop_stack() {
    if [[ -f $UNITS/tx-cert.timer ]]; then systemctl stop tx-cert.timer tx-cert.service; fi
    systemctl stop "$PANEL" "$EDGE"
}

tx_snapshot() {
    local unit
    install -d -m700 "$BACKUPS"
    tx_space
    SNAP=$(mktemp -d "$BACKUPS/update-XXXXXXXXXX")
    if [[ ${1:-} != manual ]]; then printf '备份位置 %s\n' "$SNAP"; fi
    mkdir "$SNAP/units"
    cp -a -- "$BASE" "$SNAP/app"
    for unit in "$PANEL.service" "$EDGE.service" tx-cert.timer tx-cert.service; do
        if [[ -f $UNITS/$unit ]]; then cp -a "$UNITS/$unit" "$SNAP/units/"; fi
    done
    if systemctl is-enabled --quiet tx-cert.timer 2>/dev/null; then touch "$SNAP/timer"; fi
    printf '%s\n' "${SNAP##*/}" > "$BACKUPS/pending"
    STOPPING=1
    tx_stop_stack
    cp -a -- "$STATE" "$SNAP/state"
    [[ $(tx_db 'PRAGMA quick_check;') == ok ]] || tx_die '面板数据库检查失败。'
    tx_digest "$SNAP" > "$SNAP/manifest"
    touch "$SNAP/ready"
}

tx_start_services() {
    systemctl daemon-reload
    systemctl start "$EDGE" "$PANEL"
    if [[ -f $1/timer ]]; then systemctl enable --now tx-cert.timer; fi
    systemctl is-active --quiet "$EDGE"
    systemctl is-active --quiet "$PANEL"
}

tx_start_old() {
    tx_start_services "$SNAP"
    rm -f "$BACKUPS/pending"
}

tx_restore_dir() {
    local source=$1 target=$2 tmp
    tmp=$(mktemp -d "${target%/*}/.tx-restore.XXXXXXXXXX")
    cp -a -- "$source" "$tmp/restored"
    if [[ -d $target ]]; then mv -T "$target" "$tmp/previous"; fi
    mv -T "$tmp/restored" "$target"
    rm -rf -- "$tmp"
}

tx_apply_snapshot() {
    local unit SNAP=$1
    tx_stop_stack
    if [[ -f $UNITS/tx-cert.timer ]]; then systemctl disable tx-cert.timer; fi
    tx_restore_dir "$SNAP/app" "$BASE"
    tx_restore_dir "$SNAP/state" "$STATE"
    for unit in "$PANEL.service" "$EDGE.service" tx-cert.timer tx-cert.service; do
        if [[ -f $SNAP/units/$unit ]]; then
            cp -a -- "$SNAP/units/$unit" "$UNITS/$unit"
        else
            rm -f -- "$UNITS/$unit"
        fi
    done
}

tx_restore() {
    local name
    read -r name < "$BACKUPS/pending"
    [[ $name =~ ^update-[A-Za-z0-9]{10}$ ]] || tx_die '无效的恢复目录。'
    SNAP=$BACKUPS/$name
    if [[ -f $SNAP/ready ]]; then
        if [[ -f $SNAP/manifest ]]; then tx_verify_backup "$name"; fi
        [[ -d $SNAP/state/$PANEL && -s $SNAP/app/access.txt ]] || tx_die '找不到完整备份。'
        printf '正在从 %s 恢复升级前的配置…\n' "$SNAP" >&2
        tx_apply_snapshot "$SNAP"
    fi
    tx_start_old
    printf '已恢复旧服务。\n' >&2
}

tx_update_stage() {
    local k port
    local -a ordered=()
    for k in "${KEYS[@]}"; do
        [[ " ${OLD_KEYS[*]} " != *" $k "* ]] || continue
        port=${PORT[k]}
        if [[ $k != [23] && -n $(ss -H -lnt "sport = :$port") ]]; then
            tx_die "无法启用 ${LABEL[k]}，TCP $port 已占用，原服务未改动。"
        fi
        if [[ $k == [238] && -n $(ss -H -lnu "sport = :$port") ]]; then
            tx_die "无法启用 ${LABEL[k]}，UDP $port 已占用，原服务未改动。"
        fi
    done
    tx_packages
    if ((SITE_SET)); then tx_install_site; fi
    tx_write_script
    # Keep the original route ordering so a later update can detect manual edits.
    for k in "${OLD_KEYS[@]}"; do
        if [[ " ${KEYS[*]} " == *" $k "* ]]; then ordered+=("$k"); fi
    done
    for k in "${KEYS[@]}"; do
        if [[ " ${OLD_KEYS[*]} " != *" $k "* ]]; then ordered+=("$k"); fi
    done
    if [[ ${ordered[*]} == "${OLD_KEYS[*]}" && $SITE == "$CURRENT_SITE" && $ECH == "$CURRENT_ECH" ]]; then
        cp "$BASE/Caddyfile" "$TMP/Caddyfile"
    else
        ( KEYS=("${OLD_KEYS[@]}"); ECH=$CURRENT_ECH; SITE=$CURRENT_SITE; tx_caddyfile live ) > "$TMP/old"
        cmp -s "$BASE/Caddyfile" "$TMP/old" || tx_die '检测到自定义 Caddy 路由，不会覆盖。请先合并手动改动。'
        # Existing IDs retain their order, new IDs follow in creation order.
        mapfile -t ordered < <(
            for k in "${KEYS[@]}"; do
                if [[ -n ${IN_ID[k]-} ]]; then printf '%d %s\n' "${IN_ID[k]}" "$k"; fi
            done | sort -n | cut -d' ' -f2
        )
        ( KEYS=("${ordered[@]}" "${NEW_KEYS[@]}"); tx_caddyfile live ) > "$TMP/Caddyfile"
    fi
    local binary=$TMP/release/caddy
    if ((REUSE)); then binary=$BASE/caddy; fi
    "$binary" adapt --config "$TMP/Caddyfile" --adapter caddyfile >/dev/null 2>"$TMP/adapt.log" ||
        tx_die '升级后的 Caddy 配置检查失败。'
}

tx_update_files() {
    local f
    if ((!REUSE)); then
        for f in "$TMP"/release/{x-ui,caddy,xray-linux-*,*.dat,components}; do
            mv -fT -- "$f" "$BASE/${f##*/}"
        done
    fi
    mv -fT "$TMP/release/install.sh" "$BASE/install.sh"
    if ((SITE_SET)); then
        if [[ -d $BASE/www ]]; then mv -T "$BASE/www" "$TMP/previous-www"; fi
        if [[ $SITE != none ]]; then mv -T "$TMP/release/www" "$BASE/www"; fi
        mv -fT "$TMP/release/site" "$BASE/site"
    fi
    install -m640 -g "$EDGE" "$TMP/Caddyfile" "$BASE/Caddyfile"
    tx_unit "$EDGE" > "$TMP/unit"
    install -m644 "$TMP/unit" "$UNITS/$EDGE.service"
    tx_unit "$PANEL" "$STATE/$PANEL/$JOB" > "$TMP/unit"
    install -m644 "$TMP/unit" "$UNITS/$PANEL.service"
    systemctl daemon-reload
    systemctl start "$EDGE"
    local status=404
    if [[ $SITE != none ]]; then status=200; fi
    for _ in {1..30}; do
        if [[ $(tx_https "$NODE" '' 2>/dev/null || :) == "$status" ]]; then break; fi
        sleep 1
    done
    [[ $(tx_https "$NODE" '') == "$status" ]] || tx_die '升级后网站状态异常。'
    if [[ $SITE != none ]]; then cmp -s "$TMP/body" "$BASE/www/index.html" || tx_die '网站文件校验失败。'; fi
    if ((CERT)); then
        touch "$BASE/uses-node-cert"
        tx_sync initial
    else
        rm -f "$BASE/uses-node-cert"
    fi
    if ((ECH)); then tx_ech_read "$STATE/$EDGE/caddy/ech/configs"; fi
}

# Use the panel's CLI to mint a short-lived, uniquely named token only when
# adding new protocols. No password reset, login session or change to 2FA.
tx_add_protocols() {
    local k id email token name dir=$STATE/$PANEL/$JOB
    ((${#NEW_KEYS[@]})) || return 0
    email=$(tx_db "SELECT email FROM clients WHERE id=$CLIENT_ID;")
    [[ $email =~ ^[A-Za-z0-9_.@+-]+$ ]] || tx_die '客户标识不适合面板 API。'
    name=tx-update-$(tx_random 12)
    token=$(tx_as "$PANEL" env XUI_DB_FOLDER="$dir" XUI_BIN_FOLDER="$dir/bin" XUI_LOG_FOLDER="$dir" \
        "$BASE/x-ui" setting -getApiToken -tokenName "$name" -tokenScope admin |
        awk '/^apiToken: / {print $2}')
    [[ $token =~ ^[A-Za-z0-9_+/=-]{20,}$ ]] || tx_die '获取临时面板 API 令牌失败。'
    [[ $(tx_db "UPDATE api_tokens SET expires_at=(strftime('%s','now')+600)*1000 WHERE name='$name'; SELECT changes();") == 1 ]] ||
        tx_die '临时令牌有效期设置失败。'
    printf 'Authorization: Bearer %s\n' "$token" > "$TMP/csrf"
    : > "$TMP/cookies"
    systemctl start "$PANEL"
    for _ in {1..30}; do
        if curl -q -fsS --noproxy '*' -o /dev/null -m 3 "http://$LOOP:$WEB/$ADMIN_PATH/" 2>/dev/null; then break; fi
        sleep 1
    done
    for k in "${NEW_KEYS[@]}"; do
        tx_inbound "$k" '' | tx_api panel/api/inbounds/add
        id=$(jq -er '.obj.id | select(type=="number" and .>0)' "$TMP/response")
        IN_ID[k]=$id
        tx_host "$k" "$id" | tx_api panel/api/hosts/add
        HOST_ID[k]=$(jq -er '.obj[0].id | select(type=="number" and .>0)' "$TMP/response")
        printf '{"inboundIds":[%s]}' "$id" | tx_api "panel/api/clients/$email/attach"
    done
    systemctl stop "$PANEL"
    rm -f "$TMP/csrf" "$TMP/cookies"
    tx_db "DELETE FROM api_tokens WHERE name='$name';"
    if [[ " ${NEW_KEYS[*]} " == *' 9 '* ]]; then
        id=${IN_ID[9]}
        tx_db "BEGIN IMMEDIATE;
            UPDATE client_inbounds SET flow_override='xtls-rprx-vision' WHERE client_id=$CLIENT_ID AND inbound_id=$id;
            UPDATE inbounds SET settings=json_set(settings,'$.clients[0].flow','xtls-rprx-vision')
                WHERE id=$id AND json_array_length(settings,'$.clients')=1;
            COMMIT;"
    fi
}

tx_update_selection() {
    local k id host sql='BEGIN IMMEDIATE;' enabled
    ECH_IDS=''
    [[ -z $ECH_LIST || $ECH_LIST =~ ^[A-Za-z0-9+/]+=*$ ]] || tx_die '无效的 ECH 配置。'
    for k in "${!IN_ID[@]}"; do
        id=${IN_ID[k]} host=${HOST_ID[k]}
        [[ $id =~ ^[1-9][0-9]*$ && $host =~ ^[1-9][0-9]*$ ]] || tx_die '入站 ID 无效。'
        enabled=0
        if [[ " ${KEYS[*]} " == *" $k "* ]]; then enabled=1; fi
        if ((enabled)) && [[ " ${OLD_KEYS[*]} " != *" $k "* ]]; then
            sql+="UPDATE inbounds SET enable=1,exclude_from_sub=0 WHERE id=$id AND enable=0;
                  UPDATE hosts SET is_hidden=0,is_disabled=0 WHERE id=$host AND is_disabled=1;"
        elif ((!enabled)) && [[ " ${OLD_KEYS[*]} " == *" $k "* ]]; then
            sql+="UPDATE inbounds SET enable=0 WHERE id=$id;"
        fi
        if [[ $k == [14567] ]] && ((ECH || CURRENT_ECH)); then
            sql+="UPDATE hosts SET ech_config_list='$ECH_LIST' WHERE id=$host;"
            if ((ECH && enabled)); then ECH_IDS+="${ECH_IDS:+,}$host"; fi
        fi
    done
    tx_db "$sql COMMIT;"
    if ((ECH)); then
        [[ -n $ECH_IDS && -n $ECH_LIST ]] || tx_die '未生成 ECH 配置。'
        printf '%s %s %s %s\n' "$PANEL_HOST" "$JOB" "$ECH_IDS" "$ECH_LIST" > "$BASE/ech-state"
    else
        rm -f "$BASE/ech-state"
    fi
}

tx_update_verify() {
    local deadline=$((SECONDS+60))
    systemctl start "$PANEL"
    until tx_listening && [[ $(tx_https "$PANEL_HOST" "$ADMIN_PATH/" 2>/dev/null || :) == 200 &&
                             $(tx_https "$NODE" "$SUB_PATH/$SUB_ID" 2>/dev/null || :) == 200 ]]; do
        ((SECONDS < deadline)) || tx_die '升级后面板、订阅或端口检查失败。'
        sleep 2
    done
    tx_validate
    [[ $(tx_db "SELECT count(*) FROM clients WHERE id=$CLIENT_ID AND sub_id='$SUB_ID';") == 1 ]] ||
        tx_die '订阅身份校验失败。'
    if ((CERT || ECH)); then
        tx_timer
    elif [[ -f $UNITS/tx-cert.timer ]]; then
        systemctl disable --now tx-cert.timer
    fi
    tx_report
}

tx_update() {
    if [[ -f $BACKUPS/pending ]]; then
        printf '上次升级被中断，先恢复原服务。恢复成功后请重新运行升级命令。\n'
        tx_restore
        return 0
    fi
    tx_inventory
    tx_update_choices
    (( ! PLAN )) || return 0
    tx_update_stage
    if tx_fast_update; then
        if ((CERT || ECH)) && grep -qs '^OnBootSec=3min$' "$UNITS/tx-cert.timer"; then
            tx_timer
            systemctl restart tx-cert.timer
        fi
        if cmp -s "$TMP/release/install.sh" "$BASE/install.sh"; then
            printf '已是最新版，配置未变化，未重启服务。\n'
        else
            mv -fT "$TMP/release/install.sh" "$BASE/install.sh"
            printf '仅更新管理脚本，未重启服务。\n'
        fi
        tx_link add
        return 0
    fi
    tx_snapshot
    tx_update_files
    tx_add_protocols
    tx_update_selection
    tx_update_verify
    rm -f "$BACKUPS/pending"
    STOPPING=0
    tx_link add
    tx_prune
    printf '升级完成。请在客户端刷新原订阅。记录文件 %s/access.txt，备份 %s\n' "$BASE" "$SNAP"
}

# Only the locally installed entry point needs to fetch the new installer.
# Running a downloaded, audited release directly always uses that release.
tx_latest() (
    set -eu
    umask 077
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin
    ((EUID == 0)) || tx_die '请通过 root 或 sudo 运行。'
    local dir installer url hash
    dir=$(mktemp -d /run/tx-latest.XXXXXXXXXX)
    installer=$dir/install.sh
    trap 'rm -rf -- "$dir"' EXIT
    url=https://github.com/YANGuuui/3x-ui-xhttp-caddy/releases/latest/download
    tx_fetch "$url/SHA256SUMS" "$dir/sums"
    hash=$(awk '$2=="install.sh" {print $1}' "$dir/sums")
    [[ $hash =~ ^[a-f0-9]{64}$ ]] || tx_die '没有找到有效的发布摘要。'
    tx_download "$url/install.sh" "$installer" "$hash"
    bash -n "$installer"
    grep -q '^tx_update() {' "$installer" || tx_die '下载的安装器不支持升级。'
    bash "$installer" "$@"
)

tx_write_script() {
    # A piped installation has no source file. Save functions only, never the shell environment.
    {
        printf '%s\n' '#!/usr/bin/env bash'
        declare -f tx_init tx_die tx_cleanup tx_domain tx_select tx_ports tx_random tx_questions \
            tx_input tx_read tx_welcome tx_normalize_host tx_ask_domains tx_protocol_prompt tx_credentials tx_summary \
            tx_site_choice tx_site_manifest tx_custom_site tx_install_site \
            tx_ech_choice tx_resolve tx_public_dns tx_local_ips tx_dns_pair tx_dns_check \
            tx_as tx_ech_read tx_ech_refresh tx_renew \
            tx_platform tx_manager tx_machine tx_probe tx_firewall tx_detect tx_install_deps tx_trust_store \
            tx_deps tx_check_clean tx_preflight tx_download tx_packages tx_caddyfile tx_reality_keys tx_inbound \
            tx_host tx_client tx_api tx_login tx_configure tx_seed tx_unit tx_services tx_timer \
            tx_https tx_sync tx_save tx_load tx_activate tx_start_panel tx_listening tx_validate \
            tx_db tx_inventory tx_update_choices tx_stop_stack tx_snapshot tx_start_old tx_restore_dir \
            tx_restore tx_update_stage tx_update_files tx_add_protocols tx_update_selection \
            tx_update_verify tx_update tx_latest tx_write_script tx_deploy tx_main \
            tx_link tx_context tx_fetch_links tx_report tx_refresh_links tx_status \
            tx_result tx_health tx_qr tx_logs tx_service tx_confirm \
            tx_space tx_digest tx_verify_backup tx_backups tx_prune tx_backup_manual \
            tx_rollback tx_uninstall tx_menu tx_manage tx_entry tx_reuse \
            tx_fast_update tx_apply_snapshot tx_start_services tx_free_ports \
            tx_move_export tx_move_args tx_move_pull tx_move_unpack tx_move_cancel \
            tx_move_deploy tx_migrate tx_move_help \
            tx_http_get tx_fetch tx_doctor tx_change_domain tx_gpg tx_export_bundle tx_identity tx_site_hash tx_move_probe tx_move_compare
        printf '%s\n' 'tx_entry "$@"'
    } > "$TMP/release/install.sh"
    bash -n "$TMP/release/install.sh"
    chmod 700 "$TMP/release/install.sh"
}

tx_save() {
    local k
    ADMIN_PATH=$(tx_random 12)
    SUB_PATH=$(tx_random 12)
    SUB_ID=$(tx_random 16)
    {
        printf '%s\n' "$PANEL_HOST" "$NODE" "${KEYS[*]}" "$LOGIN" "$PASS" "$ADMIN_PATH" "$SUB_PATH" "$SUB_ID"
        # Preserve the original pending-file layout. REALITY needs no HTTP route.
        for k in {1..8}; do printf 'p%s\n' "$(tx_random 10)"; done
        printf '%s\n' "$ECH"
    } > "$TMP/release/pending"
    printf '%s\n' "$NODE" > "$TMP/release/node"
    tx_write_script
    chmod 755 "$TMP/release"
    mv -T "$TMP/release" "$BASE"
}

tx_load() {
    local -a values
    local k
    SITE=none
    if [[ -f $BASE/site ]]; then
        read -r SITE < "$BASE/site"
        [[ $SITE =~ ^(blog|gallery|docs|custom|none)$ ]] || tx_die '网站类型记录损坏。'
    fi
    mapfile -t values < "$BASE/pending"
    ((${#values[@]} == 16 || ${#values[@]} == 17)) || tx_die '未完成安装的状态文件已损坏。'
    ECH=${values[16]:-0}
    [[ $ECH == 0 || $ECH == 1 ]] || tx_die 'ECH 安装选项无效。'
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
    if ((ECH)); then
        printf '%s %s %s %s\n' "$PANEL_HOST" "$job" "$ECH_IDS" "$ECH_LIST" > "$BASE/ech-state"
    fi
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
    local k scheme line json net address match params encoded=''
    if ((ECH)); then encoded=$(jq -rn --arg value "$ECH_LIST" '$value|@uri'); fi
    local -a links
    base64 -d < "$TMP/body" > "$TMP/links" || tx_die '订阅 Base64 解码失败。'
    mapfile -t links < "$TMP/links"
    [[ ${MODE:-} == update && ${#links[@]} -ge ${#KEYS[@]} ]] || ((${#links[@]} == ${#KEYS[@]})) || tx_die '订阅数量与选择不符。'
    for k in "${KEYS[@]}"; do
        net=${NET[k]}
        scheme=${PROTO[k]}
        match=0
        for line in "${links[@]}"; do
            [[ $line != *[[:cntrl:]]* ]] || tx_die '订阅内容包含控制字符。'
            case $k in
                2) [[ $line == hysteria2://*@"$NODE:${PORT[k]}?"* ]] || continue ;;
                3) [[ $line == tuic://*@"$NODE:${PORT[k]}?"* ]] || continue ;;
                8) [[ $line == ss://*@"$NODE:${PORT[k]}"* ]] || continue ;;
                9)
                    [[ $line == vless://*@"$NODE:${PORT[k]}?"* ]] || continue
                    params="&${line#*\?}"
                    params="${params%%#*}&"
                    [[ $params == *'&type=tcp&'* && $params == *'&security=reality&'* &&
                       $params == *'&flow=xtls-rprx-vision&'* && $params == *"&sni=$NODE&"* &&
                       $params == *'&fp=chrome&'* && $params != *'&ech='* &&
                       $params =~ \&pbk=[A-Za-z0-9_-]{43}\& && $params =~ \&sid=[a-f0-9]{16}\& ]] || continue ;;
                7)
                    [[ $line == vmess://* ]] || continue
                    address=${line#vmess://}
                    while (( ${#address} % 4 )); do address+='='; done
                    json=$(printf '%s' "$address" | base64 -d)
                    jq -e --arg name "$NODE" --arg path "/${ROUTE[k]}" \
                       '.add==$name and (.port|tonumber)==443 and .tls=="tls" and .net=="ws" and .path==$path' \
                       <<< "$json" >/dev/null || continue
                    if ((ECH)); then jq -e --arg v "$ECH_LIST" '.ech==$v' <<< "$json" >/dev/null || continue; fi ;;
                *)
                    [[ $line == "$scheme://"*@"$NODE:443?"* && $line == *"type=$net"* &&
                       $line != *'flow=xtls-rprx-vision'* && $line == *'security=tls'* && $line == *"sni=$NODE"* &&
                       $line == *"${ROUTE[k]}"* ]] || continue
                    if ((ECH)); then [[ $line == *"ech=$encoded"* ]] || continue; fi ;;
            esac
            match=1
            break
        done
        ((match)) || tx_die "订阅中缺少有效的 ${LABEL[k]} 链接。"
    done
}

tx_deploy() {
    local deadline homepage=404
    tx_load
    if [[ $SITE != none ]]; then homepage=200; fi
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
        if ((CERT)); then touch "$BASE/uses-node-cert"; tx_sync initial; fi
        if ((ECH)); then tx_ech_read "$STATE/$EDGE/caddy/ech/configs"; fi
        tx_start_panel
    fi
    systemctl enable --now "$PANEL" "$EDGE"
    tx_activate live
    deadline=$((SECONDS+60))
    until tx_listening && [[ $(tx_https "$NODE" '' 2>/dev/null || :) == "$homepage" &&
                            $(tx_https "$PANEL_HOST" "$ADMIN_PATH/" 2>/dev/null || :) == 200 &&
                            $(tx_https "$NODE" "$SUB_PATH/$SUB_ID" 2>/dev/null || :) == 200 ]]; do
        ((SECONDS < deadline)) || tx_die '端口、网站、面板或订阅未就绪，请检查服务日志。'
        sleep 2
    done
    if ((ECH)); then tx_ech_read "$STATE/$EDGE/caddy/ech/configs"; fi
    tx_validate
    if ((CERT || ECH)); then tx_timer; fi
    if ((ECH)); then printf '已向 TLS 节点链接写入 ECH 公开配置。请定期刷新订阅，并核实客户端支持 ECH。\n'; fi
    {
        printf '面板 https://%s/%s/\n账号 %s\n密码 %s\n' "$PANEL_HOST" "$ADMIN_PATH" "$LOGIN" "$PASS"
        printf '订阅 https://%s/%s/%s\n\n' "$NODE" "$SUB_PATH" "$SUB_ID"
        if [[ $SITE != none ]]; then printf '\n网站 https://%s/  (%s)\n\n' "$NODE" "$SITE"; fi
        cat "$TMP/links"
        printf '\n'
    } > "$TMP/report"
    install -m600 "$TMP/report" "$BASE/access.txt"
    rm -f -- "$BASE/pending"
    tx_link add
    printf '\n安装完成  ·  已验证本机 HTTPS、监听端口和 %d 个节点的订阅配置。\n' "${#KEYS[@]}"
    printf '以下内容包含密码和分享链接，切勿公开截图。仅 root 可读取 %s/access.txt\n\n' "$BASE"
    cat "$BASE/access.txt"
    printf '\n1  浏览器打开完整面板地址（含随机路径）。\n'
    printf '2  导入订阅，从外网验证每个节点，尤其是 UDP 端口。\n'
    printf '3  日常管理用 sudo 3x，检查状态用 sudo 3x check。\n'
}

tx_main() {
    set +x
    set -Eeuo pipefail
    umask 077
    export LC_ALL=C
    tx_init
    MODE=install AUTO=0 SELECTION='' PANEL_HOST='' NODE=''
    local argc=$#
    while (($#)); do
        case $1 in
            --version) printf '3x v%s · 3X-UI %s · Caddy %s\n' "$VERSION" "$XUI" "$CADDY"; return 0 ;;
            --auto) AUTO=1 ;;
            --ech|--no-ech)
                if ((ECH_SET)) && [[ ( $1 == --ech && $ECH == 0 ) || ( $1 == --no-ech && $ECH == 1 ) ]]; then
                    tx_die '--ech 和 --no-ech 不能同时使用。'
                fi
                if [[ $1 == --ech ]]; then ECH=1; else ECH=0; fi
                ECH_SET=1 ;;
            --migrate) [[ $MODE == install ]] || tx_die '操作模式冲突。'; MODE=migrate ;;
            --import) [[ $MODE == install && $# -ge 2 && ${2:-} == /* ]] || tx_die '请单独使用 --import /绝对路径。'
                MODE=migrate MOVE_FILE=$2; shift ;;
            --from) (($# >= 2)) && [[ -n $2 ]] || tx_die '缺少旧机地址。'; MOVE_FROM=$2; shift ;;
            --ssh-port) (($# >= 2)) && [[ -n $2 ]] || tx_die '缺少端口。'; MOVE_SSH_PORT=$2; shift ;;
            --detect) [[ $MODE == install ]] || tx_die '操作模式冲突。'; MODE=detect ;;
            --plan) PLAN=1 ;;
            --update|--upgrade) [[ $MODE == install ]] || tx_die '操作模式冲突。'; MODE=update ;;
            --domains) (($# >= 3)) && [[ -n $2 && -n $3 ]] || tx_die '缺少域名。'; PANEL_HOST=$2; NODE=$3; shift 2 ;;
            --site) (($# >= 2)) && [[ -n $2 ]] || tx_die '缺少网站类型。'; SITE=$2; SITE_SET=1; shift ;;
            --site-dir) (($# >= 2)) && [[ -n $2 ]] || tx_die '缺少网站路径。'; SITE_DIR=$2; shift ;;
            --protocols) (($# >= 2)) && [[ -n $2 ]] || tx_die '缺少协议编号。'; SELECTION=$2; shift ;;
            --resume) [[ $MODE == install ]] || tx_die '操作模式冲突。'; MODE=resume ;;
            --sync-cert) [[ $MODE == install ]] || tx_die '操作模式冲突。'; MODE=sync ;;
            --help|-h)
                printf '%s\n' 'bash install.sh  # 自动识别安装状态，打开引导菜单' \
                    "bash install.sh [--auto] [--domains PANEL NODE] [--protocols $DEFAULT_PROTOCOLS|all] [--ech|--no-ech] [--plan]" \
                    '  [--site blog|gallery|docs|custom|none] [--site-dir /path/to/public]' \
                    'bash install.sh --detect  # 只读检测系统、包管理器和防火墙' \
                    'bash install.sh --update [--auto] [--protocols 1,2,9] [--site docs] [--ech|--no-ech] [--plan]' \
                    'bash install.sh --migrate [--from 用户名@旧机IP] [--ssh-port 22] [--plan]' \
                    'bash install.sh --import /root/migration.gpg [--plan]' \
                    'bash /opt/3x-caddy/install.sh --resume' \
                    '安装后运行 sudo 3x 或 sudo 3x help'
                return 0 ;;
            *) tx_die "不支持的参数 $1" ;;
        esac
        shift
    done
    if [[ $MODE == migrate ]]; then
        [[ -z $SELECTION && -z $PANEL_HOST && -z $NODE && -z $SITE_DIR && $SITE_SET == 0 && $ECH_SET == 0 && $AUTO == 0 ]] ||
            tx_die '迁移沿用原配置，不接受安装选项。'
        [[ -z $MOVE_FILE || ( -z $MOVE_FROM && -z $MOVE_SSH_PORT ) ]] || tx_die '离线导入不能与 SSH 参数混用。'
    elif [[ -n $MOVE_FROM || -n $MOVE_SSH_PORT ]]; then
        tx_die '--from 和 --ssh-port 仅用于 --migrate。'
    fi
    case $MODE in
        sync|resume|detect)
            if [[ -n $PANEL_HOST || -n $NODE || $SITE_SET == 1 || -n $SITE_DIR || $ECH_SET == 1 ||
                  ( $MODE != detect && -n $SELECTION ) ]]; then
                tx_die '当前操作不接受这些安装参数，请使用 --help 查看用法。'
            fi ;;
    esac
    if [[ $MODE == detect ]]; then
        (( ! PLAN )) || tx_die '系统检测与安装预览请分开运行。'
        tx_detect
        if [[ -n $SELECTION ]]; then tx_select "$SELECTION"; tx_ports; fi
        return 0
    fi
    if ((PLAN)); then
        case $MODE in
            install)
                if [[ -r /etc/os-release || -r /usr/lib/os-release ]]; then tx_detect; fi
                MODE=plan; tx_questions; return 0 ;;
            update) AUTO=1 ;;
            migrate) ;;
            *) tx_die '--plan 仅支持安装、迁移或升级。' ;;
        esac
    fi
    if [[ $MODE == update && -n $PANEL_HOST ]]; then tx_die '升级保留已有域名，请勿传入 --domains。'; fi
    ((BASH_VERSINFO[0] >= 5)) || tx_die '需要 Bash 5 或更高版本。'
    ((EUID == 0)) || tx_die '请通过 root 或 sudo 运行。'
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin
    [[ -d /run/systemd/system ]] || tx_die '需要运行 systemd 的 Linux。'
    if ((argc == 0)); then tx_welcome; fi
    if [[ $MODE != sync ]]; then tx_detect; fi
    TLS=$BASE/tls
    cd / || exit 1
    trap tx_cleanup EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    if [[ $MODE == update && $PLAN == 1 ]]; then
        [[ ! -f $BACKUPS/pending ]] || tx_die '检测到未完成的升级，请先用 --update 恢复。'
        tx_inventory
        tx_update_choices
        return 0
    fi
    case $MODE in
        install)
            tx_check_clean
            printf '\n[1/4] 准备域名和安装选项\n'
            tx_questions
            printf '\n[2/4] 检查依赖、端口和 DNS\n' ;;
        migrate)
            tx_check_clean
            printf '\n[1/4] 确认迁移来源和目标机环境\n'
            if [[ -n $MOVE_FILE ]]; then
                [[ $MOVE_FILE == /* && -f $MOVE_FILE && -s $MOVE_FILE && ! -L $MOVE_FILE ]] || tx_die '需要有效的迁移包绝对路径。'
            else tx_move_args "$MOVE_FROM" "$MOVE_SSH_PORT"; fi ;;
        resume)
            [[ -f $BASE/pending && ! -e $BASE/access.txt ]] || tx_die '没有待恢复的安装。已安装请用 sudo 3x。' ;;
    esac
    if [[ $MODE != sync ]]; then tx_deps; fi
    exec 9>/run/3x-caddy.lock
    if [[ $MODE == sync ]]; then
        flock -w 30 9 || tx_die '管理任务仍在运行，请稍后用 3x sync 重试。'
    else
        flock -n 9 || tx_die '另一个安装或证书同步任务正在运行。'
    fi
    if [[ $MODE == sync ]]; then
        TMP=$(mktemp -d /run/tx-setup.XXXXXXXXXX)
        read -r NODE < "$BASE/node"
        tx_renew
        return 0
    fi
    [[ -d /opt ]] || install -d -m755 /opt
    TMP=$(mktemp -d /opt/.tx-setup.XXXXXXXXXX)
    if [[ $MODE == migrate ]]; then
        tx_migrate
        return 0
    fi
    if [[ $MODE == update ]]; then
        tx_update
        return 0
    fi
    if [[ $MODE == install ]]; then
        tx_check_clean
        tx_preflight
        if [[ -z $LOGIN ]]; then LOGIN=admin_$(tx_random 5); fi
        if [[ -z $PASS ]]; then PASS=$(tx_random 18); fi
        printf '\n[3/4] 下载并校验组件与网站文件\n'
        tx_packages
        tx_install_site
        tx_save
    else
        [[ -f $BASE/pending && ! -e $BASE/access.txt ]] || tx_die '没有需要恢复的安装。'
    fi
    if [[ $MODE == resume ]]; then printf '\n继续上次安装\n'
    else printf '\n[4/4] 启动服务、申请证书并验证订阅\n'; fi
    INSTALLING=1
    tx_deploy
}

if [[ -z ${BASH_SOURCE[0]-} || ${BASH_SOURCE[0]-} == "$0" ]]; then tx_main "$@"; exit 0; fi
