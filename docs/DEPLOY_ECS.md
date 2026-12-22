# 云服务器（ECS）部署说明（模板）

以下以 Ubuntu 22.04/24.04/26.04 x86_64 为例，用占位符表示你需要替换的值；实际命令见 `tools/deploy_ecs.py`。

## 约定

| 项 | 占位值 | 说明 |
| --- | --- | --- |
| 服务器地址 | `<ECS_HOST>` | 公网 IP 或域名 |
| SSH 端口 / 用户 | `<SSH_PORT>` / `<SSH_USER>` | 下文以 root 为例 |
| 服务目录 | `/opt/tokenplan-service` | 存放 `server.mjs` |
| 运行用户 | `tokenplan` | 无登录 shell 的系统用户，持有 `.bailian` 登录态 |
| 内部端口 | `127.0.0.1:3101` | 仅本机监听，由 Caddy 反代 |
| 公网端口 | `:7444`（HTTP）或 443（HTTPS） | 仅放行 `/tokenplan` `/api/quota` `/health` |
| Basic Auth | 账号 `tokenplan` / 密码 `<AUTH_PASS>` | 自己生成一个强口令 |
| bl 安装位置 | `/opt/bailian-cli` | `bailian-cli@latest`，入口 `node_modules/.bin/bl` |

## 步骤概览

1. **服务器准备**：确认有 `node`（v18+，`node -v`）；没有 npm 也可以，见 `tools/install-bailian-cli.sh`。
2. **安装 bailian-cli** 到 `/opt/bailian-cli`（`tools/install-bailian-cli.sh`）。
3. **迁移登录态**：在已登录的电脑上把整个 `~/.bailian` 目录打包上传到 `/opt/tokenplan-service/.bailian`，属主改为 `tokenplan`，权限目录 `700`、文件 `600`。
   - OAuth 会话存在 `~/.bailian/config.json`（`aliyun_oauth.session_ref`）与 `~/.bailian/oauth/<ref>.json`（`accessToken/refreshToken/accessTokenExpiresAt/sts/consoleTokens`）。
   - `bl` 刷新时用 `refresh_token` 换新 `accessToken` 并写回该目录，`refreshToken` 本身不轮换；所以服务必须以 `HOME=/opt/tokenplan-service` 运行，保证写回同一份会话。
4. **上传服务代码**：`server.mjs` → `/opt/tokenplan-service/server.mjs`。
5. **systemd 单元**：参考 `tools/tokenplan.service.template`，写入 `/etc/systemd/system/tokenplan.service`，`systemctl daemon-reload && systemctl enable --now tokenplan`。
6. **Caddy 反代**：先备份现有 `/etc/caddy/Caddyfile`，追加 `tools/Caddyfile.snippet` 中的站点（改端口与地址），`caddy validate` 后 `systemctl reload caddy`。不要改动该服务器上已有的其他站点。
7. **验证**：
   ```bash
   curl -i http://127.0.0.1:3101/health
   curl -i http://<ECS_HOST>:7444/tokenplan                        # 期望 401
   curl -i -u tokenplan:<AUTH_PASS> http://<ECS_HOST>:7444/tokenplan     # 期望 200，ok:true
   curl -s -u tokenplan:<AUTH_PASS> "http://<ECS_HOST>:7444/tokenplan?fresh=1"
   ```
8. **手机端**：应用 → 设置 → 接口地址填 `http://<ECS_HOST>:7444/tokenplan`、账号 `tokenplan`、密码 `<AUTH_PASS>` → 测试连接 → 保存。

## 常用运维命令（服务器上）

```bash
systemctl status tokenplan --no-pager
systemctl restart tokenplan
journalctl -u tokenplan -n 50 --no-pager
caddy validate --config /etc/caddy/Caddyfile && systemctl reload caddy
# 检查 bl 登录态（会话失效时重新登录并复制 .bailian）
sudo -u tokenplan env HOME=/opt/tokenplan-service /opt/bailian-cli/node_modules/.bin/bl auth status
```

## 安全提示

- 公网 HTTP + Basic Auth 属于明文传输；建议后续改用域名 + Caddy 自动 HTTPS，或仅允许特定源 IP 访问该端口。
- `AUTH_PASS` 不要写进仓库/文档，写在 systemd unit 或 `EnvironmentFile`（权限 600）里。
- 归档和分享截图/日志时注意打码公网 IP、账号与用量数据。
