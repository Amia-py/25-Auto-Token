'use strict';
/**
 * 用真实 checkin-log.jsonl 生成 README 用的签到结果截图。
 * 用法：node scripts/gen-checkin-shot.cjs [log.jsonl] [out.png]
 * 只读日志，不含任何 token。
 */
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const LOG = path.resolve(process.argv[2] || path.join(__dirname, '..', 'checkin-log.jsonl'));
const OUT = path.resolve(process.argv[3] || path.join(__dirname, '..', 'assets', 'checkin.png'));
const CHROME = process.env.CHROME_PATH || 'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe';

const raw = fs.readFileSync(LOG, 'utf8').trim().split(/\r?\n/).filter(Boolean);
const rows = raw.map((l) => { try { return JSON.parse(l); } catch { return null; } }).filter(Boolean);

// 取最近一次运行：以最后一条记录往回，直到时间跨度超过 5 分钟
const lastTs = new Date(rows[rows.length - 1].ts.replace(' ', 'T'));
const run = [];
for (let i = rows.length - 1; i >= 0; i--) {
  const t = new Date(rows[i].ts.replace(' ', 'T'));
  if (lastTs - t > 5 * 60 * 1000) break;
  run.unshift(rows[i]);
}
const count = run.reduce((a, r) => { a[r.outcome] = (a[r.outcome] || 0) + 1; return a; }, {});
const total = run.length;

function esc(s) { return String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c])); }
function pill(o) {
  const map = { done: ['已完成', 'ok'], claimed: ['已领取', 'ok'], pending: ['待补签', 'warn'], fail: ['失败', 'bad'], 'n/a': ['无签到接口', 'na'] };
  const [txt, cls] = map[o] || [o, 'na'];
  return `<span class="pill ${cls}">${esc(txt)}</span>`;
}
function hhmmss(ts) { return ts.slice(11, 19); }

const body = run.map((r) => `<tr><td class="t">${hhmmss(r.ts)}</td><td class="tag">${esc(r.tag)}</td><td>${pill(r.outcome)}</td><td class="d">${esc(r.detail || '')}</td></tr>`).join('');
const startT = run.length ? hhmmss(run[0].ts) : '--:--:--';
const endT = run.length ? hhmmss(run[run.length - 1].ts) : '--:--:--';

const html = `<!doctype html><meta charset="utf-8"><style>
*{box-sizing:border-box}body{margin:0;width:820px;background:#0f1420;color:#e6ecf5;font:13px/1.55 "Microsoft YaHei","Segoe UI",sans-serif;padding:26px 30px}
.top{display:flex;align-items:baseline;gap:14px;border-bottom:1px solid #26324a;padding-bottom:14px;margin-bottom:14px}
h1{margin:0;font-size:21px;color:#c9b8ff;letter-spacing:.5px}
.tagline{font-size:12px;color:#8fa3c0}
.stats{display:flex;gap:10px;margin-bottom:16px;flex-wrap:wrap}
.stat{background:#182031;border:1px solid #26324a;border-radius:8px;padding:7px 13px;font-size:12px}
.stat b{font-size:16px;margin-right:5px}
.stat.ok b{color:#5fd39a}.stat.na b{color:#7f93b2}.stat.warn b{color:#ffb85c}.stat.bad b{color:#ff7b7b}
table{width:100%;border-collapse:collapse}
th{text-align:left;color:#7f93b2;font-size:11.5px;font-weight:500;padding:6px 9px;border-bottom:1px solid #26324a}
td{padding:5px 9px;border-bottom:1px solid #1b2436;vertical-align:top}
.t{color:#8fa3c0;font-family:Consolas,monospace;white-space:nowrap}
.tag{color:#dce6f5;font-family:Consolas,monospace;white-space:nowrap}
.d{color:#93a4bf;font-size:12px}
.pill{display:inline-block;padding:1px 8px;border-radius:10px;font-size:11.5px;white-space:nowrap}
.pill.ok{background:#12351f;color:#5fd39a}.pill.na{background:#1d2534;color:#8fa3c0}
.pill.warn{background:#3a2c14;color:#ffb85c}.pill.bad{background:#3a1a1a;color:#ff7b7b}
.foot{margin-top:14px;color:#7f93b2;font-size:11.5px;border-top:1px solid #26324a;padding-top:10px}
</style>
<div class="top"><h1>25-Auto-Token</h1><span class="tagline">全后端每日签到 · 本次运行 ${startT} – ${endT}</span></div>
<div class="stats">
  <div class="stat ok"><b>${(count.done||0)+(count.claimed||0)}</b>已完成</div>
  <div class="stat na"><b>${count['n/a']||0}</b>无签到接口</div>
  ${count.pending?`<div class="stat warn"><b>${count.pending}</b>待补签</div>`:''}
  ${count.fail?`<div class="stat bad"><b>${count.fail}</b>失败</div>`:''}
  <div class="stat"><b>${total}</b>后端</div>
</div>
<table><thead><tr><th>时间</th><th>后端</th><th>结果</th><th>说明</th></tr></thead><tbody>${body}</tbody></table>
<div class="foot">数据来自 checkin-log.jsonl · 幂等：当天已签的直接 done · 无签到接口记 n/a 不误报失败</div>`;

fs.mkdirSync(path.dirname(OUT), { recursive: true });
const tmp = path.join(path.dirname(OUT), '.checkin-shot.html');
fs.writeFileSync(tmp, html, 'utf8');
execFileSync(CHROME, ['--headless', '--disable-gpu', '--hide-scrollbars',
  `--window-size=820,${200 + run.length * 31}`, `--screenshot=${OUT}`,
  'file:///' + tmp.replace(/\\/g, '/')], { stdio: 'pipe', timeout: 30000 });
fs.unlinkSync(tmp);
console.log('screenshot:', OUT, fs.statSync(OUT).size, 'bytes,', run.length, 'rows');
