import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { router } from '@kit.ArkUI';
import { buildAuthHeaders } from '../common/AuthUtil';
import {
  TpSettings,
  getSettingsSync,
  buildRequestUrl,
  DEFAULT_ALERT_THRESHOLD
} from '../common/AppConfig';

const TAG: string = 'TokenPlanIndex';
const DOMAIN: number = 0xFF01;

interface TpHarnessItem {
  title: string;
  unit: string;
  used: number;
  total: number;
  available: number;
  usedPercent: number;
  status: string;
  periodEnd: string;
}

interface TpMonthly {
  usedPercent: number;
  remainingPercent: number;
  resetsAt: string;
  resetsAtMs: number;
  hasQuotaData: boolean;
  usedCredits: number | null;
  totalCredits: number | null;
  promoUsedCredits: number | null;
  promoTotalCredits: number | null;
}

interface TpPayload {
  ok: boolean;
  generatedAt: string;
  monthly: TpMonthly;
  harness: TpHarnessItem[];
  cached: boolean;
}

function padTwo(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

function formatDate(iso: string): string {
  if (!iso) {
    return '--';
  }
  const d: Date = new Date(iso);
  if (Number.isNaN(d.getTime())) {
    return '--';
  }
  return `${d.getFullYear()}-${padTwo(d.getMonth() + 1)}-${padTwo(d.getDate())}`;
}

function formatTime(iso: string): string {
  if (!iso) {
    return '--';
  }
  const d: Date = new Date(iso);
  if (Number.isNaN(d.getTime())) {
    return '--';
  }
  return `${padTwo(d.getHours())}:${padTwo(d.getMinutes())}:${padTwo(d.getSeconds())}`;
}

function formatNumber(n: number): string {
  const s: string = `${Math.round(n)}`;
  let out: string = '';
  let count: number = 0;
  for (let i = s.length - 1; i >= 0; i--) {
    out = s.charAt(i) + out;
    count++;
    if (count % 3 === 0 && i > 0) {
      out = ',' + out;
    }
  }
  return out;
}

function errorText(err: BusinessError): string {
  return `code=${err.code} message=${err.message}`;
}

@Entry
@Component
struct Index {
  @State loading: boolean = true;
  @State refreshing: boolean = false;
  @State errorMsg: string = '';
  @State usedPercent: number = 0;
  @State remainingPercent: number = 0;
  @State resetsAt: string = '';
  @State usedCredits: number = 0;
  @State totalCredits: number = 0;
  @State hasCredits: boolean = false;
  @State harness: TpHarnessItem[] = [];
  @State updatedAt: string = '';
  @State cached: boolean = false;
  @State alertThreshold: number = DEFAULT_ALERT_THRESHOLD;
  private cfgUrl: string = '';
  private cfgUser: string = '';
  private cfgPass: string = '';
  private cfgLoaded: boolean = false;

  aboutToAppear(): void {
    this.loadConfig();
    this.loadData(false);
  }

  // 从设置页返回后重新读取配置；若接口地址或账号密码有变化则自动重新拉取
  onPageShow(): void {
    if (!this.cfgLoaded) {
      return;
    }
    const prevUrl: string = this.cfgUrl;
    const prevUser: string = this.cfgUser;
    const prevPass: string = this.cfgPass;
    this.loadConfig();
    if (prevUrl !== this.cfgUrl || prevUser !== this.cfgUser || prevPass !== this.cfgPass) {
      this.loading = true;
      this.loadData(false);
    }
  }

  private loadConfig(): void {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const s: TpSettings = getSettingsSync(ctx);
    this.cfgUrl = s.dataUrl;
    this.cfgUser = s.username;
    this.cfgPass = s.password;
    this.alertThreshold = s.alertThreshold;
    this.cfgLoaded = true;
  }

  private async loadData(fresh: boolean): Promise<void> {
    this.refreshing = true;
    this.errorMsg = '';
    const url: string = buildRequestUrl(this.cfgUrl, fresh);
    if (url === '') {
      this.errorMsg = '尚未配置数据接口地址，请点击右上角“设置”填写。';
      this.loading = false;
      this.refreshing = false;
      return;
    }
    const request: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await request.request(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 10000,
        readTimeout: 10000,
        expectDataType: http.HttpDataType.STRING,
        header: buildAuthHeaders(this.cfgUser, this.cfgPass)
      });
      if (resp.responseCode !== http.ResponseCode.OK) {
        throw new Error(`HTTP ${resp.responseCode}`);
      }
      const raw: string = resp.result as string;
      const payload: TpPayload = JSON.parse(raw) as TpPayload;
      if (!payload.ok) {
        throw new Error('接口返回 ok=false');
      }
      this.applyPayload(payload);
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'loadData failed: %{public}s', errorText(be));
      this.errorMsg = `数据加载失败（${errorText(be)}）`;
    } finally {
      request.destroy();
      this.loading = false;
      this.refreshing = false;
    }
  }

  private applyPayload(payload: TpPayload): void {
    this.usedPercent = payload.monthly.usedPercent;
    this.remainingPercent = payload.monthly.remainingPercent;
    this.resetsAt = payload.monthly.resetsAt;
    this.harness = payload.harness;
    this.updatedAt = formatTime(payload.generatedAt);
    this.cached = payload.cached;
    if (payload.monthly.usedCredits !== null && payload.monthly.totalCredits !== null) {
      this.usedCredits = payload.monthly.usedCredits;
      this.totalCredits = payload.monthly.totalCredits;
      this.hasCredits = true;
    } else {
      this.hasCredits = false;
    }
  }

  @Builder
  metricCard() {
    Column() {
      Row() {
        Text('本月用量')
          .fontSize(15)
          .fontColor('#5B6B82')
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
        if (this.usedPercent >= this.alertThreshold) {
          Text(`已超 ${this.alertThreshold}%`)
            .fontSize(12)
            .fontColor('#FFFFFF')
            .backgroundColor('#E54D42')
            .padding({ left: 10, right: 10, top: 3, bottom: 3 })
            .borderRadius(12)
        }
      }
      .width('100%')

      Row() {
        Text(`${this.usedPercent}`)
          .fontSize(64)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.usedPercent >= 90 ? '#E54D42' : '#1F3A5F')
        Text('%')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.usedPercent >= 90 ? '#E54D42' : '#1F3A5F')
          .margin({ left: 2, bottom: 14 })
        Blank()
        Column() {
          Text(`剩余 ${this.remainingPercent}%`)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#2B6CB0')
          Text(`重置 ${formatDate(this.resetsAt)}`)
            .fontSize(12)
            .fontColor('#8A94A6')
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.End)
        .margin({ bottom: 10 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)

      Progress({ value: this.usedPercent, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(12)
        .color(this.usedPercent >= 90 ? '#E54D42' : '#2B6CB0')
        .backgroundColor('#E4EBF5')
        .margin({ top: 16 })

      Row() {
        Text('Credits')
          .fontSize(13)
          .fontColor('#8A94A6')
        Blank()
        Text(this.hasCredits ? `${formatNumber(this.usedCredits)} / ${formatNumber(this.totalCredits)}` : '-- / --')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor('#1F3A5F')
      }
      .width('100%')
      .margin({ top: 18 })
    }
    .width('100%')
    .padding(22)
    .backgroundColor('#FFFFFF')
    .borderRadius(24)
    .shadow({ radius: 24, color: '#142B6CB0', offsetX: 0, offsetY: 8 })
  }

  @Builder
  harnessCard() {
    Column() {
      Row() {
        Text('Harness 工具权益')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#1F3A5F')
          .layoutWeight(1)
        Text(`${this.harness.length} 项`)
          .fontSize(12)
          .fontColor('#8A94A6')
      }
      .width('100%')
      .margin({ bottom: 4 })

      ForEach(this.harness, (item: TpHarnessItem) => {
        Column() {
          Row() {
            Text(item.title)
              .fontSize(14)
              .fontColor('#2A3446')
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(`${item.used} / ${item.total} ${item.unit}`)
              .fontSize(12)
              .fontColor('#5B6B82')
          }
          .width('100%')

          Progress({ value: item.usedPercent, total: 100, type: ProgressType.Linear })
            .width('100%')
            .height(4)
            .color(item.usedPercent >= 90 ? '#E54D42' : '#4A90D9')
            .backgroundColor('#EDF2F9')
            .margin({ top: 8 })
        }
        .width('100%')
        .margin({ top: 14 })
      }, (item: TpHarnessItem) => `${item.title}-${item.used}`)
    }
    .width('100%')
    .padding(20)
    .backgroundColor('#FFFFFF')
    .borderRadius(24)
    .shadow({ radius: 20, color: '#0F2B6CB0', offsetX: 0, offsetY: 6 })
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 背景渐变
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 160,
          colors: [['#DCEAFE', 0.0], ['#F3F7FD', 0.45], ['#FFFFFF', 1.0]]
        })

      Column() {
        // 顶部标题栏
        Row() {
          Column() {
            Text('Token Plan')
              .fontSize(26)
              .fontWeight(FontWeight.Bold)
              .fontColor('#16263D')
            Text('月度用量看板')
              .fontSize(13)
              .fontColor('#6B7A90')
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button() {
            Text('设置')
              .fontSize(14)
              .fontColor('#2B6CB0')
              .fontWeight(FontWeight.Medium)
          }
          .height(40)
          .padding({ left: 16, right: 16 })
          .backgroundColor('#1A2B6CB0')
          .borderRadius(20)
          .margin({ right: 10 })
          .onClick(() => {
            router.pushUrl({ url: 'pages/Settings' });
          })

          Button() {
            if (this.refreshing) {
              LoadingProgress()
                .width(22)
                .height(22)
                .color('#FFFFFF')
            } else {
              Text('刷新')
                .fontSize(14)
                .fontColor('#FFFFFF')
                .fontWeight(FontWeight.Medium)
            }
          }
          .height(40)
          .padding({ left: 20, right: 20 })
          .backgroundColor('#2B6CB0')
          .borderRadius(20)
          .onClick(() => {
            this.loadData(true);
          })
        }
        .width('100%')
        .margin({ top: 12, bottom: 20 })

        if (this.loading) {
          Column() {
            LoadingProgress()
              .width(48)
              .height(48)
              .color('#2B6CB0')
            Text('正在获取用量数据…')
              .fontSize(14)
              .fontColor('#6B7A90')
              .margin({ top: 12 })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .margin({ top: 120 })
        } else if (this.errorMsg !== '') {
          Column() {
            Text('!')
              .fontSize(36)
              .fontWeight(FontWeight.Bold)
              .fontColor('#E54D42')
              .width(64)
              .height(64)
              .textAlign(TextAlign.Center)
              .backgroundColor('#FDECEA')
              .borderRadius(32)
            Text(this.errorMsg)
              .fontSize(14)
              .fontColor('#B23B33')
              .textAlign(TextAlign.Center)
              .margin({ top: 16, left: 24, right: 24 })
            Text('请确认电脑端 tokenplan-card 服务正在运行，且手机与电脑在同一 Wi-Fi；如服务端开启了认证，请在“设置”中填写账号密码。')
              .fontSize(12)
              .fontColor('#8A94A6')
              .textAlign(TextAlign.Center)
              .margin({ top: 10, left: 24, right: 24 })
            Row() {
              Button('重试')
                .fontSize(14)
                .height(40)
                .padding({ left: 28, right: 28 })
                .backgroundColor('#2B6CB0')
                .fontColor('#FFFFFF')
                .onClick(() => {
                  this.loading = true;
                  this.loadData(true);
                })
              Button('去设置')
                .fontSize(14)
                .height(40)
                .padding({ left: 28, right: 28 })
                .backgroundColor('#1A2B6CB0')
                .fontColor('#2B6CB0')
                .margin({ left: 12 })
                .onClick(() => {
                  router.pushUrl({ url: 'pages/Settings' });
                })
            }
            .margin({ top: 20 })
          }
          .width('100%')
          .margin({ top: 80 })
        } else {
          this.metricCard()
          this.harnessCard()
        }

        Blank()

        Row() {
          Text(this.updatedAt !== '' ? `更新于 ${this.updatedAt}` : '')
            .fontSize(12)
            .fontColor('#8A94A6')
          Blank()
          Text(this.cached ? '缓存数据' : '实时数据')
            .fontSize(12)
            .fontColor(this.cached ? '#B98900' : '#3A9B6E')
        }
        .width('100%')
        .margin({ bottom: 14 })
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 10 })
    }
    .width('100%')
    .height('100%')
  }
}
