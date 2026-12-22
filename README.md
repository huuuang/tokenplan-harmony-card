# Token Plan 鸿蒙桌面卡片 + 用量看板应用 — 项目归档

一套「百炼 CLI（`bl`）→ Node 数据服务 → 鸿蒙桌面卡片 / 应用看板」的完整实现，已脱敏归档。

- **服务端**：`server/server.mjs` 并行调用 3 条 `bl` 命令，聚合 Token Plan 月度百分比、Credits 数量、7 项 Harness 权益，60s 缓存，可选 Bearer / Basic 鉴权，`?fresh=1` 强制刷新。
- **鸿蒙工程**：`app/TokenPlanCard`（Stage 模型，ArkTS，API 26），包含：
  - 桌面卡片 `TokenPlanFormAbility` + `TokenPlanCard.ets`：整卡点击刷新、Credits 行、超阈值徽标、系统通知（按账期+阈值去重）
  - 应用看板 `pages/Index.ets`：本月用量大卡、Harness 列表、手动刷新、错误态引导
  - 设置页 `pages/Settings.ets`：接口地址 / 账号(ID) / 密码 / 提醒阈值 / 超阈值通知开关 / 测试连接 / 恢复默认
  - 公共模块 `common/AppConfig.ets`（首选项读写）、`common/AuthUtil.ets`（Basic Auth 头）
- **部署**：`tools/` 下提供 ECS 部署脚本模板、systemd 单元模板、Caddyfile 片段、开发调试命令速查。
- **文档**：`docs/LESSONS_LEARNED.md`（踩坑与经验）、`docs/PROMPT_FOR_AI.md`（给 AI 的复现提示词）、`docs/API.md`、`docs/DEPLOY_ECS.md`。

> 本仓库为脱敏版本：所有真实地址、账号、密码、证书路径、设备序列号均已替换为 `<...>` 占位符，详见下方「敏感信息说明」。

## 目录结构

```
TokenPlan-Archive/
├── README.md
├── docs/
│   ├── PROMPT_FOR_AI.md      # ★ 一段话复制给编程 AI 复现整个项目
│   ├── LESSONS_LEARNED.md    # 问题、根因、解决办法（ArkTS / hvigor / bl / ECS / 安全）
│   ├── API.md                # 数据接口文档（脱敏）
│   └── DEPLOY_ECS.md         # 云服务器部署说明模板（占位符）
├── app/TokenPlanCard/        # 脱敏后的鸿蒙工程源码（无 build/.hvigor/oh_modules/签名）
├── server/
│   ├── server.mjs            # 数据服务
│   └── mock-server.mjs       # 测试用 mock（固定用量百分比，验证告警）
└── tools/
    ├── deploy_ecs.py         # 一键部署脚本（SSH/SFTP，参数走环境变量/命令行，用法见文件头）
    ├── install-bailian-cli.sh# 在无 npm 的服务器上安装 bailian-cli（corepack + npm tarball）
    ├── tokenplan.service.template
    ├── Caddyfile.snippet
    └── DEVECO_CHEATSHEET.md  # DevEco CLI / hdc / uitest 常用命令与注意事项
```

## 敏感信息说明（重要）

归档中**不包含**任何真实凭据。以下内容已用占位符替换，首次使用请自行填写：

| 占位符 | 含义 | 出现位置 |
| --- | --- | --- |
| `<ECS_HOST>` | 你的云服务器公网 IP 或域名 | `AppConfig.ets` 的 `DEFAULT_DATA_URL`、`Settings.ets` 提示文案、`docs/API.md` |
| `<PC_LAN_IP>` | 旧版局域网 PC 地址（仅用于自动迁移） | `AppConfig.ets` 的 `LEGACY_DATA_URL` |
| `<USER>` / `<HASH>` / `<KEY_PASSWORD>` / `<STORE_PASSWORD>` | 本机用户目录、证书文件名哈希、签名口令 | `app/TokenPlanCard/build-profile.json5`（请用 DevEco Studio 自动签名重新生成） |
| `tokenplan` / `<AUTH_PASS>` | 服务端 Basic Auth 账号 / 密码 | `tools/tokenplan.service.template`、部署时通过环境变量传入 |

> 归档中不含：`.ecs_auth.txt`、真实的 `~/.bailian` OAuth 会话、`~/.aliyun` 客户端凭据、设备序列号、任何明文密码。
> 你自己的工作区 `tokenplan-card/` 与 `TokenPlanCard/` **未被修改**，仍是可运行的真实配置。

## 快速开始（本机）

前置：已安装 Node 18+、已执行 `bl auth login --oauth` 登录百炼 CLI。

```bash
cd server
node server.mjs                                  # 默认 0.0.0.0:3100，无鉴权
# 带 Basic Auth + 强制刷新验证：
AUTH_USER=tokenplan AUTH_PASS=change-me node server.mjs
curl -s http://127.0.0.1:3100/tokenplan | head -c 400
curl -s -u tokenplan:change-me "http://127.0.0.1:3100/tokenplan?fresh=1" | head -c 400
# 告警测试：固定 96.1% 的 mock
node mock-server.mjs                             # 端口 3199
```

## 快速开始（鸿蒙端）

1. 用 DevEco Studio 打开 `app/TokenPlanCard`，等待 Sync 完成。
2. 在 `build-profile.json5` 里重新生成签名（自动签名），或改 `AppConfig.ets` 的 `DEFAULT_DATA_URL` 为你自己的接口地址。
3. 构建并安装：
   ```bash
   devecocli build --product default
   devecocli run --skip-build --device "<你的设备名>"
   ```
4. 打开应用 → 右上角「设置」→ 填接口地址、账号、密码 → 「测试连接」→ 「保存设置」。
5. 桌面添加「Token Plan」卡片，点击卡片即可刷新。

## 服务端部署到云服务器

见 `docs/DEPLOY_ECS.md` 和 `tools/deploy_ecs.py`。核心思路：
- 服务器上安装 `bailian-cli`（`tools/install-bailian-cli.sh`），把已登录的 `~/.bailian` 目录复制到服务用户的 `HOME` 下；
- `systemd` 跑 `server.mjs`（只监听 `127.0.0.1`，`AUTH_USER/AUTH_PASS` 写在 unit 里）；
- 已有 Caddy 的服务器只需追加一个站点反代，仅放行 `/tokenplan`、`/api/quota`、`/health`。

## 已知风险与后续可选项

- 公网明文 HTTP + Basic Auth 凭据明文传输：建议换 HTTPS（域名 + Caddy 自动证书）或限制来源 IP。
- 桌面卡片毛玻璃需要开放能力/手动签名，当前用 `transparencyEnabled: true` + 半透明渐变近似。
- `bl` 的 OAuth 会话过期会自动用 refresh token 续期，但若 refresh token 失效需重新 `bl auth login --oauth` 并重新复制 `.bailian`。
