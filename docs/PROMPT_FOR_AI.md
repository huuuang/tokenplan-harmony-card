# 给 AI 的复现提示词（PROMPT_FOR_AI）

把下面整段（从 `===` 之间）复制给编程 AI（Claude Code / Codex / DevEco CodeGenie 等）。
如果 AI 能访问本归档目录，把「附件」一节里的文件路径一并给它，能少走很多弯路。

---

请帮我从零复现一个「百炼 Token Plan 用量」监控项目：**一个 Node 数据服务 + 一个鸿蒙（HarmonyOS ArkTS，Stage 模型）桌面卡片 + 应用看板 + 设置页**，并部署到云服务器，让手机可直连。

## 0. 你的角色与工作方式

- 你是熟悉 HarmonyOS ArkTS（API 26 / DevEco Studio）、Node.js、Linux 运维的全栈工程师。
- 一步一步来：先写服务端并本地验证 → 再写鸿蒙工程并构建 → 再真机安装验证 → 最后可选部署到云服务器。
- 每写一个文件都要能通过编译；ArkTS 约束严格（见 §3.6）。遇到构建报错先看报错信息再改，不要猜。
- 所有敏感值（IP、账号、密码、证书口令、设备序列号）一律用占位符，不要把我给你的真实值写进任何文档或示例。

## 1. 数据来源（百炼 CLI `bl`）

前置：本机已 `npm i -g bailian-cli` 并执行过 `bl auth login --oauth`（OAuth 会话存在 `~/.bailian/`）。`bl` 可能叫 `bl` 或 `bl.cmd`。

三条命令（在 Node 服务里并行 `execFile` 调用，超时 15s）：

1. `bl usage token-plan --output json` → `per1MonthPercentage`（0~1 小数）、`per1MonthResetTime`（毫秒时间戳）、`hasQuotaData`。
2. `bl token-plan harness-quota --output json` → `items[]`：`title / quotaUnit / usedQuota / totalQuota / availableQuota / usedPercent / status / instanceEndTime`。
3. `bl console call --api "zeldaHttp.apikeyMgr./tokenplan/personal/api/v2/usage" --data '{}' --output json` → `data.DataV2.data.data`：`per1MonthUsedCredits / per1MonthTotalCredits / promoUsedCredits / promoTotalCredits`（第 3 条失败要容错，字段置 `null`）。

注意：`bl` 会在 stderr 打 Node 警告，解析 JSON 时取 stdout 首个 `{` 到最后一个 `}`。

## 2. 服务端 `server.mjs`（Node 18+，零依赖，ESM）

- 环境变量：`PORT`（默认 3100）、`HOST`（默认 0.0.0.0）、`BL_BIN`（默认 `bl`）、`BL_TIMEOUT_MS`（15000）、`CACHE_TTL_MS`（60000）、`API_TOKEN`（Bearer/X-API-Token）、`AUTH_USER` + `AUTH_PASS`（HTTP Basic Auth）。
- 路由：`GET /tokenplan`（别名 `/api/quota`）；`GET /health` 返回 `{ok:true, service:'tokenplan-card', time}`；其余 404；`OPTIONS` 204 带 CORS 头。
- 鉴权：`API_TOKEN` 或 Basic 任一通过即可；都未配置则免认证。Basic 失败返回 401 + `WWW-Authenticate: Basic realm="tokenplan"`；用 `crypto.timingSafeEqual` 比较，长度不同直接拒。
- `?fresh=1`（或 `fresh=true`）跳过 60s 内存缓存强制取数；缓存命中返回 `cached:true` + `cacheAgeMs`。
- 响应 JSON 结构（固定，前端依赖）：

```json
{
  "ok": true,
  "generatedAt": "ISO 时间",
  "monthly": {
    "usedPercent": 51.9, "remainingPercent": 48.1,
    "resetsAt": "ISO", "resetsAtMs": 1799683200000, "hasQuotaData": true,
    "usedCredits": 104338.3, "totalCredits": 200000,
    "promoUsedCredits": 0, "promoTotalCredits": 0
  },
  "harness": [{"title":"图像生成 MCP","unit":"张","used":0,"total":50,"available":50,"usedPercent":0,"status":"issued","periodEnd":"ISO"}],
  "cached": false
}
```
`usedPercent` 保留 1 位小数；`usedCredits` 保留 1 位小数。响应头 `Cache-Control: no-store`、CORS 允许 `Authorization, X-API-Token, Content-Type`。
- Windows 下 `execFile` 需 `opts.shell = true`。另写一个 `mock-server.mjs`（默认端口 3199，`MOCK_USED` 环境变量默认 96.1）返回固定结构，用于验证告警。

## 3. 鸿蒙工程（`app/TokenPlanCard`，ArkTS，Stage 模型）

### 3.1 结构
- `entry/src/main/ets/common/AppConfig.ets`：设置读写（首选项 `tokenplan_settings`：`dataUrl/username/password/alertThreshold/alertEnabled`，阈值夹取 1~100 默认 95，`getSettingsSync(context)`、`await saveSettings(context, s)`、`resetSettingsSync(context)`、`defaultSettings()`、`buildRequestUrl(baseUrl, fresh)`：空则返回空串，相对路径拼到 `DEFAULT_DATA_URL` 同源，`fresh=true` 时追加 `?fresh=1`/`&fresh=1`）。
  - `DEFAULT_DATA_URL` 用占位符 `http://<ECS_HOST>:7444/tokenplan`；旧地址 `http://<PC_LAN_IP>:3100/tokenplan` 读取时自动迁移（值等于旧地址则忽略用默认）。
- `entry/src/main/ets/common/AuthUtil.ets`：`buildBasicAuthHeader(username, password)`（`util.TextEncoder().encodeInto` + `util.Base64Helper().encodeToStringSync`，账号为空返回空串）、`buildAuthHeaders(username, password)`（`Accept: application/json`，有账号则加 `Authorization`）。
- `entry/src/main/ets/tokenplanwidget/TokenPlanFormAbility.ets`：桌面卡片 FormExtensionAbility（见 §3.3）。
- `entry/src/main/ets/tokenplanwidget/pages/TokenPlanCard.ets`：卡片 UI（已有可复用）。
- `entry/src/main/ets/pages/Index.ets`：应用首页看板（见 §3.4）。
- `entry/src/main/ets/pages/Settings.ets`：设置页（见 §3.5）。
- `entry/src/main/ets/entryability/EntryAbility.ets`：在 `windowStage.loadContent` 成功回调里请求通知权限。
- `entry/src/main/module.json5`：`requestPermissions` 加 `ohos.permission.INTERNET`；`extensionAbilities` 注册 `TokenPlanFormAbility`（`type: "form"`，metadata `ohos.extension.form` → `$profile:form_config`）。
- `resources/base/profile/form_config.json`：name `TokenPlanCard`，`uiSyntax: "arkts"`，`src: "./ets/tokenplanwidget/pages/TokenPlanCard.ets"`，`defaultDimension: "2*2"`，`supportDimensions: ["2*2","2*4"]`，`updateEnabled: true`，`updateDuration: 2`（30 分钟单位），`transparencyEnabled: true`，`isDynamic: true`。
- `resources/base/profile/main_pages.json`：`["pages/Index","pages/Settings"]`。

### 3.2 数据模型（ArkTS interface）
```ts
interface TpMonthly { usedPercent: number; remainingPercent: number; resetsAt: string; resetsAtMs: number; hasQuotaData: boolean; usedCredits: number | null; totalCredits: number | null; promoUsedCredits: number | null; promoTotalCredits: number | null; }
interface TpHarnessItem { title: string; unit: string; used: number; total: number; available: number; usedPercent: number; status: string; periodEnd: string; }
interface TpPayload { ok: boolean; generatedAt: string; monthly: TpMonthly; harness: TpHarnessItem[]; cached: boolean; }
```

### 3.3 桌面卡片
- `onAddForm(want)` **同步**返回 `formBindingData.createFormBindingData(initialData)`（初始 `monthlyUsed:'--'`, `resetDate:'加载中…'` 等），然后异步 `refreshForm(formId)`；`onUpdateForm`、`onFormEvent` 也调 `refreshForm`。
- `refreshForm` 流程：`getSettingsSync(this.context)` → `fetchPayload(settings)`（`buildRequestUrl(settings.dataUrl,false)`，空地址抛「尚未配置数据接口地址」；带 `buildAuthHeaders`；401 抛含 `401` 的错误；`resp.responseCode` 非 200 抛 `HTTP xxx`；`JSON.parse(resp.result)`；`ok=false` 抛错）→ `toFormData(payload, settings.alertThreshold)` → `formProvider.updateForm` → `maybeNotifyHighUsage(payload, threshold, alertEnabled)`。
- 失败 fallback：消息含 `401` → `resetDate='认证失败，请在应用设置中填写账号密码'`；含 `地址` → `'请在应用设置中填写接口地址'`；否则 `'更新失败，点击重试'`；百分比显示 `--`。
- 卡片绑定字段（`TpFormData`）：
  `monthlyUsed`（如 `51.9%`）、`monthlyRemain`、`resetDate`（`重置 YYYY-MM-DD`）、`progressValue`（0~100）、`harnessCount`、`updateTime`（HH:MM）、`refreshTips`（`点击刷新` / `缓存 · 刷新`）、`refreshed`（时间戳字符串，驱动刷新）、`alertText`（`用量 ≥ 阈值` 时 `用量超<阈值>%` 否则空串）、`creditsText`（`Credits 104,338 / 200,000`，千分位；任一为 null 则 `Credits -- / --`）。
- 卡片 UI：`@Entry(storage)` + `LocalStorageProp('key')`，key 与绑定字段完全一致。展示：标题「Token Plan」、已用百分比大字号、进度条、剩余、重置日期、Credits 行、`alertText` 徽标（红色）、底部 `refreshTips` + `updateTime`。**整卡**（根 Column）加 `.onClick(() => postCardAction(this, { action: 'message', params: { action: 'refresh' } }))` 实现点击刷新而不是跳应用；`build()` 内不写本地变量与 console。
- 告警通知 `maybeNotifyHighUsage`：
  - `alertEnabled=false` 直接返回；
  - 去重 key `alerted_<resetsAtMs>_t<threshold>` 存首选项 `tokenplan_alert`；
  - `usedPercent < threshold` 且标记存在则删除标记并 flush（新账期可再提醒），然后返回；
  - 标记已存在返回；`notificationManager.isNotificationEnabledSync()` 为 false 返回（不记标记）；
  - `notificationManager.publish({ id: 1001, notificationSlotType: SlotType.SERVICE_INFORMATION, content: { notificationContentType: NOTIFICATION_CONTENT_BASIC_TEXT, normal: { title: 'Token Plan 用量告警', text: `本月用量已达 ${usedPercent}%，超过 ${threshold}% 阈值，请注意控制使用。` } } })`；成功后写标记并 flush。
- 通知权限：`EntryAbility.onWindowStageCreate` 的 `loadContent` 回调里，`notificationManager.isNotificationEnabled()` 为 false 时再 `requestEnableNotification(this.context)`。

### 3.4 应用首页看板 `pages/Index.ets`
- 渐变背景（`linearGradient`），顶部栏：标题 + 右侧「设置」按钮（`router.pushUrl({ url: 'pages/Settings' })`）+「刷新」按钮（`loadData(true)`）；`aboutToAppear` 先 `loadConfig()` 再 `loadData(false)`；`onPageShow` 检测到 URL/账号/密码有变化则重新 `loadData(false)`。
- 本月用量大卡：大号百分比、剩余、重置日期、进度条、Credits 行；`usedPercent >= alertThreshold` 时显示红色徽标 `已超 ${threshold}%`。
- 「Harness 工具权益」卡：每项 `title`、`available/total unit`、`usedPercent` 进度条。
- 状态：加载中（`LoadingProgress`）、错误态（错误信息 + `重试` + `去设置` 按钮；401 时提示「如服务端开启了认证，请在设置中填写账号密码」）、空地址提示「尚未配置数据接口地址，请点击右上角“设置”填写。」；底部「更新于 HH:MM:SS」+「缓存数据 / 实时数据」（`cached` 决定）。
- 请求带 `header: buildAuthHeaders(this.cfgUser, this.cfgPass)`，`finally { request.destroy(); }`。

### 3.5 设置页 `pages/Settings.ets`
- 顶部 `‹ 返回` + 标题「设置」；`Scroll` 内三张卡：
  1. **数据接口**：接口地址 `TextInput`（默认值/占位符 `DEFAULT_DATA_URL`，提示文案「tokenplan-card 服务地址，例如云服务器：http://<ECS_HOST>:7444/tokenplan」）。
  2. **认证信息**：账号（ID）（提示「服务端开启 Basic Auth 时填写；未开启可留空」）、密码（`TextInput().type(InputType.Password)`）。
  3. **用量提醒**：提醒阈值 `Slider(1~100, step 1, SliderStyle.OutSet)` 右侧显示 `${thresholdText}%`（≥90 红色）；`Toggle(ToggleType.Switch)` 超阈值通知开关。
- 按钮：`测试连接`（`buildRequestUrl(url, true)` + `buildAuthHeaders` 请求，200 解析 `monthly.usedPercent` → `连接成功，当前已用 xx%`；401 → `认证失败（401）：请检查用户名和密码`；其他 → `HTTP 码/错误消息`；测试中 `LoadingProgress`）、`恢复默认设置`、底部固定 `保存设置`（空地址 toast「请填写数据接口地址」；`saveSettings` 后 toast「设置已保存」并 `router.back()`）。
- 布局坑：`@Builder fieldLabel` 内部**不要**设 `width('100%')`，外层 `Row(){ this.fieldLabel(...) }.layoutWeight(1)`，右侧控件 `margin({ left: 12 })`。
- 导入：`common` from `@kit.AbilityKit`；`router, promptAction` from `@kit.ArkUI`。

### 3.6 ArkTS 硬约束
- 不用 `any/unknown`、不解构赋值；回调/箭头参数显式类型；`new Map<K,V>()` 带泛型；interface 加 `Tp` 前缀。
- `@State` 不要叫 `value/width/height` 等通用属性名。
- 不能用 `btoa`；用 `util.TextEncoder` + `util.Base64Helper`。
- 卡片 `build()` 里不写本地变量和 console；定时器/复杂动画不做。

## 4. 构建、安装、真机验证

工具：`devecocli`（DevEco CLI）、`hdc`（`<DevEco Studio>/sdk/default/openharmony/toolchains/hdc.exe`）、`uitest`。

1. `devecocli build --product default`（若报 `hvigor ERROR: 00306056 Specification Limit Violation ... daemon process was stopped`，等 10~14 秒重试）。
2. `devecocli run --skip-build --device "<设备名>"`；如报 `Error Code:10106102 The device screen is locked`，说明手机锁屏，请我解锁后再试（开发者模式不能自动解锁）。
3. 手动安装 HAP：`cd entry/build/default/outputs/default && hdc install entry-default-signed.hap`（必须相对路径）。
4. 截图：`devecocli ui screenshot --path shot.png`（必须 PNG）；控件树 `devecocli ui layout --device <serial> --mode simplified`；点击 `hdc shell uitest uiInput click x y`；输入 `uitest uiInput inputText x y "text"`；重开应用 `hdc shell aa force-stop <bundle>` + `aa start`。日志 `hdc shell hilog -x | grep TokenPlan`。
5. 真机验收清单：
   - 本机 `node server.mjs`（先不带认证）→ 应用默认/设置页地址填 `http://<PC_LAN_IP>:3100/tokenplan` → 首页显示百分比、Credits、Harness 列表、底部实时/缓存；
   - 首页点「刷新」后 `更新于` 时间变化（因为带 `fresh=1`）；不点刷新连续请求时可能显示「缓存数据」（60s TTL，正常）；
   - 桌面添加 2*2 卡片：显示百分比 / 进度条 / 重置日期 / Credits 行 / `点击刷新`；点卡片 → 刷新（`refreshed` 变化），不进应用；
   - 用 `AUTH_USER=demo AUTH_PASS=change-me node server.mjs` 重启 → 卡片显示「认证失败，请在应用设置中填写账号密码」，首页错误态 +「去设置」；设置页填 demo/change-me → 测试连接成功 → 保存 → 首页自动刷新；
   - 设置阈值 50% → 保存 → 首页显示「已超 50%」、卡片显示「用量超50%」且系统通知只弹一次；`node mock-server.mjs`（96.1%）验证 95% 阈值；
   - 「恢复默认设置」恢复 95、清空账号密码。

## 5. 部署到云服务器（可选但推荐，让手机任意网络可直连）

- 服务器：Ubuntu 22.04+，x86_64，有 node v18+（可在 `/usr/bin/node`），可能有/没有 npm；端口 7000/7443 等可能已被其他服务占用，**不要改动已有服务**。
- 步骤：
  1. 安装 `bailian-cli` 到 `/opt/bailian-cli`（无 npm 时：下载 npm tarball，`node package/bin/npm-cli.js install --prefix /opt/bailian-cli bailian-cli@latest`，已登录机器上也可 `npm pack` 后上传）。
  2. 创建系统用户 `tokenplan`（`useradd -r -s /usr/sbin/nologin tokenplan`），目录 `/opt/tokenplan-service`；把本机 `~/.bailian` 整个目录上传到 `/opt/tokenplan-service/.bailian`，`chown -R tokenplan:tokenplan`，目录 700 文件 600。
  3. 上传 `server.mjs` 到 `/opt/tokenplan-service/server.mjs`。
  4. systemd 单元 `tokenplan.service`：`User=tokenplan`、`Group=tokenplan`、`WorkingDirectory=/opt/tokenplan-service`、`Environment=HOME=/opt/tokenplan-service`、`Environment=HOST=127.0.0.1`、`Environment=PORT=3101`、`Environment=BL_BIN=/opt/bailian-cli/node_modules/.bin/bl`、`Environment=AUTH_USER=tokenplan`、`Environment=AUTH_PASS=<AUTH_PASS>`、`ExecStart=/usr/bin/node /opt/tokenplan-service/server.mjs`、`Restart=always`、`RestartSec=3`，加固项 `NoNewPrivileges=true`、`PrivateTmp=true`、`ProtectSystem=strict`、`ProtectHome=true`、`ReadWritePaths=/opt/tokenplan-service`。
  5. Caddy：备份 `/etc/caddy/Caddyfile`；追加站点（如 `:7444`）：`encode zstd gzip`、`request_body { max_size 1MB }`、`@tokenplan { path /tokenplan /api/quota /health }`、`handle @tokenplan { reverse_proxy 127.0.0.1:3101 }`、`handle { respond 404 }`；`caddy validate` → `systemctl reload caddy`。云安全组放行该端口入方向。
  6. 验证：服务器内 `curl http://127.0.0.1:3101/health`；公网 `curl -i http://<ECS_HOST>:7444/tokenplan` 应 401；`curl -i -u tokenplan:<AUTH_PASS> http://<ECS_HOST>:7444/tokenplan` 应 200 且 `ok:true`。
  7. 把应用 `AppConfig.ets` 的 `DEFAULT_DATA_URL` 改为 `http://<ECS_HOST>:7444/tokenplan`（或让用户在设置页填），重新构建安装，在设置页填 `tokenplan` + `<AUTH_PASS>` 测试通过即完成。
- 安全提示：公网 HTTP + Basic 为明文，后续可换 HTTPS（域名 + Caddy 自动证书）或限制来源 IP；`.bailian` 含 refresh token，权限必须收紧；不要把 `.bailian`、`.ecs_auth.txt`、密码写进仓库/归档。

## 6. 验收总标准

- 本机 `node server.mjs` 后 `curl http://127.0.0.1:3100/tokenplan` 返回完整 JSON（百分比、Credits、7 项 Harness）。
- 鸿蒙工程 `devecocli build` 成功，真机安装后首页、设置页、卡片三处功能全部按 §4.5 验证通过。
- 归档里没有真实 IP、密码、证书口令、设备序列号。

## 7. 附件（如果可读，直接参考，别重写）

- `server/server.mjs`、`server/mock-server.mjs`：可直接用的服务端实现。
- `docs/API.md`：接口字段与鉴权说明。
- `docs/DEPLOY_ECS.md`、`tools/deploy_ecs.py`、`tools/install-bailian-cli.sh`、`tools/tokenplan.service.template`、`tools/Caddyfile.snippet`：部署模板。
- `tools/DEVECO_CHEATSHEET.md`：DevEco CLI / hdc / uitest 命令速查。
- `app/TokenPlanCard/`：脱敏后的完整工程源码（可作为最终实现参考；请把占位符换成真实值）。
- `docs/LESSONS_LEARNED.md`：所有踩过的坑，遇到报错先查它。

---

## 附：给 AI 的一段话精简版（如果上下文有限）

> 复现「百炼 Token Plan 鸿蒙卡片」项目：Node 服务并行调 `bl usage token-plan --output json`、`bl token-plan harness-quota --output json`、`bl console call --api "zeldaHttp.apikeyMgr./tokenplan/personal/api/v2/usage" --data '{}' --output json`，聚合为 `{ok, generatedAt, monthly:{usedPercent, remainingPercent, resetsAt, resetsAtMs, hasQuotaData, usedCredits, totalCredits, promoUsedCredits, promoTotalCredits}, harness:[...], cached}`，60s 缓存、`?fresh=1` 强制刷新、`AUTH_USER/AUTH_PASS` Basic Auth、`/health`。鸿蒙端 ArkTS Stage 工程：`common/AppConfig.ets`（preferences `tokenplan_settings`）+ `common/AuthUtil.ets`（util 生成 Basic 头）+ `TokenPlanFormAbility.ets`/`TokenPlanCard.ets`（整卡 `postCardAction message` 刷新、Credits 行、阈值徽标、`alerted_<resetsAtMs>_t<threshold>` 去重通知、onAddForm 同步返回初值）+ `pages/Index.ets`（渐变看板：百分比大卡、Credits、Harness 列表、设置/刷新按钮、错误态去设置）+ `pages/Settings.ets`（地址/账号/密码/阈值 Slider/通知 Toggle/测试连接/恢复默认/保存）。注意：`router/promptAction` 来自 `@kit.ArkUI`；`@Builder` 内不要 `width('100%')`；卡片 `build()` 不写局部变量；hvigor 00306056 等 10s 重试；锁屏 10106102 需人工解锁；截图必须 PNG；hdc install 用相对路径。部署：ECS 上 `/opt/bailian-cli` 装 bailian-cli、`.bailian` 复制给 `tokenplan` 用户、systemd `127.0.0.1:3101`、Caddy `:7444` 只反代 `/tokenplan /api/quota /health`。所有真实 IP/密码/证书用占位符。详见 `docs/LESSONS_LEARNED.md` 与 `docs/PROMPT_FOR_AI.md`。
