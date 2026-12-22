// Token Plan 桌面卡片数据接口服务
// 用法: node server.mjs   (默认端口 3100)
// 环境变量: PORT / HOST / BL_BIN / BL_TIMEOUT_MS / CACHE_TTL_MS / API_TOKEN
//          AUTH_USER + AUTH_PASS（HTTP Basic Auth，对应鸿蒙应用“设置”里的账号/密码）
import http from 'node:http';
import crypto from 'node:crypto';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

const PORT = Number(process.env.PORT || 3100);
const HOST = process.env.HOST || '0.0.0.0';
const BL_BIN = process.env.BL_BIN || 'bl';
const BL_TIMEOUT_MS = Number(process.env.BL_TIMEOUT_MS || 15000);
const CACHE_TTL_MS = Number(process.env.CACHE_TTL_MS || 60000);
const API_TOKEN = process.env.API_TOKEN || '';
// 可选：应用内“设置”配置的账号密码（HTTP Basic Auth），与 API_TOKEN 二选一或同时启用
const AUTH_USER = process.env.AUTH_USER || '';
const AUTH_PASS = process.env.AUTH_PASS || '';

function safeEqual(a, b) {
  const ba = Buffer.from(String(a));
  const bb = Buffer.from(String(b));
  if (ba.length !== bb.length) return false;
  return crypto.timingSafeEqual(ba, bb);
}

// 返回 null 表示鉴权通过，否则返回 401 响应体
function checkAuth(req) {
  if (!API_TOKEN && !AUTH_USER) return null;
  const auth = String(req.headers.authorization || '');
  const bearer = auth.startsWith('Bearer ') ? auth.slice(7) : '';
  const token = bearer || String(req.headers['x-api-token'] || '');
  if (API_TOKEN && token && safeEqual(token, API_TOKEN)) return null;
  if (AUTH_USER && auth.startsWith('Basic ')) {
    let decoded = '';
    try {
      decoded = Buffer.from(auth.slice(6), 'base64').toString('utf8');
    } catch {
      decoded = '';
    }
    const idx = decoded.indexOf(':');
    if (idx > 0) {
      const user = decoded.slice(0, idx);
      const pass = decoded.slice(idx + 1);
      if (safeEqual(user, AUTH_USER) && safeEqual(pass, AUTH_PASS)) return null;
    }
  }
  const challenge = AUTH_USER ? 'Basic realm="tokenplan"' : 'Bearer';
  return { ok: false, error: 'unauthorized', challenge };
}

function runBl(args) {
  const opts = { timeout: BL_TIMEOUT_MS, maxBuffer: 1024 * 1024, windowsHide: true };
  if (process.platform === 'win32') {
    opts.shell = true;
  }
  return execFileAsync(BL_BIN, args, opts).then((r) => r.stdout);
}

function stripNoise(stdout) {
  // bl 在 stderr 输出 node 警告，stdout 理论上只有 JSON；保险起见截取首个 { 到最后一个 }
  const start = stdout.indexOf('{');
  const end = stdout.lastIndexOf('}');
  if (start === -1 || end === -1 || end < start) {
    throw new Error('bl 输出不是合法 JSON');
  }
  return JSON.parse(stdout.slice(start, end + 1));
}

let cache = { at: 0, payload: null };

async function fetchUsage(forceFresh) {
  const now = Date.now();
  if (!forceFresh && cache.payload && now - cache.at < CACHE_TTL_MS) {
    return { ...cache.payload, cached: true, cacheAgeMs: now - cache.at };
  }

  const [usageRaw, harnessRaw, creditsRes] = await Promise.all([
    runBl(['usage', 'token-plan', '--output', 'json']),
    runBl(['token-plan', 'harness-quota', '--output', 'json']),
    // 百分比之外再把原始 credits 数量拿回来（bl usage token-plan 的 JSON 未暴露该字段）
    runBl([
      'console', 'call',
      '--api', 'zeldaHttp.apikeyMgr./tokenplan/personal/api/v2/usage',
      '--data', '{}',
      '--output', 'json',
    ]).then((s) => stripNoise(s)).catch(() => null),
  ]);

  const usage = stripNoise(usageRaw);
  const harness = stripNoise(harnessRaw);
  const creditData = creditsRes && creditsRes.data && creditsRes.data.DataV2 && creditsRes.data.DataV2.data
    ? creditsRes.data.DataV2.data.data : null;
  const usedCreditsRaw = creditData ? Number(creditData.per1MonthUsedCredits) : NaN;
  const totalCreditsRaw = creditData ? Number(creditData.per1MonthTotalCredits) : NaN;

  const resetAt = Number(usage.per1MonthResetTime || 0);
  const payload = {
    ok: true,
    generatedAt: new Date().toISOString(),
    monthly: {
      usedPercent: Number(((Number(usage.per1MonthPercentage || 0)) * 100).toFixed(1)),
      remainingPercent: Number((100 - Number(usage.per1MonthPercentage || 0) * 100).toFixed(1)),
      resetsAt: resetAt ? new Date(resetAt).toISOString() : '',
      resetsAtMs: resetAt,
      hasQuotaData: Boolean(usage.hasQuotaData),
      usedCredits: Number.isFinite(usedCreditsRaw) ? Number(usedCreditsRaw.toFixed(1)) : null,
      totalCredits: Number.isFinite(totalCreditsRaw) ? totalCreditsRaw : null,
      promoUsedCredits: creditData ? Number(creditData.promoUsedCredits || 0) : null,
      promoTotalCredits: creditData ? Number(creditData.promoTotalCredits || 0) : null,
    },
    harness: (harness.items || []).map((it) => ({
      title: String(it.title || ''),
      unit: String(it.quotaUnit || ''),
      used: Number(it.usedQuota || 0),
      total: Number(it.totalQuota || 0),
      available: Number(it.availableQuota || 0),
      usedPercent: Number(it.usedPercent || 0),
      status: String(it.status || ''),
      periodEnd: it.instanceEndTime ? new Date(Number(it.instanceEndTime)).toISOString() : '',
    })),
    cached: false,
  };

  cache = { at: now, payload };
  return payload;
}

function send(res, status, body) {
  const data = JSON.stringify(body);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'Authorization, X-API-Token, Content-Type',
    'Access-Control-Allow-Methods': 'GET, OPTIONS',
    'Content-Length': Buffer.byteLength(data),
  });
  res.end(data);
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  if (req.method === 'OPTIONS') {
    res.writeHead(204, {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Headers': 'Authorization, X-API-Token, Content-Type',
      'Access-Control-Allow-Methods': 'GET, OPTIONS',
    });
    return res.end();
  }

  if (url.pathname === '/health') {
    return send(res, 200, { ok: true, service: 'tokenplan-card', time: new Date().toISOString() });
  }

  if (url.pathname === '/tokenplan' || url.pathname === '/api/quota') {
    if (req.method !== 'GET') return send(res, 405, { ok: false, error: 'method not allowed' });
    const denied = checkAuth(req);
    if (denied) {
      if (denied.challenge === 'Bearer') {
        return send(res, 401, { ok: false, error: 'unauthorized' });
      }
      res.setHeader('WWW-Authenticate', denied.challenge);
      return send(res, 401, { ok: false, error: 'unauthorized' });
    }
    // 支持 ?fresh=1 跳过服务端缓存（供“刷新”使用，避免 60s TTL 内返回旧数据）
    const fresh = url.searchParams.get('fresh') === '1' || url.searchParams.get('fresh') === 'true';
    try {
      const payload = await fetchUsage(fresh);
      return send(res, 200, payload);
    } catch (err) {
      return send(res, 500, { ok: false, error: String(err && err.message ? err.message : err) });
    }
  }

  return send(res, 404, { ok: false, error: 'not found' });
});

server.listen(PORT, HOST, () => {
  console.log(`tokenplan-card server listening on http://${HOST}:${PORT}`);
});
