# DevEco CLI / hdc / uitest 速查

以下命令在 Windows（Git Bash）下实测可用；`devecocli` 与 `hdc` 需在 PATH 中，`hdc` 位于
`<DevEco Studio>/sdk/default/openharmony/toolchains/hdc.exe`。

## 构建与运行

```bash
# 构建（默认 product）
devecocli build --product default

# 直接构建+安装+启动到真机
devecocli run --skip-build --device "<设备名>"

# 只安装（必须相对路径；先 cd 到输出目录）
cd entry/build/default/outputs/default
hdc install entry-default-signed.hap

# 重开应用
hdc shell aa force-stop com.example.tokenplancard
hdc shell aa start -a EntryAbility -b com.example.tokenplancard
```

- 构建偶发 `hvigor ERROR: 00306056 Specification Limit Violation ... daemon process was stopped`：等 10~14 秒重试。
- `devecocli run` 报 `Error Code:10106102 The device screen is locked ... cannot be unlocked automatically`：手机锁屏，需人工解锁（开发者模式不能自动解锁）。

## 截图与界面操作

```bash
# 截图：--path 必须是 .png（不能是 jpg）
devecocli ui screenshot --path shot.png

# 简化控件树（含坐标，用来定位点击点）
devecocli ui layout --device <serial> --mode simplified

# 亮屏 / 解锁滑动
hdc shell power-shell wakeup
hdc shell uitest uiInput swipe 360 1200 360 300 200
hdc shell uitest uiInput keyEvent Home

# 点击 / 输入文本（坐标为物理像素，来自 ui layout 或截图）
hdc shell uitest uiInput click 360 500
hdc shell uitest uiInput inputText 360 500 "demo"
```

- 清空输入框用退格（keyEvent 2055）不稳定；更稳的是 `aa force-stop` + `aa start` 重开后重新输入。
- 截图太大太暗时可用 Pillow 处理：`Image.open('shot.png').convert('RGB').save('shot.jpg', quality=80)`，缩略 `thumbnail((450,1000))`。

## 日志与状态

```bash
hdc shell hilog -x | grep -E "TokenPlan|testTag"
hdc shell bm dump -n com.example.tokenplancard | head -40
```

## 工程侧 HTTP / 通知调试

- 模拟 401：`AUTH_USER=demo AUTH_PASS=change-me node server.mjs`，看卡片是否显示「认证失败，请在应用设置中填写账号密码」、首页错误态是否有「去设置」。
- 模拟 ≥阈值：`node mock-server.mjs`（默认 96.1%，端口 3199，`MOCK_USED=96.1 node mock-server.mjs` 可改）。
- 通知只弹一次：同账期（`resetsAtMs`）内重复刷新不会重复弹；把 mock 的 `MOCK_USED` 改成 40 再改回 96.1 可验证“回落后清除标记”。
