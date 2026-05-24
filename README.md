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
CPE_DEFAULT_USERNAME=oem_user
CPE_DEFAULT_PASSWORD=oem_pass
```

3. 编译安装：

```bash
make package/luci-app-CPE/compile V=s
```

## 配置层级

| 层级 | 文件 | 说明 |
|------|------|------|
| 打包默认 | `env` → `/usr/share/cpe/defaults.sh`（**非敏感**） | 不含 ZT 网络 ID、账号密码 |
| 敏感数据 | UCI + U-Boot | `url`、`cpe_user`/`cpe_pass`（**明文**，导出配置或 dump flash 有风险） |
| ZeroTier 身份 | U-Boot + UCI | `cpe_zt_secret`（`identity.secret` 全文，刷机/恢复出厂后 **Node ID 不变**） |
| ZeroTier 维护网 | UCI `join` + UCI `cpe.zt_network` + U-Boot `cpe_zt_network` | 预置 `CPE_ZT_NETWORK=2029c7e47582cf45`；**仅 network_id 变化时**写 U-Boot |
| ZeroTier 身份 | UCI `secret` + U-Boot `cpe_zt_secret` | `cpe-zt-identity sync` |

脚本启动：`. /usr/share/cpe/defaults.sh` → `cpe-cred sync` → `cpe-zt-identity sync` → `cpe-url get`。

### 账号密码持久化

- `cpe-cred sync`：UCI ↔ U-Boot（`cpe_user` / `cpe_pass`），**仅在值变化时** `fw_setenv`，避免 Flash 磨损
- UCI 为空时从 U-Boot 回填 UCI

### 云端 URL 设置

- 通过 LuCI URL 参数设置（界面不展示），写入 **U-Boot**（`fw_setenv url`）与 UCI：
  `/cgi-bin/luci/admin/cpe/config?url=https://cpe.gogogofuture.com`
- 命令行：`fw_printenv url` / `cpe-url get` / `cpe-url set https://...`

### 自动更新（方案 B）

`env` 中默认开启：`CPE_AUTO_UPDATE=1`，`CPE_UPDATE_CHECK_SEC=3600`（由 `cped` 累计触发）。

云端 manifest 示例 `GET /software/cpe/version.json`：

```json
{
  "version": "2026052416",
  "url": "/software/cpe/luci-app-CPE_2026052416_all.ipk",
  "sha256": "abcdef..."
}
```

流程：`cpe-update check`（`flock` 单实例）→ 下载 ipk → `cpe-kill` → `opkg install` → postinst 仅 repair UCI + 启服务（**<5s**）；校时/ZT/API 由 cped 首次循环完成。

## 主要 env 变量

见 [`env`](env) 文件内注释，常用项：

- `CPE_DEFAULT_URL` — 云端 API 根地址
- `CPE_WG_ENDPOINT_PORT` — API 未返回 port 时的默认 WG 端口（默认 **2049**）
- `CPE_CHNROUTES_REFRESH_SEC` / `CPE_CHNROUTES_RETRY_SEC` — 国内路由表刷新与失败重试间隔
- `CPE_ZT_UCI_SECTION` — ZeroTier 维护网 UCI 段名（默认 `cpe_maint`）

## 路由 / DNS / 防火墙

| `tunnelall` | `dnsleak` | 路由 | dnsmasq |
|-------------|---------|------|---------|
| 0 | 0 | 策略路由表 + `cpe_chnroutes` | 国内外分流（需 **dnsmasq** + `chnroutes-file`） |
| 1 | * | VPN 默认路由 | 仅 API 远程 DNS |
| 0 | 1 | 同分流路由 | 仅 API 远程 DNS |

- **`/etc/cpe_chnroutes`**：由 `cped` 定时经 API 更新（非 cpe 主循环）；失败按 `CPE_CHNROUTES_RETRY_SEC` 退避重试。
- **校时**：`cpe-timesync` 单实例 flock；HTTPS 正常后写 stamp，**cped 不再调用**；失败每 `CPE_TIMESYNC_RETRY_SEC`（300s）重试
- **resolv 守护**：`cpe-resolv-guard` 单实例 flock；解析正常后写 stamp，**cped 不再调用**；异常每 `CPE_RESOLV_RETRY_SEC`（300s）重试
- **凭据**：`cpe-cred sync` 单实例 flock；cped 每 `CPE_CRED_SYNC_SEC`（60s）同步一次
- **DNS 劫持**：`iptables -t nat`（依赖 `iptables` 包；fw4-only 镜像需 iptables-nft 兼容层）。
- VPN 健康：`wg latest-handshakes` 超时（`CPE_WG_HANDSHAKE_MAX_AGE`）。

## ZeroTier 维护网络

- `cpe-maint-report sync-network`：启动后 + 每 `CPE_ZT_API_SYNC_SEC`（默认 3600s）向 API 拉取最新 `network_id`；变更时 leave 旧网并跟进；失败则继续用 env 本地 ID
- `cpe-maint-report report`：仅当 `network_id` 或 ZT 分配 IP 相对上次成功上报**有变化**时才 POST；`cped` 每 10s 只做轻量 `need-report` 检测，不重复上报
- 自建控制器约定：`network_id` 前 10 位 hex = moon world id；join 时自动 `zerotier-cli orbit <moon_id> <moon_id>`
- `cpe-zt-identity sync`：U-Boot `cpe_zt_secret` ↔ UCI ↔ `identity.secret`
- `/etc/init.d/zerotier` 读取 `zerotier.cpe_maint`（`enabled`/`secret`/`join`）
- `zt_health_check`（cped 周期）：补链、校验 runtime join、无 port 带冷却 restart；**不再**每周期 commit zerotier UCI
- `cped` 后台 `cpe-maint-report`：无 `join` 时向 API 注册并写入 UCI，再 `zerotier reload`
- 不在 luci-app-CPE 界面显示；服务端配置 Central 网络

## 固件 / LuCI 安全裁剪

- **不装** `luci-app-opkg`：`feeds/luci/collections/luci{,-nginx,-ssl-nginx}` 已去掉对 opkg 的依赖；`opkg` 命令仍保留供 `cpe-update` 使用
- **勿选** `luci-i18n-opkg-zh-cn`（依赖 `luci-app-opkg`）；可参考 `files/cpe-firmware.config` 写入 defconfig
- **隐藏** LuCI「SSH Access」「SSH-Keys」：定制 `feeds/luci/modules/luci-mod-system/.../luci-mod-system.json`
- **精简**「备份 / 刷写固件」为仅刷写：定制 `luci-mod-system.json` 菜单标题 + `htdocs/.../view/system/flash.js`（隐藏备份、恢复、保存 mtdblock、配置列表）
- 以上 **不由** `luci-app-CPE` ipk 覆盖，在 SDK feeds 中改（避免与 `luci-mod-system` 包冲突）

## 调试工具

- `cpe-mode-test`：**调试用途**，会修改 UCI 并等待 60s，生产环境慎用

## LuCI

- 运行状态：`/tmp/cpe.pid` + `procmgr` 校验（不误报 cped 为 cpe）
- 账号验证：仅在**保存配置**时调用 `cpe check_user`，打开页面不自动请求 API

路径：`/cgi-bin/luci/admin/cpe/config`

## DEPENDS

`curl` `jq` `wireguard-tools` `dnsmasq` `zerotier` `ip` `iptables`
