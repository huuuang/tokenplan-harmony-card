# Token Plan 卡片数据接口

用途：给鸿蒙桌面卡片（ArkTS 卡片）定期拉取 Token Plan 用量数据。

## 启动

```bash
cd server
node server.mjs
# 可选环境变量：PORT（默认 3100）、HOST（默认 0.0.0.0）、CACHE_TTL_MS（默认 60000）
# 鉴权（可选）：API_TOKEN（Bearer / X-API-Token）；AUTH_USER + AUTH_PASS（HTTP Basic Auth，对应鸿蒙应用“设置”里的账号/密码）
```

### 鉴权说明

- 只设 `API_TOKEN`：需带 `Authorization: Bearer <token>` 或 `X-API-Token: <token>`。
- 只设 `AUTH_USER` / `AUTH_PASS`：需带 `Authorization: Basic base64(user:pass)`，否则返回 401（附带 `WWW-Authenticate: Basic`）。
- 两者同时设置时，任意一种凭证通过即可。均不设置则无需认证。
- 鸿蒙应用首页右上角“设置”可配置接口地址、账号（ID）、密码、提醒阈值（1-100，默认 95）和超阈值通知开关；设置保存在本机首选项，应用与桌面卡片共用。`/tokenplan` 支持 `?fresh=1` 跳过服务端 60s 缓存（应用内“刷新”按钮使用）。

## 接口

### GET /tokenplan （别名 /api/quota）

无需参数，返回 JSON（UTF-8，`Cache-Control: no-store`）：

```json
{
  "ok": true,
  "generatedAt": "2026-12-22T13:26:13.050Z",
  "monthly": {
    "usedPercent": 51.9,
    "remainingPercent": 48.1,
    "resetsAt": "2027-01-11T16:00:00.000Z",
    "resetsAtMs": 1799683200000,
    "hasQuotaData": true,
    "usedCredits": 104338.3,
    "totalCredits": 200000,
    "promoUsedCredits": 0,
    "promoTotalCredits": 0
  },
  "harness": [
    {
      "title": "图像生成 MCP",
      "unit": "张",
      "used": 0,
      "total": 50,
      "available": 50,
      "usedPercent": 0,
      "status": "issued",
      "periodEnd": "2027-01-11T16:00:00.000Z"
    }
  ],
  "cached": false
}
```

### GET /health

```json
{"ok":true,"service":"tokenplan-card","time":"2026-12-22T13:26:10.681Z"}
```

### 鉴权（可选）
- 若启动时设置了 `API_TOKEN`，请求需带 `Authorization: Bearer <API_TOKEN>` 或 `X-API-Token: <API_TOKEN>`，否则返回 401。
- 若设置了 `AUTH_USER` + `AUTH_PASS`，请求需带 `Authorization: Basic <base64(user:pass)>`，否则返回 401。

## 访问地址

- 云服务器（推荐，手机任意网络直连，需 Basic Auth）：`http://<ECS_HOST>:7444/tokenplan`（账号密码自行设置，部署说明见 `DEPLOY_ECS.md`）
- 本机：`http://127.0.0.1:3100/tokenplan`
- 局域网（同一 Wi-Fi 下的鸿蒙设备）：`http://<PC_LAN_IP>:3100/tokenplan`

## 说明

- 服务端缓存 60 秒（`CACHE_TTL_MS`），避免频繁拉起 `bl` 进程；卡片定时刷新间隔 ≥30 分钟完全够用。缓存命中时 `cached:true` 并附带 `cacheAgeMs`，`generatedAt` 仍为实际取数时间。
- 底层并行执行三条命令：`bl usage token-plan --output json`、`bl token-plan harness-quota --output json`、`bl console call --api "zeldaHttp.apikeyMgr./tokenplan/personal/api/v2/usage" --data '{}' --output json`（取 credits），沿用本机已登录的百炼 OAuth 凭据。credits 命令失败时四个 credits 字段为 `null`，其余数据正常返回。
- 鸿蒙侧需在 `module.json5` 声明 `ohos.permission.INTERNET`；若用明文 HTTP 且应用有网络安全配置，需允许 cleartext/对应域名。
