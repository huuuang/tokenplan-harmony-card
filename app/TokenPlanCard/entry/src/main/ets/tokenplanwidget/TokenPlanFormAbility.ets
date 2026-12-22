import { formBindingData, FormExtensionAbility, formInfo, formProvider } from '@kit.FormKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Want } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { preferences } from '@kit.ArkData';
import { buildAuthHeaders } from '../common/AuthUtil';
import { TpSettings, getSettingsSync, buildRequestUrl } from '../common/AppConfig';

const TAG: string = 'TokenPlanFormAbility';
const DOMAIN: number = 0xFF00;
const PREFS_NAME: string = 'tokenplan_alert';
const ALERT_NOTIFICATION_ID: number = 1001;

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

class TpFormData {
  monthlyUsed: string = '--';
  monthlyRemain: string = '--';
  resetDate: string = '加载中…';
  progressValue: number = 0;
  harnessCount: number = 0;
  updateTime: string = '';
  refreshTips: string = '点击刷新';
  refreshed: string = '0';
  alertText: string = '';
  creditsText: string = '';
}

function formatCredits(n: number): string {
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
    return '';
  }
  const d: Date = new Date(iso);
  if (Number.isNaN(d.getTime())) {
    return '';
  }
  return `${padTwo(d.getHours())}:${padTwo(d.getMinutes())}`;
}

function errorText(err: BusinessError): string {
  return `code=${err.code} message=${err.message}`;
}

export default class TokenPlanFormAbility extends FormExtensionAbility {
  private initialData(): TpFormData {
    const data: TpFormData = new TpFormData();
    return data;
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    const formId: string = want.parameters !== undefined ? String(want.parameters[formInfo.FormParam.IDENTITY_KEY] ?? '') : '';
    hilog.info(DOMAIN, TAG, 'onAddForm formId=%{public}s', formId);
    const initial: TpFormData = this.initialData();
    const binding: formBindingData.FormBindingData = formBindingData.createFormBindingData(initial);
    if (formId !== '') {
      this.refreshForm(formId);
    }
    return binding;
  }

  onUpdateForm(formId: string): void {
    hilog.info(DOMAIN, TAG, 'onUpdateForm formId=%{public}s', formId);
    this.refreshForm(formId);
  }

  onFormEvent(formId: string, message: string): void {
    hilog.info(DOMAIN, TAG, 'onFormEvent formId=%{public}s message=%{public}s', formId, message);
    this.refreshForm(formId);
  }

  onRemoveForm(formId: string): void {
    hilog.info(DOMAIN, TAG, 'onRemoveForm formId=%{public}s', formId);
  }

  onAcquireFormState(want: Want): formInfo.FormState {
    return formInfo.FormState.READY;
  }

  private async refreshForm(formId: string): Promise<void> {
    if (formId === '') {
      return;
    }
    try {
      const settings: TpSettings = getSettingsSync(this.context);
      const payload: TpPayload = await this.fetchPayload(settings);
      const data: TpFormData = this.toFormData(payload, settings.alertThreshold);
      const binding: formBindingData.FormBindingData = formBindingData.createFormBindingData(data);
      await formProvider.updateForm(formId, binding);
      hilog.info(DOMAIN, TAG, 'updateForm success formId=%{public}s used=%{public}s', formId, data.monthlyUsed);
      await this.maybeNotifyHighUsage(payload, settings.alertThreshold, settings.alertEnabled);
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'refreshForm failed: %{public}s', errorText(be));
      try {
        const fallback: TpFormData = this.initialData();
        const msg: string = `${be.message ?? ''}`;
        if (msg.indexOf('401') >= 0) {
          fallback.resetDate = '认证失败，请在应用设置中填写账号密码';
        } else if (msg.indexOf('地址') >= 0) {
          fallback.resetDate = '请在应用设置中填写接口地址';
        } else {
          fallback.resetDate = '更新失败，点击重试';
        }
        fallback.monthlyUsed = '--';
        fallback.monthlyRemain = '--';
        const failBinding: formBindingData.FormBindingData = formBindingData.createFormBindingData(fallback);
        await formProvider.updateForm(formId, failBinding);
      } catch (e2) {
        hilog.error(DOMAIN, TAG, 'updateForm fallback failed: %{public}s', errorText(e2 as BusinessError));
      }
    }
  }

  // 用量达到阈值时弹出系统通知；同一个账期（以 resetsAtMs 区分）只提醒一次
  private async maybeNotifyHighUsage(payload: TpPayload, threshold: number, alertEnabled: boolean): Promise<void> {
    const usedPercent: number = payload.monthly.usedPercent;
    const periodKey: string = `alerted_${payload.monthly.resetsAtMs}_t${threshold}`;
    try {
      if (!alertEnabled) {
        hilog.info(DOMAIN, TAG, 'high usage alert disabled by settings');
        return;
      }
      const store: preferences.Preferences = await preferences.getPreferences(this.context, { name: PREFS_NAME });
      if (usedPercent < threshold) {
        // 回落到阈值以下（如进入新账期或额度恢复）时清除标记，之后再超阈值可再次提醒
        if (store.getSync(periodKey, false) === true) {
          store.deleteSync(periodKey);
          await store.flush();
          hilog.info(DOMAIN, TAG, 'high usage alert flag cleared period=%{public}s', periodKey);
        }
        return;
      }
      const already: boolean = store.getSync(periodKey, false) === true;
      if (already) {
        hilog.info(DOMAIN, TAG, 'high usage already alerted for period=%{public}s', periodKey);
        return;
      }
      const enabled: boolean = notificationManager.isNotificationEnabledSync();
      hilog.info(DOMAIN, TAG, 'high usage used=%{public}s%% notifiedEnabled=%{public}s', `${usedPercent}`, `${enabled}`);
      if (!enabled) {
        return;
      }
      const request: notificationManager.NotificationRequest = {
        id: ALERT_NOTIFICATION_ID,
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: 'Token Plan 用量告警',
            text: `本月用量已达 ${usedPercent}%，超过 ${threshold}% 阈值，请注意控制使用。`
          }
        }
      };
      await notificationManager.publish(request);
      store.putSync(periodKey, true);
      await store.flush();
      hilog.info(DOMAIN, TAG, 'high usage notification published used=%{public}s%%', `${usedPercent}`);
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'maybeNotifyHighUsage failed: %{public}s', errorText(be));
    }
  }

  private async fetchPayload(settings: TpSettings): Promise<TpPayload> {
    const url: string = buildRequestUrl(settings.dataUrl, false);
    if (url === '') {
      throw new Error('尚未配置数据接口地址');
    }
    const request: http.HttpRequest = http.createHttp();
    try {
      let resp: http.HttpResponse;
      try {
        resp = await request.request(url, {
          method: http.RequestMethod.GET,
          connectTimeout: 10000,
          readTimeout: 10000,
          expectDataType: http.HttpDataType.STRING,
          header: buildAuthHeaders(settings.username, settings.password)
        });
      } catch (reqErr) {
        throw new Error(`请求失败: ${errorText(reqErr as BusinessError)}`);
      }
      if (resp.responseCode === http.ResponseCode.UNAUTHORIZED) {
        throw new Error('认证失败（401），请在应用设置中检查账号密码');
      }
      if (resp.responseCode !== http.ResponseCode.OK) {
        throw new Error(`HTTP ${resp.responseCode}`);
      }
      const raw: string = resp.result as string;
      const payload: TpPayload = JSON.parse(raw) as TpPayload;
      if (!payload.ok) {
        throw new Error('接口返回 ok=false');
      }
      return payload;
    } finally {
      request.destroy();
    }
  }

  private toFormData(payload: TpPayload, alertThreshold: number): TpFormData {
    const data: TpFormData = new TpFormData();
    const monthly: TpMonthly = payload.monthly;
    data.monthlyUsed = `${monthly.usedPercent}%`;
    data.monthlyRemain = `${monthly.remainingPercent}%`;
    data.progressValue = monthly.usedPercent;
    data.resetDate = `重置 ${formatDate(monthly.resetsAt)}`;
    data.harnessCount = payload.harness.length;
    data.updateTime = formatTime(payload.generatedAt);
    data.refreshTips = payload.cached ? '缓存 · 刷新' : '点击刷新';
    data.refreshed = `${Date.now()}`;
    data.alertText = monthly.usedPercent >= alertThreshold ? `用量超${alertThreshold}%` : '';
    if (monthly.usedCredits !== null && monthly.totalCredits !== null) {
      data.creditsText = `Credits ${formatCredits(monthly.usedCredits)} / ${formatCredits(monthly.totalCredits)}`;
    } else {
      data.creditsText = '';
    }
    return data;
  }
}
