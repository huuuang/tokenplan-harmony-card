// 测试用 mock 服务：返回固定 96.1% 用量，用于验证 95% 告警逻辑
// 用法: node mock-server.mjs   (端口 3199)
import http from 'node:http';

const PORT = Number(process.env.PORT || 3199);
const USED = Number(process.env.MOCK_USED || 96.1);

const server = http.createServer((req, res) => {
  const body = JSON.stringify({
    ok: true,
    generatedAt: new Date().toISOString(),
    monthly: {
      usedPercent: USED,
      remainingPercent: Number((100 - USED).toFixed(1)),
      resetsAt: '2027-01-11T16:00:00.000Z',
      resetsAtMs: 1799683200000,
      hasQuotaData: true,
    },
    harness: [
      { title: '图像生成 MCP', unit: '张', used: 0, total: 50, available: 50, usedPercent: 0, status: 'active', periodEnd: '' },
      { title: '联网搜索增强版', unit: '次', used: 1, total: 500, available: 499, usedPercent: 0.2, status: 'active', periodEnd: '' },
    ],
    cached: false,
  });
  res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(body);
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`mock server listening on http://0.0.0.0:${PORT} used=${USED}%`);
});
