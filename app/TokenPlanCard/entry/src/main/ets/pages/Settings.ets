import { common } from '@kit.AbilityKit';
import { router, promptAction } from '@kit.ArkUI';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { buildAuthHeaders } from '../common/AuthUtil';
import {
  TpSettings,
  defaultSettings,
  getSettingsSync,
  saveSettings,
  resetSettingsSync,
  buildRequestUrl,
  DEFAULT_DATA_URL,
  DEFAULT_ALERT_THRESHOLD
} from '../common/AppConfig';

const TAG: string = 'TokenPlanSettings';
const DOMAIN: number = 0xFF03;

interface TpProbeMonthly {
  usedPercent: number;
}

interface TpProbe {
  ok: boolean;
  monthly: TpProbeMonthly;
}

@Entry
@Component
struct Settings {
  @State dataUrl: string = DEFAULT_DATA_URL;
  @State username: string = '';
  @State password: string = '';
  @State threshold: number = DEFAULT_ALERT_THRESHOLD;
  @State thresholdText: string = `${DEFAULT_ALERT_THRESHOLD}`;
  @State alertEnabled: boolean = true;
  @State testing: boolean = false;
  @State testResult: string = '';
  @State testOk: boolean = false;
  private settingsContext: common.Context | undefined = undefined;

  aboutToAppear(): void {
    this.settingsContext = getContext(this) as common.UIAbilityContext;
    const s: TpSettings = getSettingsSync(this.settingsContext);
    this.dataUrl = s.dataUrl;
    this.username = s.username;
    this.password = s.password;
    this.threshold = s.alertThreshold;
    this.thresholdText = `${s.alertThreshold}`;
    this.alertEnabled = s.alertEnabled;
  }

  private toast(msg: string): void {
    try {
      promptAction.showToast({ message: msg, duration: 1800 });
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'toast failed: %{public}s', JSON.stringify(err));
    }
  }

  private parsedThreshold(): number {
    const n: number = Number(this.thresholdText);
    if (Number.isNaN(n)) {
      return this.threshold;
    }
    if (n < 1) {
      return 1;
    }
    if (n > 100) {
      return 100;
    }
    return Math.round(n);
  }

  private async save(): Promise<void> {
    if (this.settingsContext === undefined) {
      return;
    }
    const url: string = buildRequestUrl(this.dataUrl, false);
    if (url === '') {
      this.toast('请填写数据接口地址');
      return;
    }
    const s: TpSettings = {
      dataUrl: this.dataUrl.trim(),
      username: this.username,
      password: this.password,
      alertThreshold: this.parsedThreshold(),
      alertEnabled: this.alertEnabled
    };
    try {
      await saveSettings(this.settingsContext, s);
      this.threshold = s.alertThreshold;
      this.thresholdText = `${s.alertThreshold}`;
      this.toast('设置已保存');
      router.back();
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'save failed: code=%{public}d message=%{public}s', be.code, be.message);
      this.toast(`保存失败：${be.message}`);
    }
  }

  private reset(): void {
    if (this.settingsContext === undefined) {
      return;
    }
    const s: TpSettings = resetSettingsSync(this.settingsContext);
    this.dataUrl = s.dataUrl;
    this.username = s.username;
    this.password = s.password;
    this.threshold = s.alertThreshold;
    this.thresholdText = `${s.alertThreshold}`;
    this.alertEnabled = s.alertEnabled;
    this.testResult = '';
    this.toast('已恢复默认设置');
  }

  private async testConnection(): Promise<void> {
    if (this.testing) {
      return;
    }
    this.testing = true;
    this.testResult = '';
    const url: string = buildRequestUrl(this.dataUrl, true);
    if (url === '') {
      this.testResult = '请先填写数据接口地址';
      this.testOk = false;
      this.testing = false;
      return;
    }
    const request: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await request.request(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 10000,
        readTimeout: 10000,
        expectDataType: http.HttpDataType.STRING,
        header: buildAuthHeaders(this.username, this.password)
      });
      if (resp.responseCode === http.ResponseCode.OK) {
        const raw: string = resp.result as string;
        const payload: TpProbe = JSON.parse(raw) as TpProbe;
        if (payload.ok === true && payload.monthly !== undefined) {
          const used: number = Number(payload.monthly.usedPercent);
          this.testOk = true;
          this.testResult = `连接成功，当前已用 ${used}%`;
        } else {
          this.testOk = false;
          this.testResult = '连接成功，但返回数据格式不符合预期';
        }
      } else if (resp.responseCode === http.ResponseCode.UNAUTHORIZED) {
        this.testOk = false;
        this.testResult = '认证失败（401）：请检查用户名和密码';
      } else {
        this.testOk = false;
        this.testResult = `连接失败：HTTP ${resp.responseCode}`;
      }
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'testConnection failed: code=%{public}d message=%{public}s', be.code, be.message);
      this.testOk = false;
      this.testResult = `连接失败：${be.message}`;
    } finally {
      request.destroy();
      this.testing = false;
    }
  }

  @Builder
  sectionTitle(title: string) {
    Text(title)
      .fontSize(13)
      .fontWeight(FontWeight.Bold)
      .fontColor('#6B7A90')
      .width('100%')
      .margin({ top: 18, bottom: 8, left: 4 })
  }

  // 带说明文字的表单块；不设 width('100%')，放在 Row 里时由外层 Row 包一层 layoutWeight 分配宽度
  @Builder
  fieldLabel(label: string, hint: string) {
    Column() {
      Text(label)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#1F3A5F')
      if (hint !== '') {
        Text(hint)
          .fontSize(11)
          .fontColor('#8A94A6')
          .margin({ top: 2 })
      }
    }
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 160,
          colors: [['#DCEAFE', 0.0], ['#F3F7FD', 0.45], ['#FFFFFF', 1.0]]
        })

      Column() {
        // 顶部栏
        Row() {
          Button() {
            Text('‹ 返回')
              .fontSize(15)
              .fontColor('#2B6CB0')
              .fontWeight(FontWeight.Medium)
          }
          .height(40)
          .padding({ left: 14, right: 16 })
          .backgroundColor('#1A2B6CB0')
          .borderRadius(20)
          .onClick(() => {
            router.back();
          })

          Text('设置')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor('#16263D')
            .layoutWeight(1)
            .textAlign(TextAlign.Center)

          Text('').width(76)
        }
        .width('100%')
        .margin({ top: 8, bottom: 8 })

        Scroll() {
          Column() {
            // 数据源
            Text('数据接口').fontSize(13).fontWeight(FontWeight.Bold).fontColor('#6B7A90')
              .width('100%').margin({ top: 8, bottom: 8, left: 4 })

            Column() {
              this.fieldLabel('接口地址', 'tokenplan-card 服务地址，例如云服务器：http://<ECS_HOST>:7444/tokenplan')
              TextInput({ text: this.dataUrl, placeholder: DEFAULT_DATA_URL })
                .fontSize(14)
                .fontColor('#1F3A5F')
                .placeholderColor('#A8B3C4')
                .height(44)
                .backgroundColor('#F1F5FB')
                .borderRadius(12)
                .margin({ top: 8 })
                .onChange((value: string) => {
                  this.dataUrl = value;
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor('#FFFFFF')
            .borderRadius(20)
            .shadow({ radius: 16, color: '#0F2B6CB0', offsetX: 0, offsetY: 4 })

            // 账号密码
            Text('认证信息').fontSize(13).fontWeight(FontWeight.Bold).fontColor('#6B7A90')
              .width('100%').margin({ top: 18, bottom: 8, left: 4 })

            Column() {
              this.fieldLabel('账号（ID）', '服务端开启 Basic Auth 时填写；未开启可留空')
              TextInput({ text: this.username, placeholder: '用户名' })
                .fontSize(14)
                .fontColor('#1F3A5F')
                .placeholderColor('#A8B3C4')
                .height(44)
                .backgroundColor('#F1F5FB')
                .borderRadius(12)
                .margin({ top: 8 })
                .onChange((value: string) => {
                  this.username = value;
                })

              Divider().strokeWidth(1).color('#EDF2F9').margin({ top: 14, bottom: 14 })

              this.fieldLabel('密码', '通过 HTTP Basic Auth 随请求发送')
              TextInput({ text: this.password, placeholder: '密码' })
                .type(InputType.Password)
                .fontSize(14)
                .fontColor('#1F3A5F')
                .placeholderColor('#A8B3C4')
                .height(44)
                .backgroundColor('#F1F5FB')
                .borderRadius(12)
                .margin({ top: 8 })
                .onChange((value: string) => {
                  this.password = value;
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor('#FFFFFF')
            .borderRadius(20)
            .shadow({ radius: 16, color: '#0F2B6CB0', offsetX: 0, offsetY: 4 })

            // 提醒设置
            Text('用量提醒').fontSize(13).fontWeight(FontWeight.Bold).fontColor('#6B7A90')
              .width('100%').margin({ top: 18, bottom: 8, left: 4 })

            Column() {
              Row() {
                Row() {
                  this.fieldLabel('提醒阈值', `用量百分比达到该值时弹出系统通知（1-100）`)
                }
                .layoutWeight(1)
                Text(`${this.thresholdText}%`)
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.threshold >= 90 ? '#E54D42' : '#2B6CB0')
                  .margin({ left: 12 })
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)

              Slider({
                value: this.threshold,
                min: 1,
                max: 100,
                step: 1,
                style: SliderStyle.OutSet
              })
                .width('100%')
                .selectedColor(this.threshold >= 90 ? '#E54D42' : '#2B6CB0')
                .trackColor('#E4EBF5')
                .blockColor('#FFFFFF')
                .margin({ top: 8 })
                .onChange((value: number) => {
                  this.threshold = Math.round(value);
                  this.thresholdText = `${this.threshold}`;
                })

              Divider().strokeWidth(1).color('#EDF2F9').margin({ top: 10, bottom: 12 })

              Row() {
                Row() {
                  this.fieldLabel('超阈值通知', '关闭后卡片仍会显示告警文字，但不弹系统通知')
                }
                .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.alertEnabled })
                  .selectedColor('#2B6CB0')
                  .margin({ left: 12 })
                  .onChange((isOn: boolean) => {
                    this.alertEnabled = isOn;
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .padding(16)
            .backgroundColor('#FFFFFF')
            .borderRadius(20)
            .shadow({ radius: 16, color: '#0F2B6CB0', offsetX: 0, offsetY: 4 })

            // 测试连接
            Button() {
              if (this.testing) {
                Row() {
                  LoadingProgress().width(18).height(18).color('#2B6CB0')
                  Text('测试中…').fontSize(14).fontColor('#2B6CB0').fontWeight(FontWeight.Medium).margin({ left: 8 })
                }
              } else {
                Text('测试连接').fontSize(14).fontColor('#2B6CB0').fontWeight(FontWeight.Medium)
              }
            }
            .width('100%')
            .height(44)
            .backgroundColor('#1A2B6CB0')
            .borderRadius(22)
            .margin({ top: 20 })
            .onClick(() => {
              this.testConnection();
            })

            if (this.testResult !== '') {
              Text(this.testResult)
                .fontSize(13)
                .fontColor(this.testOk ? '#3A9B6E' : '#B23B33')
                .width('100%')
                .textAlign(TextAlign.Center)
                .margin({ top: 10 })
            }

            // 恢复默认
            Button('恢复默认设置')
              .width('100%')
              .height(44)
              .fontSize(14)
              .fontColor('#6B7A90')
              .backgroundColor('#FFFFFF')
              .borderRadius(22)
              .border({ width: 1, color: '#DCE4EF' })
              .margin({ top: 14 })
              .onClick(() => {
                this.reset();
              })

            Text('修改后点击“保存”，卡片与首页将在下次刷新时生效；保存后自动返回首页。')
              .fontSize(11)
              .fontColor('#8A94A6')
              .width('100%')
              .textAlign(TextAlign.Center)
              .margin({ top: 14, bottom: 20 })
          }
          .width('100%')
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)

        // 底部保存按钮
        Button('保存设置')
          .width('100%')
          .height(48)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor('#2B6CB0')
          .borderRadius(24)
          .margin({ top: 8, bottom: 14 })
          .onClick(() => {
            this.save();
          })
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 10 })
    }
    .width('100%')
    .height('100%')
  }
}
