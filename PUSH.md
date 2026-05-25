# luci-app-CPE 推送说明

## 两种场景

| 场景 | 触发方式 | 允许的操作 |
|------|----------|------------|
| **本地测试** | 仅说「打包」「推到 CPE 测试」「SSH 安装」等，**未明确说正式推送** | 编译 ipk、SCP/SSH 装到指定 CPE 设备；**禁止** git push、打 tag、上传 GitHub Release |
| **正式推送** | 明确说「正式推送」「发布」「推送到 GitHub」等 | 在本地测试通过前提下，执行下方「正式推送流程」 |

助手/脚本默认按 **本地测试** 处理；只有用户明确要求时才做 GitHub 相关操作。

---

## 本地测试（默认）

1. 按 [VERSION.md](./VERSION.md) 在 `env` 中设置 `CPE_PKG_VERSION`。
2. 在 OpenWrt SDK 根目录编译：

```sh
make package/luci-app-CPE/compile V=s
```

3. 将 ipk 拷到目标 CPE（示例）：

```sh
IPK=bin/packages/aarch64_cortex-a53/base/luci-app-CPE_<版本>_all.ipk
scp "$IPK" root@10.254.192.69:/tmp/
ssh root@10.254.192.69 'opkg install /tmp/luci-app-CPE_<版本>_all.ipk'
```

4. **不要**执行 `git push`、**不要**打 tag、**不要**创建 GitHub Release。

---

## 正式推送流程

仅在用户明确要求「正式推送」时执行。

### 1. 编译并生成 manifest

在 **luci-app-CPE 源码目录** 或 SDK 中已编译出 ipk 后：

```sh
cd package/custom_packages/luci-app-CPE   # 或你的源码路径
./scripts/publish-release.sh --ipk /path/to/luci-app-CPE_<版本>_all.ipk
```

脚本会：

- 根据 ipk 计算 `sha256`
- 更新 `manifest/version.json`
- 复制 `version.json` 与 ipk 到 **`release/`** 目录（用于上传 Release 资源）

### 2. 提交源码并打 tag

版本号 `2026052501` 对应 tag：**`v2026052501`**（规则见 VERSION.md）。

```sh
git add manifest/version.json release/version.json env
git commit -m "release: luci-app-CPE 2026052501"
git tag v2026052501
git push origin main
git push origin v2026052501
```

### 3. 创建 GitHub Release 并上传资源

仓库：`https://github.com/hk59775634/luci-app-CPE`（以 `env` 中 `CPE_GITHUB_REPO` 为准）。

使用 [GitHub CLI](https://cli.github.com/) 示例：

```sh
gh release create v2026052501 \
  --title "v2026052501" \
  --notes "luci-app-CPE 2026052501" \
  release/version.json \
  release/luci-app-CPE_2026052501_all.ipk
```

Release 资源目录即 GitHub 的 **Release 附件**（非仓库内子目录）。设备端通过 **GitHub 国内加速**（`CPE_GITHUB_MIRROR` + `CPE_GITHUB_REPO`）拉取：

| 资源 | 拼接规则（示例） |
|------|------------------|
| manifest | `{MIRROR}/{REPO}/blob/main/release/version.json` |
| ipk | `{MIRROR}/{REPO}/releases/download/v{版本}/luci-app-CPE_{版本}_all.ipk` |

说明：[gh-proxy.com](https://gh-proxy.com) 对 `raw/` 常返回 **403**，请用 **`blob/`** 拉 manifest；且 **不支持** `releases/latest/download`，ipk 须带 tag 路径。访问加速域名时 **`cpe_curl` 强制 DoH 解析**（`CPE_DOH_FORCE_HOSTS`），DoH 失败不会回退本地污染 DNS。

### 4. 校验

```sh
MIRROR=https://gh-proxy.com/https://github.com
REPO=hk59775634/luci-app-CPE
VER=2026052502

# manifest（blob，gh-proxy 可用）
curl -fsSL "${MIRROR}/${REPO}/blob/main/release/version.json"

# ipk（带 tag v${VER}）
curl -fsSL -I "${MIRROR}/${REPO}/releases/download/v${VER}/luci-app-CPE_${VER}_all.ipk"

# 设备上
/usr/sbin/cpe-update check; echo exit=$?
```

---

## 设备自动更新源（三路径取最新）

`cpe-update` **同时**从以下三处拉 `version.json`，单路失败忽略，在成功结果里取 **version 最大** 的一条，再按对应源下载 ipk（见 `files/usr/sbin/cpe-update`）：

| 路径 | manifest 拼接 |
|------|----------------|
| **base_url** | `{cpe-url get}` + `CPE_UPDATE_MANIFEST`（默认 `/software/cpe/version.json`） |
| **GitHub 原始** | `https://raw.githubusercontent.com/{CPE_GITHUB_REPO}/{CPE_GITHUB_MANIFEST_PATH}` |
| **gh-proxy 加速** | `{CPE_GITHUB_MIRROR}/{CPE_GITHUB_REPO}/blob/{CPE_GITHUB_MANIFEST_PATH}` |

ipk：`base_url` 用 manifest 内相对路径；GitHub / 加速均为 `releases/download/v{版本}/` 下附件。访问加速域名时 **`cpe_curl` 强制 DoH**（`CPE_DOH_FORCE_HOSTS`）。

加速前缀、仓库路径均在 **`env`** 中配置，编译时写入 `/usr/share/cpe/defaults.sh`。

---

## release/ 目录说明

| 文件 | 用途 |
|------|------|
| `release/version.json` | 与 `manifest/version.json` 同步，上传 Release 用 |
| `release/luci-app-CPE_<版本>_all.ipk` | 待上传的 ipk（已在 `.gitignore` 忽略，不提交仓库） |

仓库内保留 `manifest/version.json` 便于查看当前发布版本；**ipk 二进制只放在 GitHub Release**，不进入 git 历史。
