# 3X-UI + XHTTP + Caddy 一键配置

[![Linux 测试](https://github.com/YANGuuui/3x-ui-xhttp-caddy/actions/workflows/test.yml/badge.svg)](https://github.com/YANGuuui/3x-ui-xhttp-caddy/actions/workflows/test.yml)

准备两个指向同一台 VPS 的域名，运行一条命令，即可安装 3X-UI 和 Caddy。默认创建 **VLESS + XHTTP + TLS、Hysteria2、VLESS + REALITY + Vision** 三个节点，生成一条共享订阅和三条独立链接。也可以从[九种配置](#协议选择)中自由组合。

适合全新的 Debian 或 Ubuntu 服务器。单文件 Bash 脚本通过 APT 自动安装依赖，无需 Python 或 Docker。

## 快速开始

### 1. 准备服务器

| 项目 | 要求 |
| --- | --- |
| 系统 | 建议 Debian 12 / 13 或 Ubuntu 22.04 / 24.04，amd64 或 arm64，Bash 5+，systemd |
| 面板域名 | 例如 `panel.example.com`，A 记录指向 VPS 公网 IPv4 |
| 节点域名 | 例如 `node.example.com`，A 记录指向同一个公网 IPv4 |
| 端口 | 默认在云安全组和本机防火墙放行 **TCP 80、443、11443** 和 **UDP 8443**，保留 SSH 端口 |
| 网络 | 服务器可访问 APT 软件源、GitHub Releases 和证书颁发机构 |

使用 Cloudflare 时，两条记录都选 **仅 DNS（灰云）**。只有服务器的 IPv6 确实可达时才添加 AAAA 记录。Hysteria2 和 TUIC 需要客户端直接访问服务器的 UDP 端口。

> [!IMPORTANT]
> 脚本会创建系统账号和 systemd 服务。请先审阅 [install.sh](install.sh)，在可信终端以 root 身份执行。脚本不会修改防火墙或覆盖已有 3X-UI、Caddy 服务。已有网站占用 80 或 443 时，请先规划共存方式。

### 2. 运行一条命令

**默认安装**只询问面板域名和节点域名，自动生成管理员账号、密码和访问路径。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --auto
```

**交互安装**可以选择协议、决定是否启用 ECH、设置账号密码。可选问题按回车即可使用默认值。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash
```

普通用户可把管道右侧的 `bash` 换成 `sudo bash`。希望固定脚本版本时，可将链接中的 `main` 换成已审核的提交 SHA。

<details>
<summary>新系统没有 curl 或根证书？展开复制完整的一行命令</summary>

以下命令先补齐下载工具，再下载并运行默认安装。普通用户可在整行前加 `sudo`。需要自选协议时，去掉末尾的 `--auto`。

```bash
bash -c 'set -e; if ! command -v curl >/dev/null || [[ ! -s /etc/ssl/certs/ca-certificates.crt ]]; then apt-get update; apt-get install -y curl ca-certificates; fi; f=$(mktemp); trap "rm -f -- \"$f\"" EXIT; curl -qfsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh -o "$f"; bash "$f" --auto'
```

</details>

### 3. 保存结果并验证

安装完成后，终端会显示完整面板地址、管理员账号和密码、订阅地址以及所选节点的分享链接。

1. 在浏览器打开**带随机路径的完整面板地址**并登录，建议启用双重验证。直接访问域名根路径返回 404 属于正常情况。
2. 将订阅地址导入客户端。如果客户端没有显示全部协议，可用支持对应协议的客户端单独导入分享链接。
3. 用外部网络分别测试各节点。本地 HTTPS 和端口检查不能确认云安全组已放行 UDP。

初始信息保存在 `/opt/3x-caddy/access.txt`，权限为 `0600`，仅 root 可读。该文件含明文凭据，改密后不会自动更新。请妥善保存，避免将文件、终端截图或订阅链接上传到公开仓库。

## DNS 检测和自动重试

新安装先使用系统解析器查询两个域名。遇到空结果、内网地址或两个域名没有共同 IP 时，脚本最多尝试 **6 轮**，每轮之间等待 **10 秒**，查询耗时另计。

从第 **3** 次连续失败开始，脚本还会向 Cloudflare 公共 DNS（`1.1.1.1`，通过 HTTPS）查询两个域名的 A 和 AAAA 记录。只有两者存在共同公网地址，且复核返回的所有地址都在本机网卡上时，才允许通过备用检查继续安装。脚本不会修改系统 DNS 或域名记录。NAT 服务器的网卡上可能没有对应公网地址，此时请等系统 DNS 正常解析后再试。

DNS 检查失败不会触发 ECH。系统解析正常时，仍按两个域名具有共同公网 IP 的条件检查，需自行确认 IP 确实属于这台服务器。

## 可选 ECH（实验功能）

交互模式选择至少一个经 Caddy 转发的 TLS 节点后，会出现 ECH 开关。输入 `y` 开启，回车关闭。`--auto` 默认关闭。只填两个域名并启用 ECH 可执行以下命令。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --auto --ech
```

- **适用范围**为编号 1、4、5、6、7。Hysteria2、TUIC、Shadowsocks 和 REALITY 的配置不变。仅选直连协议时，显式传入 `--ech` 会提示不支持。`--no-ech` 可跳过询问并保持关闭。
- **可见信息**包括服务器 IP 和作为外层 SNI 的面板域名。仅当客户端成功协商 ECH 时，节点域名才会在握手中受到保护。DNS 查询仍可能暴露域名，ECH 不保证连接可用。
- **客户端要求**为 TLS 1.3 和能导入 `ech` 参数的客户端。Caddy 管理密钥，3X-UI 通过订阅分发公开配置。无需 Cloudflare API 令牌、额外域名或 CDN。没有发布 DNS HTTPS 记录，因此普通浏览器不会自动启用 ECH。部分客户端可能忽略 `ech` 参数，连接成功不等于 ECH 已生效。
- **密钥轮换**由 `tx-cert.timer` 每小时检查。Caddy 轮换密钥后，脚本以 `tx-panel` 的身份更新本次安装创建的 SQLite 主机记录，仅匹配仍保留旧配置的行。更新后会重启面板，可能短暂中断连接。建议客户端每天刷新订阅。单独保存的分享链接和 `access.txt` 不会跟随轮换，过期后请从面板重新导出。

这些选项用于新安装。已有服务器请勿直接覆盖安装，`--resume` 会沿用初始选择。

## 协议选择

在交互模式输入 `1,3,5` 可选择 XHTTP、TUIC 和 gRPC。输入 `all` 选择全部，回车和 `--auto` 默认使用 `1,2,9`。如需旧组合，指定 `--protocols 1,2,3`。所有组合都需要 TCP 80 和 443。

| 编号 | 配置 | 公网入口 | 默认 |
| --- | --- | --- | --- |
| 1 | VLESS + XHTTP + TLS | TCP 443，经 Caddy | ✓ |
| 2 | Hysteria2 | UDP 8443，直连 | ✓ |
| 3 | TUIC v5 | UDP 9443，直连 | |
| 4 | VLESS + WebSocket + TLS | TCP 443，经 Caddy | |
| 5 | VLESS + gRPC + TLS | TCP 443，经 Caddy | |
| 6 | Trojan + WebSocket + TLS | TCP 443，经 Caddy | |
| 7 | VMess + WebSocket + TLS | TCP 443，经 Caddy | |
| 8 | Shadowsocks，chacha20-ietf-poly1305 | TCP 和 UDP 10443，直连 | |
| 9 | VLESS + REALITY + Vision | TCP 11443，直连 | ✓ |

编号 9 由 Xray 独立监听 TCP 11443，TCP 443 继续由 Caddy 提供 HTTPS。脚本自动生成 X25519 密钥对和短 ID，使用节点域名作为 SNI，握手目标是本机 Caddy（`127.0.0.1:443`）。无需第三个域名。客户端需支持 [REALITY 和 XTLS Vision](https://github.com/XTLS/REALITY)。该配置会在握手中显示节点域名。

编号 4–8 供已有客户端兼容使用，当前 Xray 可能显示弃用警告。所有选中的入站绑定同一客户端身份，可在面板中统一管理。

### 两个域名如何分流

```mermaid
flowchart LR
    P["面板域名 · HTTPS"] --> C["Caddy · TCP 443"]
    N["节点域名 · HTTPS"] --> C
    C -->|管理路径| UI["3X-UI 面板"]
    C -->|订阅路径| S["订阅服务"]
    C -->|传输路径| X["Xray · XHTTP / WS / gRPC"]
    D["节点域名 · UDP"] -->|8443| H["Hysteria2"]
    D -->|9443| T["TUIC v5"]
    R["节点域名 · TCP 11443"] --> V["Xray · REALITY + Vision"]
```

面板、订阅和 HTTP 入站只监听回环地址。Caddy 负责签发和续签 HTTPS 证书。启用 Hysteria2 或 TUIC 时，`tx-cert.timer` 每小时核对节点证书，仅在证书变更时同步匹配的证书和私钥并重启 `tx-panel`，已有连接可能短暂中断。面板域名的私钥留在 Caddy。

## 本地运行与无人值守安装

只需下载 `install.sh`。先预览默认方案，无需 root，不会联网或修改系统。

```bash
bash install.sh --plan --auto --domains panel.example.com node.example.com
```

将以下示例域名替换成实际域名。此命令仅部署 XHTTP 和 TUIC，自动生成管理员凭据。

```bash
sudo bash install.sh --auto --domains panel.example.com node.example.com --protocols 1,3
```

## 维护与排错

```bash
# 查看初始凭据，仅在私密终端执行
sudo cat /opt/3x-caddy/access.txt

# 检查服务和日志
sudo systemctl status tx-panel tx-caddy
sudo journalctl -u tx-panel -u tx-caddy -n 80 --no-pager

# 选择了 Hysteria2、TUIC 或开启了 ECH 时使用
sudo systemctl list-timers tx-cert.timer
sudo systemctl start tx-cert.service
```

| 现象 | 建议检查 |
| --- | --- |
| 域名解析多次失败 | 检查 A、AAAA、CDN 代理及系统 DNS 缓存。备用解析只接受绑定在本机网卡上的公网地址。 |
| ECH 节点在轮换后连接失败 | 刷新订阅，检查客户端 ECH 支持及 `sudo journalctl -u tx-cert.service -n 40`。 |
| 端口冲突 | 用 `sudo ss -lntup` 查看占用，避免贸然停掉已有网站或 SSH 服务 |
| 证书等待超时 | 检查 A、AAAA、CAA、服务器时间、TCP 80/443 和 `tx-caddy` 日志 |
| REALITY 连接失败 | 检查 TCP 11443、节点域名直连和客户端的 REALITY、Vision 支持。仅开放 TCP 443 无法连接编号 9。 |
| 订阅可用但 UDP 节点超时 | 检查 UDP 8443/9443 的云安全组、本机防火墙、客户端网络和 DNS 直连 |
| 下载校验失败 | 检查网络和官方发布文件的 SHA-256，保留校验步骤 |

**中断恢复**仅适用于终端明确提示可以恢复的安装。排除故障后执行以下命令。

```bash
sudo bash /opt/3x-caddy/install.sh --resume
```

临时文件 `pending` 包含初始凭据，安装成功后自动删除。如果 API 配置尚未完成，恢复时会新建一套数据库并保留未完成的目录。若在创建安装目录前下载失败，重新运行原命令即可。

程序和初始记录保存在 `/opt/3x-caddy`，数据库和证书状态保存在 `/var/lib/3x-caddy`，服务文件在 `/etc/systemd/system`。备份时注意保护密钥和凭据。面板和 Caddy 使用独立的非 root 账号运行，需要系统管理权限的面板功能可能受限。此安装器不支持覆盖升级。

## 版本与测试

安装器固定使用 [3X-UI v3.12.0](https://github.com/MHSanaei/3x-ui/releases/tag/v3.12.0) 和 [Caddy v2.11.9](https://github.com/caddyserver/caddy/releases/tag/v2.11.9)，按 CPU 架构校验官方发布包的 SHA-256。安装器通过 CLI 初始化空数据库，写入 bcrypt 密码哈希及本机订阅配置，再调用面板 API 创建入站、外部地址和客户端。分享链接来自面板生成的订阅。

[GitHub Actions](https://github.com/YANGuuui/3x-ui-xhttp-caddy/actions) 在 Ubuntu 上执行静态检查、511 种非空协议组合测试以及默认、全选、单独 TUIC、单独 REALITY 的本地 HTTPS 订阅测试。测试还会从订阅解析 REALITY 参数，使用生成的入站配置验证 Vision 的 HTTPS 传输。集成测试使用临时数据库和本地证书，只监听回环地址。公网证书签发、宿主机 systemd 服务和云防火墙仍需在实际 VPS 验证。

```bash
bash -n install.sh
shellcheck -S warning install.sh
bash tests/test.sh
bash tests/loopback.sh
bash tests/loopback.sh all
bash tests/loopback.sh 3
bash tests/loopback.sh 9
# ECH 握手、密钥轮换和订阅更新测试，测试端需要 Go 1.23+，安装服务器无需 Go
bash tests/loopback.sh all 1
```
