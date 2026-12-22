# 问题与经验总结（LESSONS_LEARNED）

按「数据来源 → 服务端 → 鸿蒙端 → 构建部署 → 云服务器 → 安全归档」归类。每条含：现象 / 原因 / 解决办法。

---

## 1. 百炼 CLI（`bl`）与数据来源

### 1.1 `bl usage token-plan` 只有百分比，没有 credits 数量
- **现象**：`bl usage token-plan --output json` 只返回 `per1MonthPercentage`、`per1MonthResetTime`、`hasQuotaData` 等。
- **办法**：用控制台原始接口取 credits：
  ```bash
  bl console call --api "zeldaHttp.apikeyMgr./tokenplan/personal/api/v2/usage" --data '{}' --output json
  ```
  数据在 `data.DataV2.data.data`：`per1MonthUsedCredits`、`per1MonthTotalCredits`、`promoUsedCredits`、`promoTotalCredits`。
- 真实 token 总数（按模型）可用 `bl usage overview --granularity month --output json`，与 Token Plan 的 credits 不是同一口径。
- 7 项 Harness 权益用 `bl token-plan harness-quota --output json`（`items[].usedQuota/totalQuota/availableQuota/usedPercent/status/instanceEndTime`）。

### 1.2 OAuth 登录态与刷新
- `bl auth login --oauth` 后会话存于 `~/.bailian/config.json`（`aliyun_oauth.session_ref`）+ `~/.bailian/oauth/<ref>.json`（`session.accessToken/refreshToken/accessTokenExpiresAt/sts/consoleTokens`）。
- `accessToken` 过期后 `bl` 会自动用 `refresh_token` 刷新，并把新令牌写回原目录；`refreshToken` 不轮换。因此迁移到服务器时**必须让服务以 `HOME=<服务目录>` 运行**，否则刷新结果写不回/找不到会话。
- `bl` 在 stderr 打印 Node 警告，stdout 才是 JSON；解析时截取首个 `{` 到最后一个 `}` 最稳。

### 1.3 `bl` 安装
- 本机 npm 全局包 `bailian-cli`，入口 `node_modules/bailian-cli/dist/bailian.mjs`。
- 服务器无 npm 时（只有 corepack）：下载 `npm-<ver>.tgz` 解包，用 `node package/bin/npm-cli.js install --prefix /opt/bailian-cli bailian-cli@latest`，装完清理 tarball。

---

## 2. 数据服务 `server.mjs`

### 2.1 刷新后界面时间不变 → 实为 60s 服务端缓存
- **现象**：应用内点「刷新」，`更新于` 没变，以为请求没发出去。
- **原因**：服务端 `CACHE_TTL_MS=60000` 命中缓存直接返回旧 payload。
- **办法**：加 `?fresh=1`（或 `fresh=true`）跳过缓存；应用内「刷新」按钮统一带 `fresh=1`，卡片定时刷新不带（用缓存省 `bl` 调用）。缓存命中返回 `cached:true` + `cacheAgeMs`，界面可显示「缓存/实时」。

### 2.2 鉴权设计
- `API_TOKEN`（`Authorization: Bearer <t>` 或 `X-API-Token`）与 `AUTH_USER/AUTH_PASS`（HTTP Basic）二选一或并存，均用 `crypto.timingSafeEqual` 比较，长度不等直接拒绝。
- 两者都不设 = 无鉴权。Basic 失败返回 `401` + `WWW-Authenticate: Basic realm="tokenplan"`；Bearer 失败只返 JSON。
- 注意比较前统一 `String()` 转字符串，避免 header 非字符串报错。

### 2.3 并行调用与容错
- 三条 `bl` 用 `Promise.all` 并行；credits 那条 `.catch(() => null)`，失败时字段为 `null`，其余数据照常返回，前端需容错（`Credits -- / --`）。
- `execFile` 在 Windows 下需要 `opts.shell = true` 才能找到 `bl.cmd`。

---

## 3. 鸿蒙端（ArkTS / Form Kit / ArkUI）

### 3.1 导入来源
- `router`、`promptAction` **不在** `@kit.AbilityKit`，在 `@kit.ArkUI`；`common` 在 `@kit.AbilityKit`。
- 编译报 `Module '"@kit.AbilityKit"' has no exported member 'router'` 即此问题。
- 其他常用：`formBindingData/FormExtensionAbility/formInfo/formProvider` ← `@kit.FormKit`；`http` ← `@kit.NetworkKit`；`hilog` ← `@kit.PerformanceAnalysisKit`；`BusinessError` ← `@kit.BasicServicesKit`；`notificationManager` ← `@kit.NotificationKit`；`preferences` ← `@kit.ArkData`；`util` ← `@kit.ArkTS`。

### 3.2 ArkTS 语法约束（易踩）
- 不用 `any/unknown`、不做解构赋值；回调参数显式标类型（`(err: BusinessError)`、`(value: string)`）。
- `new Map<string, number>()` 必须带泛型；自定义 interface 加业务前缀（`TpSettings`、`TpPayload`）避免与 SDK 冲突。
- `@State` 成员别叫 `value/width/height` 等通用属性名。
- `promptAction.showToast({ message, duration })`；`router.pushUrl({ url: 'pages/Settings' })` / `router.back()`；新页面要注册到 `resources/base/profile/main_pages.json`。

### 3.3 `@Builder` 内写 `width('100%')` 导致 Row 内右侧被裁切
- **现象**：设置页右侧的「50%」文字、Toggle 开关只露一半。
- **原因**：`@Builder fieldLabel(...)` 里设了 `.width('100%')`，放进 Row 后把右侧控件挤出去。
- **办法**：`@Builder` 内部不设宽度；外层用 `Row() { this.fieldLabel(...) }.layoutWeight(1)` 占满剩余空间，右侧控件加 `margin({ left: 12 })`；父 Row 按需 `alignItems(VerticalAlign.Top / Center)`。

### 3.4 首选项同步 API 与跨组件共享
- 用 `preferences.getPreferencesSync(context, { name })` + `getSync(key, default)` / `putSync` / `deleteSync` / `await store.flush()`。
- `getContext(this) as common.UIAbilityContext` 取页面上下文；`FormExtensionAbility` 内用 `this.context`。
- 设置存 `tokenplan_settings`：`dataUrl / username / password / alertThreshold / alertEnabled`。首页 `aboutToAppear` 读一次，`onPageShow` 时比对 URL/账号/密码是否变化，变了重新拉数据——这样从设置页返回首页立即生效。
- 旧默认地址迁移：读取时若值为 `LEGACY_DATA_URL` 则忽略并用新默认值（见 `AppConfig.ets`）。

### 3.5 Basic Auth 头生成
- ArkTS 没有 `btoa`：`new util.TextEncoder().encodeInto(raw)` 得 `Uint8Array`，再 `new util.Base64Helper().encodeToStringSync(bytes)`，拼 `Basic ${encoded}`。
- 未填账号时返回空串、不加 `Authorization` 头（兼容无鉴权服务）。

### 3.6 卡片：整卡点击刷新而不是进应用
- `postCardAction(this, { action: 'message', params: { action: 'refresh' } })` 触发 `onFormEvent(formId, message)`，在那里 `refreshForm(formId)`。
- `onAddForm` 必须**同步**返回初始数据（不能等网络），再异步拉取并 `formProvider.updateForm`。
- `updateDuration: 2` 单位是 30 分钟（=1 小时），`updateDuration` 与 `scheduledUpdateTime` 同配时前者优先，每天每卡最多 50 次。
- `@Entry(storage)` + `LocalStorageProp('key')` 的 key 必须与 `createFormBindingData` 字段名完全一致；`build()` 里不要写本地变量和 console。
- 失败 fallback 通过错误消息里是否含 `401` / `地址` 区分「认证失败」「未配置地址」「更新失败，点击重试」。

### 3.7 超阈值通知
- 权限：`notificationManager.requestEnableNotification(this.context)` 要放在 `windowStage.loadContent` 回调成功之后，且先 `isNotificationEnabled()`。
- 发通知前再查 `notificationManager.isNotificationEnabledSync()`，未开启直接跳过（不发也不记标记）。
- 去重 key：`alerted_<resetsAtMs>_t<threshold>` 存首选项；用量回落到阈值以下时删除标记（进入新账期可再次提醒）；阈值变化时 key 不同，自然重新提醒。
- 卡片上的“用量超 N%”徽标与通知开关独立，但都读同一份设置。
- Mock 96.1% 的 `mock-server.mjs` 可快速验证 95% 告警；调阈值到 50% 验证切换阈值后的提醒。

### 3.8 毛玻璃
- 桌面卡片背景毛玻璃需要 AGC 开放能力 + 手动签名；当前用 `form_config.json` 的 `"transparencyEnabled": true` + 半透明渐变近似，真机效果可接受。

### 3.9 应用看板 UI 要点
- 首页做加载/错误/重试/空配置四种状态；401 错误态给「去设置」按钮；空地址提示「请点击右上角设置填写」。
- 顶部栏：「设置」按钮 + 「刷新」按钮；刷新走 `loadData(true)`（带 `fresh=1`），底部显示 `更新于 HH:MM:SS` + `缓存/实时数据`。

---

## 4. 构建、部署与真机调试（DevEco CLI / hdc）

### 4.1 hvigor daemon `00306056 Specification Limit Violation`
- **现象**：`devecocli build` 偶发 `hvigor ERROR: 00306056 ... daemon process was stopped`。
- **办法**：`sleep 10~14` 后重试即可，无需改配置。连续失败再考虑 `hvigor` daemon 清理。

### 4.2 设备锁屏
- `devecocli run` / 启动应用报 `Error Code:10106102 The device screen is locked ... cannot be unlocked automatically`。
- `power-shell wakeup` + `uitest uiInput swipe` 只能亮屏，开发者模式无法自动解锁（`ui layout` 可见 `ScreenLockRootComponent`/`BouncerView`）。需要人工解锁后再操作。
- 安装 HAP：`cd` 到 `entry/build/default/outputs/default` 用相对路径 `hdc install entry-default-signed.hap`（绝对路径会报 `Error opening file`）。

### 4.3 截图与 UI 操作
- `devecocli ui screenshot --path xxx.png` **必须是 .png**（jpg 会报 `Screenshot path must be an existing directory or a PNG file`）；截图偏暗/尺寸大可用 Pillow `convert('RGB')` 后存 JPEG，`thumbnail((450,1000))` 便于查看。
- 输入文本用 `uitest uiInput inputText x y "text"`；清空输入框用退格 keyEvent 2055 不稳定，改用 `aa force-stop` + `aa start` 重开再输入。
- `devecocli ui layout --device <serial> --mode simplified` 可拿到控件树与坐标，用来定位点击位置。
- `hilog -x | grep TokenPlan`（或 `devecocli` 对应日志命令）看 `hilog.info/error` 输出。

### 4.4 签名配置
- `build-profile.json5` 的 `signingConfigs` 含证书路径与明文口令，**不要提交/归档**。分享工程时替换为占位符，让对方用 DevEco Studio 自动签名重新生成。

### 4.5 Windows 环境注意
- Bash 工具里不要内嵌 `powershell -Command`（会被安全策略拦截），需要 PowerShell 时用单独的 PowerShell 工具。
- 归档/复制文件时排除 `.hvigor`、`build`、`oh_modules`（体积大且可再生成）。

---

## 5. 云服务器（ECS）迁移

### 5.1 找到本地已保存的 ECS 连接
- 阿里云客户端把连接存在 `~/.aliyun/`：`secrets.json`（v2，`password` 是 base64 的 Electron `safeStorage` 密文，前缀 `v10`）、`acs-cfg.json`、`servers/windows/*.rdp`、`records/*.cast`（SSH 会话录像，能看到服务器 IP/系统）。
- 解密思路（仅用于取回自己的凭据）：`%APPDATA%\Alibaba Cloud Client\Local State` 的 `os_crypt.encrypted_key`（base64，去 `DPAPI` 前缀，经 Windows DPAPI `CryptUnprotectData` 得 32 字节 key）→ `AESGCM(key).decrypt(nonce=raw[3:15], ct=raw[15:])`。
- 更简单：直接问用户，或让用户在本机终端用已保存的连接；不要依赖解密。

### 5.2 SSH/SFTP 与部署
- 用 Python `paramiko`（`py -3.14 -m pip install paramiko`）做 SSH/SFTP 自动化，适合 Windows 环境且无需额外二进制。
- 服务器上以 `root` 操作，创建无登录用户 `tokenplan` 跑服务（`useradd -r -s /usr/sbin/nologin`）。
- `chown -R tokenplan:tokenplan /opt/tokenplan-service`，`.bailian` 目录 `700`、文件 `600`（含 refresh token，敏感）。
- systemd 加固：`NoNewPrivileges=true`、`PrivateTmp=true`、`ProtectSystem=strict`、`ProtectHome=true`、`ReadWritePaths=/opt/tokenplan-service`。

### 5.3 服务器上已有 Caddy 时新增站点
- 备份 `/etc/caddy/Caddyfile`；在文件末尾追加独立站点块（新的端口），用 `handle @matcher { reverse_proxy 127.0.0.1:3101 }` + `handle { respond 404 }`，只放行必要路径。
- `:7444` 这类非标准端口要在云安全组放行入方向 TCP。
- 验证三步：`curl http://127.0.0.1:3101/health` → `curl http://<ECS_HOST>:7444/tokenplan`（401）→ 带 `-u` 的请求（200）→ 手机浏览器/应用设置页测试连接。
- 不要动同机其他站点（如已有 7443 反代、frps 等）。

### 5.4 手机直连云服务器
- 应用默认地址改成云服务器公网地址后，手机在任意网络（不必同一 Wi-Fi）都能刷；前提：服务端配好 Basic Auth（公网暴露必须）、安全组放行、OAuth 会话已在服务器上可用。
- 风险：明文 HTTP 的 Basic 凭据可被中间人看到；长期建议 HTTPS 或限制源 IP。

---

## 6. 安全与归档

- 敏感清单：`.ecs_auth.txt`、`DEPLOY_ECS.md`、`API.md`、`HARNESS_CARD_BRIEF.md`、`AppConfig.ets`（默认地址/旧局域网地址）、`Settings.ets`（提示文案）、`build-profile.json5`（证书路径与密码）、memory 笔记、`~/.bailian`、`~/.aliyun`、设备序列号。
- 归档做法：只复制源码与配置模板；把 IP/密码/证书路径/序列号替换成 `<ECS_HOST>` `<PC_LAN_IP>` `<USER>` `<AUTH_PASS>` 等占位符；**不复制** `.ecs_auth.txt`、`build/`、`.hvigor/`、`oh_modules/`；最后用 `grep -rE "<真实IP>|<真实密码>|<用户名>"` 复核是否残留。
- 文档里写清占位符含义和首次使用怎么填，避免别人拿到跑不起来。
