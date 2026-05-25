# release/

正式推送时由 `scripts/publish-release.sh` 生成，用于上传 **GitHub Release** 附件：

- `version.json` — 可提交到 git
- `luci-app-CPE_<版本>_all.ipk` — 仅 Release 上传，**不提交 git**（见 `.gitignore`）

流程见 [PUSH.md](../PUSH.md)。
