# 给编程 AI 的提示词（鸿蒙 Token Plan 桌面卡片）

把下面整段复制给你的鸿蒙编程 AI（如 DevEco 里的 CodeGenie / Claude Code 等），让它生成并接入卡片：

---

请在一个 HarmonyOS Stage 模型工程（ArkTS，API 12+）里新增一张服务卡片（Form Kit），用于定期展示 Token Plan 用量。

## 一、数据接口（已在本机启动，直接可用）

- 地址（局域网/服务器）：`GET http://<DATA_HOST>:3100/tokenplan`
- 备用（本机/模拟器）：`http://127.0.0.1:3100/tokenplan`
- 返回 JSON：
  - `ok: boolean`
  - `monthly.usedPercent: number`（0-100，如 51.9）
  - `monthly.remainingPercent: number`
  - `monthly.resetsAtMs: number`（毫秒时间戳）
  - `monthly.usedCredits / totalCredits / promoUsedCredits / promoTotalCredits: number | null`（Credits 已用/总量；接口失败时为 null，展示需容错）
  - `harness: Array<{ title, unit, used, total, available, usedPercent, status, periodEnd }>`（7 项工具额度）
  - `cached: boolean`、`cacheAgeMs: number`（缓存命中时生成时间可能已过 60 秒，展示可标注“缓存”）
- 健康检查：`GET /health` 返回 `{"ok":true}`
- 需要联网权限：`ohos.permission.INTERNET`。

## 二、卡片要求

1. **form_config.json**（`entry/src/main/resources/base/profile/form_config.json`）：
   - 名称 `TokenPlanCard`，`uiSyntax: "arkts"`，`isDefault: true`
   - `src: "./ets/tokenplanwidget/pages/TokenPlanCard.ets"`
   - 尺寸建议 `2*2` 或 `2*4`，`defaultDimension: "2*2"`
   - 定时刷新：`updateEnabled: true`，`updateDuration: 2`（= 2×30 分钟 = 1 小时；注意单位是 30 分钟，0 表示不启用，`updateDuration` 与 `scheduledUpdateTime` 同时配时前者优先，每天每卡最多 50 次定时刷新）
2. **FormExtensionAbility**（如 `ets/tokenplanwidget/TokenPlanFormAbility.ets`）：
   - `onAddForm` 必须**同步**返回默认/缓存数据，不能等网络：返回 `formBindingData.createFormBindingData({ monthlyUsed: '--', resetText: '加载中…' })`
   - 然后在 `onAddForm` / `onUpdateForm` 里异步 `http.createHttp()` 请求上面的接口，成功后 `formProvider.updateForm(formId, formBindingData.createFormBindingData(data))`
   - 请求失败保留上次数据并显示"更新失败"；捕获 `BusinessError`，用 `hilog` 打日志
   - `onRemoveForm` 清理；整卡点击用 `postCardAction(this, { action: 'message', params: { action: 'refresh' } })` 触发 `onFormEvent`，在 `onFormEvent` 里重新拉数据并 `updateForm`（不要用 router 跳应用）；若用 `setFormNextRefreshTime` 最短 5 分钟
   - 用量 ≥95% 时发系统通知（`notificationManager.publish`，固定 id，按账期用 preferences 去重只提醒一次，回落到 95% 以下时清除标记）；通知权限需在 `windowStage.loadContent` 成功回调后再 `requestEnableNotification`
   - 卡片展示 Credits 行（千分位格式化，如 `Credits 104,338 / 200,000`），字段缺失显示 `Credits -- / --`
   - 可选：用 `@ohos.data.preferences` 缓存上次成功结果，`onAddForm` 先读缓存再刷新
3. **卡片 UI**（`TokenPlanCard.ets`）：
   - 使用 `@Entry(storage)` + `LocalStorageProp('key')`，key 与 `createFormBindingData` 的字段名**完全一致**
   - 展示：本月已用百分比（大字号）、剩余额度、重置日期、以及 7 项工具的 `available/total` 列表（可滚动或取重点几项）
   - 卡片内不能做复杂动画/定时器；`build()` 里不要写本地变量和 console
4. **module.json5** 的 `extensionAbilities` 中注册该 FormExtensionAbility，`type: "form"`，`metadata` 指向 `$profile:form_config`；补 `requestPermissions` 中 `ohos.permission.INTERNET`。
5. ArkTS 约束：不用 any/unknown、解构赋值；回调和箭头函数参数显式标类型；`new Map<string, number>()` 要显式泛型；自定义 interface 加业务前缀避免重名；`@State` 等成员名不叫 value/width/height 等通用属性名。

## 三、验收

- 桌面添加卡片后立即显示"加载中"或缓存值，随后更新为真实数据
- 约 1 小时后（或手动触发刷新）`onUpdateForm` 被调用且数据更新
- 断网时不崩溃、保留旧数据
