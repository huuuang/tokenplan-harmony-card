import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'TokenPlanConfig';
const DOMAIN: number = 0xFF02;

export const PREFS_NAME: string = 'tokenplan_settings';
// 默认数据接口：填你自己的 tokenplan 服务地址（例如部署在云服务器上、由 Caddy 反代的 HTTPS/HTTP 地址）
// 归档模板里使用占位符 <ECS_HOST>，首次使用时在应用“设置”里改成真实地址，或直接改这里
export const DEFAULT_DATA_URL: string = 'http://<ECS_HOST>:7444/tokenplan';
export const DEFAULT_ALERT_THRESHOLD: number = 95;

const KEY_DATA_URL: string = 'dataUrl';
// 旧版本默认的局域网 PC 地址：读取时自动迁移到新的默认地址（如不需要迁移可留空占位符）
const LEGACY_DATA_URL: string = 'http://<PC_LAN_IP>:3100/tokenplan';
const KEY_USERNAME: string = 'username';
const KEY_PASSWORD: string = 'password';
const KEY_THRESHOLD: string = 'alertThreshold';
const KEY_ALERT_ENABLED: string = 'alertEnabled';

export interface TpSettings {
  dataUrl: string;
  username: string;
  password: string;
  alertThreshold: number;
  alertEnabled: boolean;
}

function clampThreshold(n: number): number {
  if (Number.isNaN(n)) {
    return DEFAULT_ALERT_THRESHOLD;
  }
  if (n < 1) {
    return 1;
  }
  if (n > 100) {
    return 100;
  }
  return Math.round(n);
}

export function defaultSettings(): TpSettings {
  const s: TpSettings = {
    dataUrl: DEFAULT_DATA_URL,
    username: '',
    password: '',
    alertThreshold: DEFAULT_ALERT_THRESHOLD,
    alertEnabled: true
  };
  return s;
}

export function getSettingsSync(context: common.Context): TpSettings {
  const s: TpSettings = defaultSettings();
  try {
    const store: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFS_NAME });
    const url: string = store.getSync(KEY_DATA_URL, DEFAULT_DATA_URL) as string;
    if (url !== undefined && url !== '' && url !== LEGACY_DATA_URL) {
      s.dataUrl = url;
    }
    const user: string = store.getSync(KEY_USERNAME, '') as string;
    s.username = user !== undefined ? user : '';
    const pass: string = store.getSync(KEY_PASSWORD, '') as string;
    s.password = pass !== undefined ? pass : '';
    const th: number = Number(store.getSync(KEY_THRESHOLD, DEFAULT_ALERT_THRESHOLD));
    s.alertThreshold = clampThreshold(th);
    s.alertEnabled = store.getSync(KEY_ALERT_ENABLED, true) === true;
  } catch (err) {
    hilog.error(DOMAIN, TAG, 'getSettingsSync failed: %{public}s', JSON.stringify(err));
  }
  return s;
}

export async function saveSettings(context: common.Context, s: TpSettings): Promise<void> {
  const store: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFS_NAME });
  store.putSync(KEY_DATA_URL, s.dataUrl.trim());
  store.putSync(KEY_USERNAME, s.username.trim());
  store.putSync(KEY_PASSWORD, s.password);
  store.putSync(KEY_THRESHOLD, clampThreshold(s.alertThreshold));
  store.putSync(KEY_ALERT_ENABLED, s.alertEnabled);
  await store.flush();
}

export function resetSettingsSync(context: common.Context): TpSettings {
  try {
    const store: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFS_NAME });
    store.deleteSync(KEY_DATA_URL);
    store.deleteSync(KEY_USERNAME);
    store.deleteSync(KEY_PASSWORD);
    store.deleteSync(KEY_THRESHOLD);
    store.deleteSync(KEY_ALERT_ENABLED);
    store.flush();
  } catch (err) {
    hilog.error(DOMAIN, TAG, 'resetSettingsSync failed: %{public}s', JSON.stringify(err));
  }
  return defaultSettings();
}

// 相对路径（如 /tokenplan）时拼到同一个 origin 上
export function buildRequestUrl(baseUrl: string, fresh: boolean): string {
  const base: string = baseUrl.trim();
  if (base === '') {
    return '';
  }
  let url: string = base;
  if (url.charAt(0) === '/') {
    url = DEFAULT_DATA_URL + url;
  }
  if (!fresh) {
    return url;
  }
  const sep: string = url.indexOf('?') >= 0 ? '&' : '?';
  return `${url}${sep}fresh=1`;
}
