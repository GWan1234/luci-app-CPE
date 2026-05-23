# luci-app-CPE

基于 `luci-app-hnxt` 重构的 CPE WireGuard 客户端，支持**打包时**通过 `env` 为不同服务商定制参数。

## 版本号规则

`CPE_PKG_VERSION` 为 **10 位数字**：

| 位 | 含义 |
|----|------|
| 前 8 位 | 日期 `YYYYMMDD` |
| 后 2 位 | 当日构建序号 `00`–`99`，同一天内递增 |

示例：`2026052300`（2026-05-23 第 1 次）、`2026052301`（同日第 2 次）。**换日期后从 `00` 重新开始**，不要延续前一日序号。

自动更新 manifest 中的 `version` 字段须遵守同一规则。

## 为服务商定制

1. 复制整个 `luci-app-CPE` 目录（或只改 `env`）
2. 编辑根目录 **`env`** 中的变量，例如：

```makefile
CPE_PKG_NAME=luci-app-CPE-vendorA
CPE_DEFAULT_URL=https://cpe.vendor-a.com
CPE_VPNAME=cpe
CPE_LUCI_MENU=VendorA VPN
```

3. 编译安装：

```bash
make package/luci-app-CPE/compile V=s
# 或按你 SDK 中 custom_packages 路径
```

## 配置层级

| 层级 | 文件 | 说明 |
|------|------|------|
| 打包默认 | `env` → `/usr/share/cpe/defaults.sh`（**非敏感**） | 不含 ZT 网络 ID、Token、账号密码 |
| 敏感数据 | UCI + U-Boot | `url`、`cpe_user`/`cpe_pass`、`cpe_maint_token` |
| ZeroTier | **仅** `/etc/config/zerotier` | `network_id` 由注册 API 写入；**不**在 env 固化 |

脚本启动：`. /usr/share/cpe/defaults.sh` → `cpe-cred sync` → `cpe-url get`。

### 账号密码持久化

- `cpe-cred sync`：UCI ↔ U-Boot（`cpe_user` / `cpe_pass`），**不写** `/etc/cpe.env`
- UCI 为空时从 U-Boot 回填 UCI

### 云端 URL 设置

- 仅通过 LuCI URL 参数设置（界面不展示），写入 **U-Boot**（`fw_setenv url`）与 UCI，重启不丢失。
- 访问即保存并跳转：
  `/cgi-bin/luci/admin/cpe/config?url=https://cpe.gogogofuture.com`
- 命令行：`fw_printenv url` / `cpe-url get` / `cpe-url set https://...`

### 自动更新（方案 B）

`env` 中默认开启：`CPE_AUTO_UPDATE=1`，`CPE_UPDATE_CHECK_SEC=3600`（由 `cped` 累计触发）。

云端需提供 manifest（示例 `GET /software/cpe/version.json`）：

```json
{
  "version": "2026052300",
  "url": "/software/cpe/luci-app-CPE_2026052300_all.ipk",
  "sha256": "abcdef..."
}
```

流程：`cpe-update check` → 下载 ipk → `cpe-kill`（仅杀进程）→ `opkg install` → postinst 同样 `cpe-kill` 后 `start`。新 `cpe` 启动后若 API 未变且 WG 仍在，`_check_config` 跳过重建，**VPN 不断线**。

关闭自动更新：打包时设 `CPE_AUTO_UPDATE=0`。

## 主要 env 变量

见 [`env`](env) 文件内注释分组，常用项：

- `CPE_DEFAULT_URL` — 云端 API 根地址（默认进 UCI；运行时 `fw_setenv url`）
- `CPE_VPNAME` — WireGuard 接口名（与看门狗、init 一致）
- `CPE_LAN_BRIDGE` / `CPE_DNS_HIJACK_TO` — DNS 劫持
- `CPE_LUCI_MENU` — LuCI 菜单标题
- `CPE_ZT_UCI_SECTION` — ZeroTier 维护网 UCI 段名（默认 `cpe_maint`）
- `CPE_MAINT_REPORT_PATH` — 维护网注册 API 路径（默认 `/api/v1/cpe/register`）

## 路由 / DNS / 防火墙

| `tunnelall` | `dnsleak` | 路由 | dnsmasq |
|-------------|---------|------|---------|
| 0 | 0 | **策略路由表** + `ip -batch` 加载 `/etc/cpe_chnroutes` → WAN | 国内外分流（本地 + API DNS + cpe_chnroutes） |
| 1 | * | 仅 VPN `0.0.0.0/1` + `128.0.0.0/1` | 仅 API 下发的远程 DNS |
| 0 | 1 | 同分流路由 | 仅 API 下发的远程 DNS（防 DNS 泄露） |

- **分流模式**使用独立路由表（默认 `table 100 / cpe_cn`）+ `ip rule` + `ip -batch route replace`，国内路由不写入主表，避免与 netifd 冲突。
- 国内前缀文件 **`/etc/cpe_chnroutes`**：`cpe` **每次启动**经 `{base_url}/api/v1/cpe/chnroutes` 取下载地址并更新一次（`stop`/重启后再更新）；服务端 `.env` 配置 `CPE_CHNROUTES_URL`。
- **单实例进程锁**：`flock` + `/tmp/cpe.pid`（主循环）、`/tmp/cped.pid`（看门狗）；`cpe status` / `cped status` 可查看。
- **云端 API 解析**：优先经国内 DoH（阿里 `223.5.5.5` / 腾讯 `119.29.29.29` 纯 IP + `curl --resolve`），避免本地 DNS 配错导致连不上 `base_url`；`cpe-dns-probe doh <host>` 可测试。
- **`/etc/resolv.conf` 守护**：`cpe-resolv-guard` 在 `cped`/`cpe` 循环中检查；若 `nameserver` 为 `127.0.0.1` 则改为 WAN DHCP DNS，否则 `180.76.76.76`，防止 DNS 黑洞。
- VPN 接口加入 **`CPE_FIREWALL_ZONE`**（默认 `wan`），不再使用 `zone[1]`。
- DNS 片段化配置，不覆盖整机 `/etc/dnsmasq.conf`。
- VPN 健康检查：`wg latest-handshakes` 超时（`CPE_WG_HANDSHAKE_MAX_AGE`）。

## ZeroTier 维护网络

- **不在 env 固化 network_id**；`cped` 周期调用 `cpe-maint-report`：
  1. 向 `{base_url}/api/v1/cpe/register` 用账号密码 + `node_id` 领取 `network_id` 并写入 UCI
  2. `cpe-zerotier` 加入该网络
  3. 获得 ZT IP 后再次注册，上报完整信息（Central 校验 + 入库）
- **不写入** `network` / **不加入** `firewall` zone（脚本会持续剔除 `zt*`）
- **不在** luci-app-CPE 界面显示；服务端在 `.env` 配置 `ZT_NETWORK_ID`

## 相对 hnxt 的改进

- 统一 `vpname`（主进程、看门狗、init 均读 env/UCI）
- API 请求使用 `jq` 构造 JSON，避免密码特殊字符破坏请求
- `server` 数组正确 `json_select 1`
- 运行状态检测进程/接口，而非仅 `enable` 键是否存在
- 配置页改为手动「验证账号」，避免每次打开页面都请求 API
- **无感自动更新**（方案 B）：`cped` 定时拉 manifest，校验 sha256 后 `opkg` 安装；`cpe-kill` 结束进程，**不** `cpe stop`，VPN 隧道保持
- 声明 `DEPENDS`：`curl` `jq` `wireguard-tools` 等

## LuCI 菜单

默认：`服务` → **CPE**（名称由 `CPE_LUCI_MENU` 决定）

路径：`/cgi-bin/luci/admin/cpe/config`
