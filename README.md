# 3X-UI + XHTTP + Caddy 一键配置 · v2.3 域名管理与迁移

[![Linux 测试](https://github.com/YANGuuui/3x-ui-xhttp-caddy/actions/workflows/test.yml/badge.svg)](https://github.com/YANGuuui/3x-ui-xhttp-caddy/actions/workflows/test.yml)

准备两个指向同一台 VPS 的域名，运行一条命令，即可安装 3X-UI 和 Caddy。默认创建 **VLESS + XHTTP + TLS、Hysteria2、VLESS + REALITY + Vision** 三个节点，生成一条共享订阅和三条独立链接。也可以从[九种配置](#协议选择)中自由组合。

默认在**节点域名首页**部署「山邮」个人博客。也可选择摄影画廊、交互式 CSS 手册、自定义静态目录或关闭网站。[查看网站预览和安装参数](#选择网站)

适用于 Debian、Ubuntu、Rocky Linux、AlmaLinux、CentOS Stream、Fedora、Arch Linux 和 Armbian。单文件 Bash 脚本自动识别系统、包管理器和主机防火墙，无需 Python 或 Docker。[查看兼容性和检测命令](#系统兼容性)

[单独更换域名](#单独更换域名) · [故障诊断](#故障诊断) · [离线迁移](#离线迁移) · [迁移预检](#迁移预检)

**更换服务器？** [在新 VPS 上一键迁移](#更换-vps-一键迁移)，保留账号、订阅、节点和网站。

**已安装旧版？** [一键升级并保留原配置](#已安装用户升级) · [管理菜单与常用命令](#v2-管理菜单) · [备份与恢复](#备份与恢复) · [稳定版下载与校验文件](https://github.com/YANGuuui/3x-ui-xhttp-caddy/releases/latest)

## 快速开始

### 1. 准备服务器

| 项目 | 要求 |
| --- | --- |
| 系统 | 使用[支持的发行版](#系统兼容性)，amd64 或 arm64，Bash 5+，systemd |
| 面板域名 | 例如 `panel.example.com`，A 记录指向 VPS 公网 IPv4 |
| 节点域名 | 例如 `node.example.com`，A 记录指向同一个公网 IPv4 |
| 端口 | 默认在云安全组和本机防火墙放行 **TCP 80、443、11443** 和 **UDP 8443**，保留 SSH 端口 |
| 网络 | 服务器可访问对应软件源、GitHub Releases、`raw.githubusercontent.com` 和证书颁发机构 |

使用 Cloudflare 时，两条记录都选 **仅 DNS（灰云）**。只有服务器的 IPv6 确实可达时才添加 AAAA 记录。Hysteria2 和 TUIC 需要客户端直接访问服务器的 UDP 端口。

> [!IMPORTANT]
> 脚本会创建系统账号和 systemd 服务。请先审阅 [install.sh](install.sh)，在可信终端以 root 身份执行。脚本不会修改防火墙或覆盖已有 3X-UI、Caddy 服务。已有网站占用 80 或 443 时，请先规划共存方式。

### 2. 选择入口

**快速安装**只问面板域名和节点域名。默认启用协议 1、2、9，部署「山邮」博客，关闭 ECH，随机生成面板账号、密码和访问路径。已有安装时会停止并提示管理或升级方法。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --auto
```

**下载不稳定时**，以下入口固定为 v2.3.0。它先尝试 GitHub Releases，再尝试同一版本的原始文件，核对脚本 SHA-256 后再运行。去掉末尾的 `--auto` 可打开引导菜单。

```bash
bash -c 'set -e; f=$(mktemp); trap "rm -f -- \"$f\"" EXIT; curl -qfsSL --proto "=https" --retry 2 --connect-timeout 12 --max-time 90 https://github.com/YANGuuui/3x-ui-xhttp-caddy/releases/download/v2.3.0/install.sh -o "$f" || curl -qfsSL --proto "=https" --retry 2 --connect-timeout 12 --max-time 90 https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/v2.3.0/install.sh -o "$f"; echo "4be50270abb56bb2759ed562f944d93a235ca34dd345a40963d1702692c46a5d  $f" | sha256sum -c -; bash "$f" --auto'
```

脚本启动后，组件包、内置网站资源及新版管理器的更新文件会先尝试主地址，最多 3 次，再切换到 GitHub 官方 API，最多 3 次。两条路径均需 HTTPS，校验不通过就停止。两条路径都可能受 GitHub 网络故障或 API 限额影响。旧版管理器升级时仍使用旧下载逻辑，遇到失败可将上面命令末尾的 `--auto` 换成 `--update --auto`。

**引导菜单**适合想自选配置、更换 VPS 或继续上次安装的用户。每次运行先判断当前安装状态。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash
```

| 当前状态 | 引导菜单会提供什么 |
| --- | --- |
| 空白服务器 | `1` 快速安装（回车默认）、`2` 自定义安装、`3` 从旧机迁入、`4` 只检测系统与防火墙、`5` 导入加密迁移包 |
| 已安装 | `1` 健康检查、`2` 预览升级、`3` 升级或重新配置、`4` 打开已安装的管理菜单 |
| 首次安装中断 | 有可恢复的记录时，输入 `1` 继续，沿用之前的设置 |
| 升级中断 | 输入 `1` 先恢复原服务，确认状态后可重新升级 |

所有菜单都可以输入 `0` 退出。已有安装或中断时，直接回车也会退出。菜单按本机状态显示，请先看提示再选编号。

**自定义安装示例**　假设你需要默认三个节点、开启 ECH 并部署交互式网站。

1. 选 `2`，依次输入面板域名和节点域名。支持粘贴 `https://panel.example.com/` 这样的首页地址，不接受端口或额外路径。输错或重复时只需重填当前域名。
2. 协议列表中 `*` 标记默认选项，右侧为端口。回车保留 `1,2,9`，也可输入多个编号。只有选择兼容协议才询问 ECH，输入 `y` 开启。
3. 网站选 `3`。面板账号和密码可以分别留空随机生成。密码输入不回显，设置自定义密码时需再输入一次确认。
4. 核对安装清单，确认域名、协议、端口、网站和 ECH。输入 `r` 重填、`n` 取消，或回车开始。此时才安装缺失依赖，检查端口和 DNS，下载并校验组件，最后申请证书、启动服务和验证订阅。

只想看默认清单时可运行以下命令。预览不会安装依赖、申请证书、检查公网连通性或创建服务。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --plan --auto
```

普通用户可把管道右侧的 `bash` 换成 `sudo bash`。希望固定脚本版本时，可将链接中的 `main` 换成已审核的提交 SHA。

<details>
<summary>新系统没有 curl 或根证书？展开复制完整的一行命令</summary>

以下命令先补齐下载工具，再下载并运行默认安装。普通用户可在整行前加 `sudo`。需要自选协议时，去掉末尾的 `--auto`，在菜单选择 `2`。

```bash
bash -c 'set -e; p=(); command -v curl >/dev/null || p+=(curl); if [[ ! -s /etc/ssl/certs/ca-certificates.crt && ! -s /etc/pki/tls/certs/ca-bundle.crt && ! -s /etc/ssl/cert.pem ]]; then p+=(ca-certificates); fi; if ((${#p[@]})); then if command -v apt-get >/dev/null; then apt-get update; apt-get install -y "${p[@]}"; elif command -v pacman >/dev/null; then pacman -S --needed --noconfirm "${p[@]}"; else pm=$(command -v dnf || command -v dnf5 || command -v yum); "$pm" -y install "${p[@]}"; fi; fi; f=$(mktemp); trap "rm -f -- \"$f\"" EXIT; curl -qfsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh -o "$f"; bash "$f" --auto'
```

</details>

### 3. 保存结果并验证

安装完成后，终端会显示完整面板地址、管理员账号和密码、订阅地址以及所选节点的分享链接。

1. 在浏览器打开**带随机路径的完整面板地址**并登录，建议启用双重验证。面板域名根路径仍返回 404。另行打开 `https://节点域名/` 查看网站。
2. 将订阅地址导入客户端。如果客户端没有显示全部协议，可用支持对应协议的客户端单独导入分享链接。
3. 用外部网络分别测试各节点。本地 HTTPS 和端口检查不能确认云安全组已放行 UDP。

初始信息保存在 `/opt/3x-caddy/access.txt`，权限为 `0600`，仅 root 可读。该文件含明文凭据，改密后不会自动更新。请妥善保存，避免将文件、终端截图或订阅链接上传到公开仓库。

## v2 管理菜单

安装或升级后，在 VPS 上运行以下命令。菜单首页显示版本、服务状态、协议、ECH、网站、流量、内存和磁盘余量。普通状态和日志摘要不会显示账号、密码或链接。

```bash
sudo 3x
```

也可以直接执行子命令。管理入口 `/usr/local/bin/3x` 指向同一个 Bash 文件。如果已有同名文件，安装器会保留它，请把下表中的 `sudo 3x` 换成 `sudo bash /opt/3x-caddy/install.sh`。

| 需要做什么 | 命令 |
| --- | --- |
| 查看状态、累计入站流量及资源 | `sudo 3x status` |
| 查看版本或命令列表 | `sudo 3x version`、`sudo 3x help` |
| 显示面板地址、初始凭据与订阅地址 | `sudo 3x info` |
| 获取最新链接和序号 | `sudo 3x links` |
| 显示订阅二维码 | `sudo 3x qr` |
| 显示第一条节点链接的二维码 | `sudo 3x qr 1`，序号以 `3x links` 为准，可能与协议编号不同 |
| 重新选择协议、网站或 ECH | `sudo 3x configure`，使用本机版本，回车沿用原选项 |
| 定位故障 | `sudo 3x doctor` |
| 更换单个域名 | `sudo 3x domain`，按提示选择面板或节点 |
| 导出加密迁移包 | `sudo 3x export`，可加 `--data-only` |
| 运行健康检查 | `sudo 3x check` |
| 检查证书、ECH 并刷新本地链接 | `sudo 3x sync` |
| 检查最新稳定版和变更计划 | `sudo 3x preview` |
| 保留当前配置升级 | `sudo 3x update` |
| 查看最近 60 条服务日志的时间、单元、优先级和事件分类 | `sudo 3x logs` |
| 启动、重启、停止服务 | `sudo 3x service start`、`sudo 3x service restart`、`sudo 3x service stop` |
| 查看迁移指引 | `sudo 3x migrate`，在新 VPS 上使用 `--migrate` |
| 管理备份 | [创建、列出、校验、恢复](#备份与恢复) |
| 预览卸载范围 | `sudo 3x uninstall --plan` |

> [!CAUTION]
> `info`、`links` 和 `qr` 含有访问凭据，请只在私密终端使用。首次生成二维码时会从系统仓库安装 `qrencode`，在本机编码，不上传到二维码网站。若系统仓库没有该包，可直接使用链接。二维码换行时请加宽终端或缩小字号。

`3x check` 检查本机 DNS 能否解析、服务状态、端口监听、数据库完整性、两个域名的源站 TLS、网站内容、面板登录页、原订阅及本地链接。按需检查证书同步、ECH 公开配置和定时器。有异常时返回非零退出码。它通过回环地址请求源站，无法验证公网防火墙、CDN 登录、外部客户端 ECH 握手或代理出口。请再用外部网络测试。

服务停止需要输入 `STOP`。它也会暂停证书同步定时器，启动会按配置重新开启。停止和重启都会中断现有连接。原始日志可按[维护与排错](#维护与排错)查看，公开分享前请自行脱敏。

## 单独更换域名

先把**新域名**的 A 和可用的 AAAA 记录指向当前服务器，签发证书时建议选「仅 DNS」。保留旧记录直到验证完成。升级到 v2.3 后运行 `sudo 3x domain` 或用菜单 16。也可从以下命令中选择一项，将示例域名换成实际值。

```bash
sudo 3x domain panel new-panel.example.com --plan
sudo 3x domain node new-node.example.com --plan
```

`--plan` 核对现有记录、Caddy 站点和新域名解析，展示影响范围。确认解析地址正确后，去掉 `--plan` 再执行，输入大写 `CHANGE`。脚本备份后短暂停服，等待本机 HTTPS 验证通过，再检查面板、端口和订阅。证书签发与验证可能耗时约 5 分钟。切换失败会尝试恢复原服务。脚本不会改动 DNS。

| 更换项 | 切换后要做什么 |
| --- | --- |
| 面板 | 使用新面板域名和原路径登录。账号、密码和订阅网址保留。开启 ECH 的用户请刷新订阅以获取新的公开配置。 |
| 节点 | 网站、订阅和受管节点地址一起变化。面板保持不变。运行 `sudo 3x info` 获取新网址，在客户端替换订阅地址，重新导入单独保存的链接。订阅标识、路径及节点密钥保留。 |

旧域名不会自动跳转。手动添加的入站、额外的主机记录和网页里的绝对网址请自行核对。切换完成后运行 `sudo 3x doctor`，并从外网验证。

## 故障诊断

运行 `sudo 3x doctor` 或打开菜单 18。命令只检查并给出建议，不会重启服务、开放端口或修改解析。检测到异常会返回非零状态。

| 检查项 | 如何理解结果 |
| --- | --- |
| 服务和端口 | 列出缺失的 TCP、UDP 监听、对应服务及日志查询方法。仅回环监听的管理端口不要对公网开放。 |
| DNS | 分别检查两个域名的系统解析。地址与本机接口不符时会提示，CDN、NAT 也会产生这种情况。 |
| 证书 | 检查源站 TLS、7 天内到期提醒、UDP 证书与私钥、同步定时器。 |
| 订阅 | 区分无响应、HTTP 权限或路径错误、上游错误、内容解码失败、缺失协议、ECH 配置及本地缓存差异。 |

已有服务异常时仍可用 `sudo 3x logs` 查看摘要。分享日志前请遮盖凭据、订阅路径和节点链接。

## 系统兼容性

| 发行版 | 包管理器 | 验证范围 |
| --- | --- | --- |
| Debian 12、13 | APT | 12 的 amd64 和 arm64，13 的 amd64 |
| Ubuntu 22.04、24.04 LTS | APT | amd64，24.04 另测 systemd 升级与回滚 |
| Rocky Linux 9、10 | DNF | amd64 |
| AlmaLinux 9、10 | DNF | amd64 |
| CentOS Stream 9、10 | DNF | amd64，仅支持 Stream |
| Fedora 常规版本 | DNF / DNF5 | amd64，测试时 `fedora:latest` 为 Fedora 45 |
| Arch Linux | Pacman | amd64，测试镜像 `archlinux:base` |
| Armbian（Debian 或 Ubuntu 基础） | APT | ARM64 用户空间，见[版本与测试](#版本与测试) |

- 需要 **Bash 5+、运行中的 systemd、64 位用户空间和 root 权限**。安装器按 `x86_64` 或 `aarch64` 下载对应的 amd64 或 arm64 程序包。表中的测试覆盖不代表所有架构和板型都已实测。32 位 ARM、RISC-V、Alpine、OpenWrt、CentOS Linux 及不可变 Fedora Atomic 系统不在支持范围内。
- 安装、恢复和升级时会读取系统发行版信息，按发行版选择可用的包管理器。RPM 系优先使用 `dnf`，也可识别 `dnf5` 和兼容的 `yum`。脚本会复用已安装的工具，包括可用的 `curl-minimal`，只对缺少的依赖调用包管理器。
- [Armbian](https://docs.armbian.com/) 还会检查 `/etc/armbian-release`。开发板部署同样需要满足公网访问条件。若开发板位于路由器后，请把实际使用的 TCP 和 UDP 端口分别转发至板上。只有内网地址时不能直接使用本项目的公网证书流程。
- Arch 使用 `pacman -S --needed`，不会单独刷新软件数据库或自动升级整台机器。出现包版本过期或镜像 404 时，按 [Arch 系统维护指南](https://wiki.archlinux.org/title/System_maintenance#Partial_upgrades_are_unsupported) 检查镜像并完成 `pacman -Syu` 后再安装。
- 脚本保留 SELinux 策略。如果处于强制模式且遇到服务启动或文件访问失败，请结合 `journalctl` 和系统审计日志检查拒绝记录。

### 只读检测系统和防火墙

在准备部署的服务器上执行以下命令，无需输入域名。检测本身不安装软件、不重启服务、不修改防火墙。建议以 root 运行，普通用户可能无权读取规则。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --detect
```

在检测命令后追加 `--protocols 1,2,9` 可以同时列出这组协议需要的端口。检测输出中的包管理器名称取自本机可用命令，部分系统上的 `dnf` 实际指向 DNF5。

检测优先检查 firewalld 和 UFW 的运行状态。没有活动的前端管理器时，再查看 nftables 入站钩子、IPv4 / IPv6 的 iptables 规则以及相关 systemd 服务。为避免把同一套规则重复报告为多个防火墙，不会枚举已识别管理器的所有后端。

**检测结果不能证明公网端口可达。** 没有查询工具或权限不足时会提示无法确认。安装和升级时按所选协议列出需要放行的 TCP、UDP 端口，请同时核对主机防火墙、云安全组和路由器转发，保留 SSH 端口。默认不添加、删除或重载规则。

## 更换 VPS 一键迁移

在**空白新 VPS** 上运行一条命令，按提示连接旧机。脚本从旧机读取两个域名、面板数据库和网站。新机检查通过后，再将两个域名解析到新 IP，无需重新创建用户或替换客户端订阅。

### 迁移前

- 旧机使用本项目 v2.0 或更高版本，安装已完成，两个域名的源站证书有效。v2.3.0 支持源组件为 3X-UI 3.12.0、Caddy 2.11.9 的安装。v2.0.0 用户可以直接迁移。SSH 迁移时旧机无需预装迁移工具。
- 新机需满足[系统要求](#系统兼容性)，且没有已有的 3X-UI、Caddy 或本项目安装。先按原协议放行相应端口，保持 SSH 可用。两端要有足够的临时空间，旧机使用 `/var/tmp`，新机使用 `/opt` 和 `/var/lib`。
- 选择 SSH 迁移时，新机必须能通过 SSH 登录旧机，支持 root 或能通过 `sudo -n` 执行 Bash 的用户。可使用 SSH 密钥或旧机已允许的密码认证。请通过云控制台等可信渠道核对旧机 SSH 主机密钥指纹。只在你信任的两台主机之间迁移。
- 建议先在旧机执行 `sudo 3x check`，必要时用 `sudo 3x backup` 留一份备份。迁移期间暂停面板管理、网站编辑和升级操作。

### 迁移预检

SSH 迁移和加密包导入都会在部署前自动预检。想先检查一次，可在空白新机运行以下任意一条命令。请使用本项目发布的 [install.sh](https://github.com/YANGuuui/3x-ui-xhttp-caddy/releases/latest/download/install.sh)。

```bash
sudo bash install.sh --migrate --from root@192.0.2.10 --ssh-port 2222 --plan
sudo bash install.sh --import /root/migration.gpg --plan
```

预检会接收完整快照或解密文件，使用临时目录核对清单摘要、组件版本、数据库、受管入站、网站、磁盘和端口。随包组件还会校验架构对应的 SHA-256。预检不安装缺失依赖、不部署服务、不修改 DNS。缺依赖时按提示补齐再试。正式 SSH 迁移会重新取快照。

### 离线迁移

两台 VPS 无需互相登录。旧机先升级到 v2.3，然后运行以下命令。

```bash
sudo 3x export
```

按提示两次输入独立强口令，至少 12 字节。GnuPG 以 AES-256 加密，输出文件位于 `/var/backups/3x-caddy/export-*/migration.gpg`。包内含密码记录、私钥和订阅，口令请分开保管。只导入自己从可信服务器导出的文件。迁移完成后妥善保管或删除临时副本。

将加密包和同一发布版的 `install.sh` 安全复制到新机，例如放在 `/root`。在新机运行以下命令，输入导出口令。

```bash
sudo bash /root/install.sh --import /root/migration.gpg
```

- **同架构**默认在旧机联网下载并校验 3X-UI 和 Caddy 组件，随数据一起打包。新机已备齐系统依赖、GnuPG、CA 信任库，且源站证书仍有效时，导入无需访问 GitHub。系统依赖不在包中，完全断网前请通过预检确认环境。
- **跨架构或旧机无法访问 GitHub** 可用 `sudo 3x export --data-only`。此模式只带数据，新机需要联网获取对应架构的组件。缺少 GnuPG 时，正式操作会尝试使用系统包管理器安装。
- 部署后比对面板账号和密码记录、客户身份及额度、入站设置、主机地址、订阅信息、Caddyfile 和网站文件，并检查客户和入站流量没有回退。校验失败会尝试清理本次创建的服务。请等到显示迁移完成后再[切换 DNS](#确认结果并切换-dns)。

### SSH 在新机执行

以 root 身份运行，输入旧机 IP 或 `用户名@IP`，再输入旧机 SSH 端口（默认 22）。首次连接按 SSH 提示核对主机指纹。如使用密码登录，在 SSH 提示时输入，命令行中不要填写密码。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --migrate
```

也可以直接指定旧机和端口。以下 IP 仅为示例，请替换为旧机的实际地址。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --migrate --from root@192.0.2.10 --ssh-port 2222
```

旧机 v2.1 及以上的 `sudo 3x migrate` 只显示指引。实际操作在新机发起。不要在新机先执行普通安装。若下载脚本后本地运行，使用 `sudo bash install.sh --migrate`。

| 内容 | 处理方式 |
| --- | --- |
| 账号、密码、双重验证、面板与订阅路径、所有客户、流量和额度 | 使用 SQLite 在线快照复制完整面板数据库，沿用实际登录凭据，包括手动改过的密码 |
| 节点、密钥和网站 | 保留入站、UUID、REALITY 密钥、传输路径、Caddyfile、已部署的网站文件及手动修改 |
| TLS、ECH | 复制 Caddy 数据、证书、私钥和 ECH 配置，通过 SSH 或加密包传输。请保护好两台服务器 |
| 安装程序和系统服务 | 校验随包组件或按目标 CPU 架构下载并校验组件，用新机服务账号重建文件权限、程序链接和 systemd 单元 |
| 不在迁移范围内 | 历史备份目录、系统账号、SSH 密钥、防火墙、云安全组、DNS、系统日志及项目目录外的自定义文件。硬编码旧 IP 的手动配置请自行核对 |

### 确认结果并切换 DNS

1. 等待脚本提示迁移完成。脚本校验文件摘要、数据库、端口、首页、面板及订阅，并通过回环地址检查原域名 HTTPS。此时公网流量仍可留在旧机。
2. 把面板域名和节点域名的 A 记录指向新 VPS。同步更新 AAAA，若新机没有可用 IPv6，请删除旧 AAAA。面板使用 CDN 时更新源站地址。节点域名继续使用直连解析。
3. DNS 生效后在新机运行 `sudo 3x check`，从外网登录原面板、刷新原订阅，逐一验证节点和网站。确认旧机不再接收流量后才停用旧服务。两台机器同时持有访问凭据，退役时请妥善处理旧机及备份。

> [!IMPORTANT]
> 迁移是一次快照。旧机保持在线，快照后新增的流量、账号修改及网站编辑不会自动合并。切换期间请避免两端同时修改数据。迁移失败时不要切换 DNS。若已切换且需要回退，可先把 DNS 指回仍在运行的旧机，再核对两边的数据差异。

脚本拒绝覆盖已有安装。遇到传输损坏、组件版本不匹配、自定义软链接或特殊文件会停止。目标机部署失败时会尝试撤回本次创建的服务和目录，旧机不卸载、不重置。若进程被强制终止，请先核对目标机残留文件和服务。不要对旧机执行卸载来解决新机报错。

## 已安装用户升级

适用于本仓库脚本已完成的安装，包括尚无网站或 ECH 选项的早期版本。在原服务器用 root 执行，下列命令任选一条。普通用户可把管道右侧的 `bash` 换成 `sudo bash`。

**一键升级，保留当前选择**

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --update --auto
```

旧版首次迁移会重新校验并部署组件，短暂重启服务。升级到 v2 后，日常使用以下命令。预览只读取当前配置和目标版本。

```bash
sudo 3x preview
sudo 3x update
```

`3x update` 和本机 `--update` 入口从 [GitHub Releases](https://github.com/YANGuuui/3x-ui-xhttp-caddy/releases/latest) 获取最新稳定版，先比对同一发布页的 `SHA256SUMS`，再运行安装器。校验可发现下载损坏，信任来源仍是该 GitHub 仓库。上面的远程命令直接使用 `main` 分支。

- 组件版本和本机文件摘要一致时复用现有组件，跳过组件包下载。配置和服务单元也一致时，无变化就退出，仅脚本变化则原子替换管理脚本。这两种情况都不重启服务或生成完整备份。
- 组件、协议、ECH、服务单元变化或明确指定网站时，会先预检、检查磁盘空间并建立完整备份，然后切换配置。请避开使用高峰。
- 原命令仍然可用，去掉 `--auto` 可交互调整配置。

```bash
sudo bash /opt/3x-caddy/install.sh --update --auto
```

**交互升级，可重新选择协议、网站和 ECH**

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --update
```

回车保留当前选择。提交前会列出要保留、重新启用、新增和停用的协议及目标端口。升级会短暂重启面板和 Caddy，建议避开高峰时段。

**只预览变更**，例如切换到 XHTTP、Hysteria2、REALITY，部署色纸并开启 ECH。预览读取原安装信息，不替换文件或重启服务。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --update --plan --protocols 1,2,9 --site docs --ech
```

**按指定选项升级**，未指定的设置沿用现状。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --update --auto --protocols 1,2,9 --site docs --ech
```

### 原配置如何处理

| 项目 | 升级行为 |
| --- | --- |
| 程序版本 | 使用当前执行的安装器所固定并校验的 3X-UI、Xray 和 Caddy 版本。版本号可能与上游最新发布不同。 |
| 账号和订阅 | 沿用原数据库、现用密码、双重验证设置、面板路径、客户身份和订阅地址。不会把 `access.txt` 里的初始密码写回数据库。 |
| 协议 | `--protocols` 是升级后要启用的完整编号列表。保留原入站的 UUID、路径、密钥和流量记录。未选的受管入站会停用，重新勾选可复用。新增协议绑定初始订阅。 |
| 网站 | 省略 `--site` 会保留原目录和手动编辑。指定网站会整体替换公开目录，即使选择同款也会重新部署。使用 `--site none` 关闭，或 `--site custom --site-dir /srv/my-site/dist` 导入新内容。 |
| ECH | `--ech` 开启，`--no-ech` 关闭。省略时沿用当前选择。如果移除了所有支持 ECH 的协议，脚本自动关闭 ECH。 |
| 域名 | 读取原来的两个域名，不修改 DNS 或 CDN。升级无需再次输入域名。 |

**升级后在客户端刷新原订阅**。若新增了端口，还需在云安全组及主机防火墙放行。使用同一入站的其他客户也会受停用或 ECH 设置变更影响，新增协议不会自动分配给面板里额外创建的客户。

### 备份与恢复

一次完整备份包含程序、网站、数据库、密钥、证书和 systemd 单元，保存在仅 root 可访问的 `/var/backups/3x-caddy/`。备份未加密，请勿放到网站目录或上传公共仓库。创建备份时会短暂停服以复制一致的数据库，请预留下载、解压和完整备份所需的磁盘空间。

```bash
sudo 3x backup
sudo 3x backups
```

从列表中复制完整名称，例如 `manual-AbCd123456`。先校验，再按需恢复，以下示例需换成你的备份名。

```bash
sudo 3x verify manual-AbCd123456
sudo 3x restore manual-AbCd123456
```

- **保留策略** 每次完整升级成功后保留最近 3 份带校验清单的普通自动备份。手动备份、卸载备份和没有清单的旧版备份不自动清理。旧版无清单备份仅供手动处理。
- **恢复范围** 仅用于同一台服务器上仍能识别的安装。输入 `RESTORE` 后先备份当前状态，再恢复选定版本的程序和数据。恢复点之后的密码、节点修改和流量记录也会回退。恢复到没有管理菜单的旧版时，请重新运行上方一键升级命令获取 `3x`。
- **完整性** 恢复前比对文件 SHA-256 清单及链接记录。若校验失败，请改选另一份备份。备份与清单在同一台服务器上，请另存一份受保护的异地副本，以应对服务器丢失。
- 新增协议时，通过 3X-UI 自带的命令行工具创建临时管理令牌，用于本机面板 API，设置 10 分钟有效期，使用后删除。脚本不要求输入面板密码。
- 下载或配置预检失败时，原服务继续运行。升级中出现错误时脚本尝试自动回滚。如果断电或进程被强制终止，再运行一次升级命令会先恢复原服务，恢复后再执行升级。首次安装中断才使用 `--resume`。
- 脚本通过原安装记录和受管入站标签识别配置。手动更改过数据库目录、面板或订阅路径、外部主机等信息时，若不能可靠识别会停止。涉及路由变化时，检测到手写 Caddyfile 也会停止以保护自定义内容。请勿删除旧数据库后重新安装。

### 安全卸载

先运行 `sudo 3x uninstall --plan` 查看范围。确认无需继续运行服务后执行 `sudo 3x uninstall`，输入大写 `UNINSTALL` 才会开始。

卸载会先建立并校验完整备份，再移除本项目的服务、专用账号、管理入口及 `/opt/3x-caddy`、`/var/lib/3x-caddy`，包括当前数据库、证书和自定义网站。所有备份保留在 `/var/backups/3x-caddy/`，系统软件包、DNS 和防火墙规则保持不变。卸载后管理命令也会移除，保留的文件供手动恢复使用。若只是临时停用，请使用 `sudo 3x service stop`。

## 选择网站

在空白服务器上选择 `2` 自定义安装后，在网站菜单输入 `1` 到 `5`。直接按回车或使用 `--auto` 默认发布「山邮」。指定 `--site` 后跳过网站菜单。体积按部署后的文件合计，首屏实际传输量随压缩、图片懒加载和浏览器缓存而变化。

| 编号 | 类型与源码 | 参数 | 体积 | 可用功能 |
| --- | --- | --- | --- | --- |
| 1 | [山邮 · 个人博客](sites/blog) | `blog` | 约 10 KB | 原创山湖插画、四季手记、文章索引，无需 JavaScript |
| 2 | [远地点 · 摄影画廊](sites/gallery) | `gallery` | 约 2.34 MB | 10 张阿波罗 11 号照片、分类、放大、键盘翻页、原图入口 |
| 3 | [色纸 · CSS 实验手册](sites/docs) | `docs` | 约 14 KB | 调整渐变、圆角、阴影，预览样式、收藏配方、复制和导出 CSS |
| 4 | 自定义静态目录 | `custom` | 取决于文件 | 从服务器上的公开目录复制 HTML 和静态资源 |
| 5 | 关闭网站 | `none` | 0 | 节点域名根路径返回 404，订阅和已选协议仍可用 |

| [山邮](previews/blog.jpg) | [远地点](previews/gallery.jpg) | [色纸](previews/docs.jpg) |
| --- | --- | --- |
| [![山邮首页，湖畔插画与手记列表](previews/blog.jpg)](previews/blog.jpg) | [![远地点的静海来信影像索引](previews/gallery.jpg)](previews/gallery.jpg) | [![色纸的实时样式预览与参数编辑器](previews/docs.jpg)](previews/docs.jpg) |

三款网站共用节点域名的 HTTPS，无需额外域名、端口、数据库或 Node.js。内置页从本机加载样式、脚本和图片。画廊与 CSS 工具的交互需要浏览器启用 JavaScript。色纸的收藏保存在当前浏览器，清理站点数据会移除配方，可提前导出 CSS。

### 指定网站安装

以下命令任选一条，在全新服务器执行。每条只需要再输入两个域名。可在同一行追加 `--ech` 或 `--protocols 1,2,9` 等参数。

```bash
# 摄影画廊
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --auto --site gallery
```

```bash
# 交互式 CSS 工具与属性指南
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --auto --site docs
```

```bash
# 关闭网站
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --auto --site none
```

### 使用自己的网站

在服务器上准备好可信的静态构建产物，如 `/srv/my-site/dist/index.html`。只把准备公开的资源放进这个目录。菜单选 4 后输入目录的绝对路径，或使用以下命令。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --auto --site custom --site-dir /srv/my-site/dist
```

- 目录根部必须有非空的 `index.html`。允许 HTML、CSS、JS、JSON、常见图片、音视频、字体、PDF 等静态文件。含隐藏项、符号链接、硬链接或不支持的文件类型时会停止安装。请勿使用源码仓库、用户主目录或包含凭据的目录。文本和 JSON 文件同样会公开。
- 网站和订阅同源，请只发布可信内容。自定义站点只提供文件访问，不执行 PHP 或其他后端代码。前端路由建议使用哈希模式，未匹配的路径返回 404。
- 安装时将选定网站复制到 `/opt/3x-caddy/www/`，不会持续同步原目录。修改已部署的网页无需重启 Caddy。例如编辑 `sudoedit /opt/3x-caddy/www/index.html`。新增文件需允许 `tx-caddy` 读取，备份请放在公开目录外。
- 内置站点按固定提交下载所选文件，每个文件均校验 SHA-256。下载失败时请检查服务器能否访问 `raw.githubusercontent.com`。自定义和关闭选项无需下载网站素材。中断后执行 `--resume` 将沿用已保存的选择和文件。

**图片来源**　「远地点」选用 NASA 的 [阿波罗 11 号影像](https://www.nasa.gov/wp-content/uploads/static/history/alsj/a11/images11.html)，原始扫描来自 [Lunar and Planetary Institute](https://www.lpi.usra.edu/resources/apollo/)。网页使用 WebP 版本，底片编号与文件名对应，查看器可打开原图。本站为独立整理。如需另作他用，请参阅 [NASA 图像使用说明](https://www.nasa.gov/nasa-brand-center/images-and-media/)。

## DNS 检测和自动重试

新安装先使用系统解析器查询两个域名。遇到空结果、内网地址或两个域名没有共同 IP 时，脚本最多尝试 **6 轮**，每轮之间等待 **10 秒**，查询耗时另计。

从第 **3** 次连续失败开始，脚本还会向 Cloudflare 公共 DNS（`1.1.1.1`，通过 HTTPS）查询两个域名的 A 和 AAAA 记录。只有两者存在共同公网地址，且复核返回的所有地址都在本机网卡上时，才允许通过备用检查继续安装。脚本不会修改系统 DNS 或域名记录。NAT 服务器的网卡上可能没有对应公网地址，此时请等系统 DNS 正常解析后再试。

DNS 检查失败不会触发 ECH。若系统解析返回的地址与本机网卡不一致，脚本会提示核实，兼容使用 NAT 的服务器。请自行确认两个域名确实指向该 VPS。自定义安装在重试耗尽后可选择重新检测、修改域名或退出。快速安装会退出并提示修正记录后再试。

## 可选 ECH（实验功能）

交互模式选择至少一个经 Caddy 转发的 TLS 节点后，会出现 ECH 开关。输入 `y` 开启，回车关闭。`--auto` 默认关闭。只填两个域名并启用 ECH 可执行以下命令。

```bash
curl -fsSL https://raw.githubusercontent.com/YANGuuui/3x-ui-xhttp-caddy/main/install.sh | bash -s -- --auto --ech
```

- **适用范围**为编号 1、4、5、6、7。Hysteria2、TUIC、Shadowsocks 和 REALITY 的配置不变。仅选直连协议时，显式传入 `--ech` 会提示不支持。`--no-ech` 可跳过询问并保持关闭。
- **可见信息**包括服务器 IP 和作为外层 SNI 的面板域名。仅当客户端成功协商 ECH 时，节点域名才会在握手中受到保护。DNS 查询仍可能暴露域名，ECH 不保证连接可用。
- **客户端要求**为 TLS 1.3 和能导入 `ech` 参数的客户端。Caddy 管理密钥，3X-UI 通过订阅分发公开配置。无需 Cloudflare API 令牌、额外域名或 CDN。没有发布 DNS HTTPS 记录，因此普通浏览器不会自动启用 ECH。部分客户端可能忽略 `ech` 参数，连接成功不等于 ECH 已生效。
- **密钥轮换**由 `tx-cert.timer` 每小时检查。Caddy 轮换密钥后，脚本以 `tx-panel` 的身份更新本次安装创建的 SQLite 主机记录，仅匹配仍保留旧配置的行。更新后会重启面板，可能短暂中断连接。建议客户端每天刷新订阅。v2 会重新获取并校验订阅，自动刷新 `access.txt` 中的链接，保留前四行初始记录。客户端里单独保存的链接仍需重新导入。可用 `sudo 3x sync` 手动同步，随后运行 `sudo 3x check` 检查。

已有服务器可通过 `--update --ech` 或 `--update --no-ech` 调整 ECH。`--resume` 会沿用首次安装时的选择。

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
    C -->|节点域名的其余路径| W["静态目录 www 或 404"]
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
| 首页返回 404 或 403 | 确认访问的是节点域名，检查 `/opt/3x-caddy/site`、`www/index.html` 和目录读取权限。选择 `none` 时首页应为 404。 |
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

程序和初始记录保存在 `/opt/3x-caddy`，数据库和证书状态保存在 `/var/lib/3x-caddy`，服务文件在 `/etc/systemd/system`。备份时注意保护密钥和凭据。面板和 Caddy 使用独立的非 root 账号运行，需要系统管理权限的面板功能可能受限。已有安装请使用 `--update`，快速安装命令会拒绝覆盖。

## 版本与测试

跨发行版测试在一次性 Linux 容器中安装依赖、创建服务账号和生成 systemd 单元，再用非特权账号启动实际的 3X-UI、Xray 和 Caddy，检查 HTTPS 首页、三条默认订阅链接及 REALITY 传输。容器中未将 systemd 作为 PID 1 运行。防火墙测试在独立网络命名空间用真实 nftables 和 iptables 规则检查识别结果及规则完整性，并用模拟输出覆盖 UFW、firewalld、IPv6 和无法查询的场景。

Armbian 测试从 [Orange Pi 5 官方镜像所在的 Armbian 发布页](https://github.com/armbian/os/releases/tag/26.8.0-trunk.400) 下载最小镜像并核对 SHA-256，在 ARM64 运行器上提取并测试其 Debian 用户空间。未启动板载内核，未验证实体开发板的固件、网卡或 NAT。

一次性 Ubuntu 虚拟机先以 3X-UI 3.11.0 和 Caddy 2.11.8 安装 XHTTP、Hysteria2 并修改面板凭据，再升级到 3.12.0 和 2.11.9，验证原账号、订阅和入站保留。随后测试 TUIC 增减、九种协议、脚本单独更新、ECH 轮换、手动编辑网站、备份损坏拒绝、手动恢复、自动回滚、强制中断恢复和完整卸载。迁移测试用临时 SSH 密钥通过本机回环导出，再将同一份数据导入清空后的测试环境，比对账号、完整链接、证书、ECH 及网站，另测损坏传输和部署失败后的清理。另测 SSH 与加密包预检、错误口令、禁止组件下载的恢复、迁移后文件不一致、服务停止时的故障诊断、切换中断回滚及分别更换面板和节点域名。域名测试使用本机解析和测试证书。卸载后用两个域名全新安装 v2，再检查菜单和健康状态。此测试仅供隔离的 CI 运行，会更改服务和删除测试数据。

安装器固定使用 [3X-UI v3.12.0](https://github.com/MHSanaei/3x-ui/releases/tag/v3.12.0) 和 [Caddy v2.11.9](https://github.com/caddyserver/caddy/releases/tag/v2.11.9)，按 CPU 架构校验官方发布包的 SHA-256。安装器通过 CLI 初始化空数据库，写入 bcrypt 密码哈希及本机订阅配置，再调用面板 API 创建入站、外部地址和客户端。分享链接来自面板生成的订阅。

[GitHub Actions](https://github.com/YANGuuui/3x-ui-xhttp-caddy/actions) 在 Ubuntu 上执行静态检查、511 种非空协议组合测试以及默认、全选、单独 TUIC、单独 REALITY 的本地 HTTPS 订阅测试。五种网站模式分别检查首页状态、静态内容、面板与安装文件隔离，以及订阅能否正常获取。测试还会从订阅解析 REALITY 参数，使用生成的入站配置验证 Vision 的 HTTPS 传输。集成测试使用临时数据库和本地证书，只监听回环地址。公网证书签发、宿主机 systemd 服务和云防火墙仍需在实际 VPS 验证。

```bash
bash -n install.sh
shellcheck -S warning install.sh
bash tests/platform.sh
# 包含安装引导、输入纠错、端口冲突和管道终端交互检查
bash tests/test.sh
bash tests/loopback.sh
bash tests/loopback.sh all 0 docs
bash tests/loopback.sh 3 0 custom
bash tests/loopback.sh 9 0 none
# ECH 握手、密钥轮换和订阅更新测试，测试端需要 Go 1.23+，安装服务器无需 Go
bash tests/loopback.sh all 1 gallery
```
