import { util } from '@kit.ArkTS';

// 返回 HTTP Basic 认证头：Basic base64(username:password)；未配置用户名时返回空串
export function buildBasicAuthHeader(username: string, password: string): string {
  const user: string = username.trim();
  if (user === '') {
    return '';
  }
  const raw: string = `${user}:${password}`;
  const encoder: util.TextEncoder = new util.TextEncoder();
  const bytes: Uint8Array = encoder.encodeInto(raw);
  const helper: util.Base64Helper = new util.Base64Helper();
  const encoded: string = helper.encodeToStringSync(bytes);
  return `Basic ${encoded}`;
}

export function buildAuthHeaders(username: string, password: string): Record<string, string> {
  const headers: Record<string, string> = {
    'Accept': 'application/json'
  };
  const auth: string = buildBasicAuthHeader(username, password);
  if (auth !== '') {
    headers['Authorization'] = auth;
  }
  return headers;
}
