/**
 * 운영 화면(/admin/business/)과 초대 화면(/i/<코드>)을 진짜 브라우저(창 없는 크롬)로 눌러 본다.
 *
 *   node tools/test-business-web.mjs [--shots <그림 폴더>]
 *
 * 서버는 docs/billing-api.md 대로 답하는 가짜 서버다 (이 파일 안에만 있다. 127.0.0.1 만 연다).
 * 크롬이나 엣지가 있어야 한다. 못 찾으면 CHROME=<실행 파일> 로 알려 준다. npm 설치는 필요 없다 (Node 22 이상).
 * CI 는 돌리지 않는다. 그림에 나오는 숫자·이름은 모두 지어낸 것이다.
 */
import fs from 'node:fs';
import os from 'node:os';
import http from 'node:http';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const PUBLIC = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'public');
const SHOTS = process.argv.includes('--shots') ? path.resolve(process.argv[process.argv.indexOf('--shots') + 1]) : '';
const fails = [];
const ok = (cond, what, seen) => { if (cond) console.log('  ✔', what); else { fails.push(what); console.log('  ✘', what, seen === undefined ? '' : `— ${JSON.stringify(seen)}`); } };
const eq = (a, b, what) => ok(JSON.stringify(a) === JSON.stringify(b), what, a);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ───────────────────────── 가짜 서버 ─────────────────────────

const EVIL = '<img src=x onerror="window.__xss=1"><script>window.__xss=1</script>';
const TODAY = Date.parse('2027-03-10T12:00:00+09:00');
const freshConfig = () => ({
  freeForAll: { enabled: false, until: null },
  signupCoupon: { enabled: true, months: 1, from: null, to: null, useBy: null, requirePhone: false },
  invite: { enabled: true, ticketsPerMonthlyPayment: 1, ticketsPerSemesterPurchase: 3, passMonths: 1, rewardMonths: 1,
    semesterStart: null, examDate: null, stopWeeksBefore: 4, shareText: '' },
  semesterMonths: 4, offlineGraceDays: 3,
  products: { single_monthly: { googleProductId: '', googleBasePlanId: '', appleProductId: '', refPrice: null }, all_monthly: {}, all_semester: {} },
  links: { publicBase: '', androidApp: '', iosApp: '' },
});
const zeroMetrics = (month) => ({
  month, now: TODAY,
  subscribers: { single_monthly: 0, all_monthly: 0, all_semester: 0, total: 0 },
  churn: { activeAtStart: 0, ended: 0, rate: null, byPlan: { single_monthly: { activeAtStart: 0, ended: 0, rate: null } } },
  invites: { sent: 0, used: 0, rate: null }, coupons: { issued: 0, used: 0, paid: 0, useRate: null, paidRate: null }, passes: { users: 0, paid: 0, rate: null },
  months: [{ month: '2027-02', total: 0, churn: null, couponUseRate: null, couponPaidRate: null, inviteRate: null, paidRate: null }],
});
const fullMetrics = (month) => ({
  month, now: TODAY,
  subscribers: { single_monthly: 41, all_monthly: 63, all_semester: 28, total: 132 },
  churn: { activeAtStart: 88, ended: 7, rate: 7 / 88, byPlan: { single_monthly: { activeAtStart: 36, ended: 4, rate: 4 / 36 }, all_monthly: { activeAtStart: 52, ended: 3, rate: 3 / 52 } } },
  invites: { sent: 74, used: 31, rate: 31 / 74 }, coupons: { issued: 240, used: 150, paid: 48, useRate: 150 / 240, paidRate: 48 / 150 }, passes: { users: 31, paid: 9, rate: 9 / 31 },
  months: [
    { month: '2026-09', total: 22, churn: null, couponUseRate: null, couponPaidRate: null, inviteRate: null, paidRate: null },
    { month: '2026-10', total: 39, churn: 0.136, couponUseRate: 0.4, couponPaidRate: 0.15, inviteRate: 0.28, paidRate: 0.1 },
    { month: '2026-11', total: 58, churn: 0.114, couponUseRate: 0.52, couponPaidRate: 0.21, inviteRate: 0.33, paidRate: 0.18 },
    { month: '2026-12', total: 71, churn: 0.129, couponUseRate: 0.49, couponPaidRate: 0.26, inviteRate: null, paidRate: 0.22 },
    { month: '2027-01', total: 66, churn: 0.183, couponUseRate: 0.55, couponPaidRate: null, inviteRate: 0.25, paidRate: 0.2 },
    { month: '2027-02', total: 97, churn: 0.092, couponUseRate: 0.58, couponPaidRate: 0.3, inviteRate: 0.36, paidRate: 0.24 },
  ],
});

const S = {}; // 가짜 서버의 상태. 시험마다 바꾼다
function reset() {
  Object.assign(S, { config: freshConfig(), updatedAt: TODAY - 864e5, metrics: zeroMetrics, puts: [], stamps: [], beforePut: null, log: [], deny: 0, putError: null, delay: {},
    user: { id: 't1', role: 'teacher', name: '시험' },
    status: { google: { ready: false, missing: ['서비스 계정 키 파일', '앱 패키지 이름'] }, apple: { ready: true, missing: [] }, sms: { ready: false, missing: ['문자 업체 키'] } },
    code: { valid: true, reason: null, from: '홍*동', months: 1 }, codeStatus: 200 });
}
reset();
const merge = (to, from) => { for (const [k, v] of Object.entries(from)) { if (v && typeof v === 'object') merge(to[k] ??= {}, v); else to[k] = v; } };
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8' };

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://x');
  const p = url.pathname;
  const send = (status, obj) => { res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' }); res.end(JSON.stringify(obj)); };
  let text = '';
  for await (const c of req) text += c;
  if (p.startsWith('/api/')) S.log.push({ method: req.method, url: req.url, key: req.headers['x-admin-key'] || '', auth: req.headers.authorization || '' });
  if (p === '/api/auth/login') {
    const b = JSON.parse(text);
    return b.password === 'good-pass' ? send(200, { token: 'tok-1', user: S.user }) : send(401, { error: '아이디나 비밀번호가 맞지 않습니다' });
  }
  if (p === '/api/auth/logout') return send(200, { ok: true });
  if (p.startsWith('/api/invites/code/')) return S.codeStatus === 200 ? send(200, S.code) : send(S.codeStatus, { error: '오류' });
  if (p.startsWith('/api/admin/billing/')) {
    if (S.deny) return send(S.deny, { error: '권한이 없습니다', code: 'denied' });
    if (req.headers.authorization !== 'Bearer tok-1') return send(401, { error: '로그인이 필요합니다' });
    if (req.headers['x-admin-key'] !== 'good-key') return send(401, { error: '관리자 키가 틀렸습니다' });
    const what = p.split('/').pop();
    if (what === 'status') return send(200, S.status);
    if (what === 'metrics') {
      const m = url.searchParams.get('month');
      if (S.delay[m]) await sleep(S.delay[m]);
      return send(200, S.metrics(m));
    }
    if (what === 'config') {
      if (req.method === 'PUT') {
        const { updatedAt, ...body } = JSON.parse(text);
        S.puts.push(body);
        S.stamps.push(updatedAt);
        S.beforePut?.(); // 확인 화면을 보는 사이 다른 창이 저장한 것처럼
        S.beforePut = null;
        if (updatedAt !== S.updatedAt) return send(409, { error: '다른 곳에서 먼저 바뀌었습니다', code: 'conflict', config: S.config, updatedAt: S.updatedAt });
        if (S.putError) return send(400, S.putError);
        merge(S.config, body);
        S.updatedAt += 1000;
      }
      return send(200, { config: S.config, updatedAt: S.updatedAt });
    }
  }
  let file = p.startsWith('/i/') ? '/invite/index.html' : p.endsWith('/') ? `${p}index.html` : p;
  file = path.normalize(path.join(PUBLIC, decodeURIComponent(file)));
  if (!file.startsWith(PUBLIC + path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) { res.writeHead(404).end('Not Found'); return; }
  res.writeHead(200, { 'Content-Type': TYPES[path.extname(file)] || 'application/octet-stream' });
  res.end(fs.readFileSync(file));
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const BASE = `http://127.0.0.1:${server.address().port}`;

// ───────────────────────── 창 없는 크롬 (DevTools 약속으로 직접 부린다) ─────────────────────────

function findChrome() {
  const pf = [process.env.PROGRAMFILES, process.env['PROGRAMFILES(X86)'], process.env.LOCALAPPDATA].filter(Boolean);
  return [process.env.CHROME, ...pf.flatMap((d) => [path.join(d, 'Google/Chrome/Application/chrome.exe'), path.join(d, 'Microsoft/Edge/Application/msedge.exe')]),
    '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'].find((f) => f && fs.existsSync(f));
}
const exe = findChrome();
if (!exe) { console.error('크롬을 찾지 못했습니다. CHROME=<실행 파일> 로 알려 주세요.'); process.exit(2); }
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'solvit-web-'));
const chrome = spawn(exe, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--no-first-run', '--no-default-browser-check',
  '--disable-extensions', '--disable-background-networking', '--hide-scrollbars', '--lang=ko-KR', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'], windowsHide: true });
const wsUrl = await new Promise((resolve, reject) => {
  let buf = '';
  chrome.stderr.on('data', (d) => { buf += d; const m = /listening on (ws:\S+)/.exec(buf); if (m) resolve(m[1]); });
  chrome.on('exit', () => reject(new Error(`크롬이 꺼졌습니다: ${buf.slice(-400)}`)));
  setTimeout(() => reject(new Error('크롬이 켜지지 않습니다')), 30000).unref();
});
const ws = new WebSocket(wsUrl);
await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
let seq = 0;
const waiting = new Map();
const errors = [];
let dialogs = 0;
ws.onmessage = (e) => {
  const m = JSON.parse(e.data);
  if (m.id) { const w = waiting.get(m.id); waiting.delete(m.id); if (m.error) w.reject(new Error(m.error.message)); else w.resolve(m.result); return; }
  if (m.method === 'Runtime.exceptionThrown') errors.push(m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text);
  if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error' && m.params.entry.source !== 'network') errors.push(m.params.entry.text);
  if (m.method === 'Page.javascriptDialogOpening') { dialogs += 1; cdp('Page.handleJavaScriptDialog', { accept: true }).catch(() => {}); }
};
let sessionId;
const cdp = (method, params = {}) => new Promise((resolve, reject) => { const id = ++seq; waiting.set(id, { resolve, reject }); ws.send(JSON.stringify({ id, method, params, sessionId })); });
const { targetId } = await cdp('Target.createTarget', { url: 'about:blank' });
({ sessionId } = await cdp('Target.attachToTarget', { targetId, flatten: true }));
for (const d of ['Page', 'Runtime', 'Log']) await cdp(`${d}.enable`);
// 오늘 = 2027-03-10 로 멈춰 둔다
await cdp('Page.addScriptToEvaluateOnNewDocument', { source: `Date.now = () => ${TODAY};` });

async function ev(expression) {
  const r = await cdp('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true, userGesture: true });
  if (r.exceptionDetails) throw new Error(`${expression.slice(0, 90)} → ${r.exceptionDetails.exception?.description || r.exceptionDetails.text}`);
  return r.result.value;
}
async function until(expression, what = expression) {
  for (let i = 0; i < 100; i++) { try { if (await ev(expression)) return; } catch (_) { /* 옮겨 가는 중 */ } await sleep(50); }
  throw new Error(`기다려도 안 됨: ${what}`);
}
const q = (sel) => `document.querySelector(${JSON.stringify(sel)})`;
const text = (sel) => ev(`${q(sel)}?.innerText ?? null`);
const seen = (sel) => ev(`!!${q(sel)}?.checkVisibility()`);
const click = (sel) => ev(`${q(sel)}.click()`);
const fill = (sel, v) => ev(`(() => { const e = ${q(sel)}; e.focus(); if (e.type === 'checkbox') { if (e.checked !== ${JSON.stringify(v)}) e.click(); } else { e.value = ${JSON.stringify(v)}; e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); } })()`);
const setting = (p, v) => fill(`[name="${p}"]`, v);
async function go(url) {
  await cdp('Page.navigate', { url: 'about:blank' });
  await until("location.href === 'about:blank'");
  await cdp('Page.navigate', { url: BASE + url });
  await until("document.readyState === 'complete' && location.href !== 'about:blank'");
}
async function size(width, height = 900) { await cdp('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: width < 500 ? 2 : 1, mobile: width < 500 }); await sleep(180); }
const overflow = () => ev('document.documentElement.scrollWidth - document.documentElement.clientWidth');
async function shot(name, full = true) {
  if (!SHOTS) return;
  fs.mkdirSync(SHOTS, { recursive: true });
  await ev('document.activeElement?.blur()');
  const { cssContentSize: c, cssLayoutViewport: v } = await cdp('Page.getLayoutMetrics');
  // 아래에 붙는 저장 줄이 그림 가운데 찍히지 않게, 긴 화면은 화면 높이를 늘려서 찍는다
  if (full && c.height > v.clientHeight) await size(v.clientWidth, Math.ceil(c.height));
  const { data } = await cdp('Page.captureScreenshot', { format: 'png' });
  fs.writeFileSync(path.join(SHOTS, `${name}_가짜자료.png`), Buffer.from(data, 'base64'));
  if (full && c.height > v.clientHeight) await size(v.clientWidth, v.clientHeight);
}
async function login(view = '') {
  await go('/admin/business/');
  await ev('sessionStorage.clear()');
  await go(`/admin/business/${view}`);
  await fill('#loginId', 'teacher');
  await fill('#password', 'good-pass');
  await fill('#adminKey', 'good-key');
  await click('#loginBtn');
  await until("!document.getElementById('appPane').hidden", '들어가기');
}
const loaded = () => until("!!document.querySelector('#numbersBody .rate') && !document.querySelector('#numbersBody.is-loading')", '숫자');
const formReady = () => until("!!document.querySelector('[name=\"invite.passMonths\"]') && document.getElementById('updatedAt').textContent !== ''", '설정');
async function review() { await click('#review'); await until("document.getElementById('confirm').open", '확인 화면'); }
async function save() {
  if (await seen('#agree')) await click('#agree');
  const n = S.puts.length;
  await click('#confirmSave');
  for (let i = 0; i < 60 && S.puts.length === n; i++) await sleep(50);
  await sleep(150);
}

// ───────────────────────── 시험 ─────────────────────────

try {
  await size(1280);

  console.log('■ 출제실에서 들어가는 길');
  const console_ = fs.readFileSync(path.join(PUBLIC, 'admin/index.html'), 'utf8');
  ok(/<a [^>]*href="business\/"/.test(console_), '출제실 위쪽 메뉴에 운영 화면 링크가 있다');

  console.log('■ 들어가기와 권한');
  await go('/admin/business/');
  ok(await seen('#loginPane') && !(await seen('#appPane')), '처음엔 로그인 화면');
  await shot('01_로그인');
  await click('#loginBtn');
  ok((await text('#loginError')).includes('모두'), '빈 칸이면 알려 준다');
  eq(S.log.length, 0, '빈 칸이면 서버를 부르지 않는다');
  await fill('#loginId', 'teacher'); await fill('#password', 'nope'); await fill('#adminKey', 'good-key'); await click('#loginBtn');
  await until("document.getElementById('loginError').textContent.includes('비밀번호')");
  ok(true, '비밀번호가 틀리면 서버가 준 이유를 보여 준다');
  await fill('#password', 'good-pass'); await fill('#adminKey', 'bad-key'); await click('#loginBtn');
  await until("document.getElementById('loginError').textContent.includes('관리자 키')");
  ok(!(await seen('#appPane')), '관리자 키가 틀리면 못 들어간다');
  eq(await ev('sessionStorage.length + localStorage.length'), 0, '못 들어가면 아무것도 저장하지 않는다');
  await sleep(100);
  ok(S.log.some((r) => r.url === '/api/auth/logout'), '쓰지 않을 로그인은 서버에서 끊는다');
  await fill('#adminKey', '한글키'); await click('#loginBtn');
  await until("document.getElementById('loginError').textContent.includes('영문')");
  ok(true, '한글이 든 키도 멈추지 않고 알려 준다');
  S.user = { id: 's1', role: 'student', name: '학생' };
  await fill('#adminKey', 'good-key'); await click('#loginBtn');
  await until("document.getElementById('loginError').textContent.includes('선생님')");
  ok(!(await seen('#appPane')), '학생 계정은 막는다');

  reset();
  await login();
  await loaded();
  ok(await ev("Object.values(sessionStorage).includes('good-key') && localStorage.length === 0"), '토큰과 키는 sessionStorage 에만 있다');
  ok(!S.log.some((r) => /good-key|tok-1/.test(r.url)) && !(await ev('location.href')).includes('key'), '주소에 토큰이나 키가 없다');
  ok(S.log.filter((r) => r.url.includes('/billing/')).every((r) => r.key === 'good-key' && r.auth === 'Bearer tok-1'), '두 가지를 머리글로 함께 보낸다');
  eq([await ev("document.getElementById('password').value"), await ev("document.getElementById('adminKey').value")], ['', ''], '들어간 뒤 비밀번호와 키 칸을 비운다');

  console.log('■ 숫자: 0으로 나누기');
  eq(await ev("[...document.querySelectorAll('.rate .mid')].map((e) => e.textContent)"), ['-', '-', '-', '-', '-'], '나눌 수가 0이면 "-"');
  ok(!/NaN|Infinity|undefined|null/.test(await text('#numbersBody')), 'NaN·null 같은 글자가 없다');
  ok((await text('.rate .frac')).includes('0명 가운데 0명'), '분자와 분모를 함께 보여 준다');
  eq(await ev("document.querySelectorAll('.trend .none').length"), 5, '기록이 없는 비율은 그래프 대신 글로 알린다');
  await shot('02_숫자_아직없음');

  console.log('■ 숫자: 값이 있을 때');
  S.metrics = fullMetrics;
  await click('[data-view=numbers]');
  await until("document.querySelector('.big')?.textContent.startsWith('132')");
  eq(await ev("[...document.querySelectorAll('.rate .mid')].map((e) => e.textContent)"), ['8%', '62.5%', '32%', '41.9%', '29%'], '비율을 분자·분모로 계산한다');
  eq(await ev("[...document.querySelectorAll('#g-coupons .frac')].map((e) => e.textContent)"), ['240장 가운데 150장', '150명 가운데 48명'], '쿠폰: 받은 것 중 쓴 것, 쓴 사람 중 결제한 사람');
  eq(await ev("[...document.querySelectorAll('#g-invites .frac')].map((e) => e.textContent)"), ['74장 가운데 31장', '31명 가운데 9명'], '초대권 숫자는 쿠폰과 따로 나온다');
  ok((await text('.versus')).includes('35명 늘었'), '앞 달과 비교한다', await text('.versus'));
  eq(await ev("[...document.querySelectorAll('.plans .n')].map((e) => e.textContent)"), ['41명', '63명', '28명'], '요금제별 구독자');
  ok((await text('#g-coupons')).includes('앞 달 58%') && (await text('#g-coupons')).includes('앞 달 30%'), '쿠폰도 앞 달과 비교한다', await text('#g-coupons'));
  ok((await text('#g-coupons')).includes('그 달에 받은 쿠폰 가운데 지금까지') && (await text('#g-invites')).includes('그 달에 보낸 초대권 가운데 지금까지'), '그 달 기준이라는 뜻을 적는다');
  eq(await ev("[...document.querySelectorAll('.trend figcaption')].map((e) => e.textContent)"), ['구독자', '해지율', '쿠폰 중 쓴 비율', '쿠폰 쓴 사람 중 결제한 비율', '초대권 중 쓰인 비율', '초대받은 친구 중 결제한 비율'], '쿠폰도 그래프가 있다');
  eq(await ev("document.querySelectorAll('.trend')[4].querySelectorAll('polyline').length"), 2, '기록이 없는 달에서 선이 끊긴다');
  eq(await overflow(), 0, '넓은 화면에서 옆으로 넘치지 않는다');
  await shot('03_숫자');
  await ev("document.querySelectorAll('.trend svg')[1].focus()");
  await ev("document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true }))");
  ok((await text('.tip:not([hidden])')).includes('9.2%'), '화살표로 앞 달 값을 본다', await text('.tip:not([hidden])'));
  if (SHOTS) { const y = await ev("document.querySelector('.trends').getBoundingClientRect().top + scrollY - 120"); await ev(`scrollTo(0, ${y})`); await sleep(100); const { data } = await cdp('Page.captureScreenshot', { format: 'png' }); fs.writeFileSync(path.join(SHOTS, '04_숫자_그래프_가리킬때_가짜자료.png'), Buffer.from(data, 'base64')); await ev('scrollTo(0, 0)'); }
  await click('#asTable');
  eq(await ev("document.querySelectorAll('tbody tr').length"), 7, '같은 숫자를 표로도 본다');
  await shot('05_숫자_표');
  await size(375, 812);
  eq(await overflow(), 0, '폰에서 표가 넘치지 않는다');
  await shot('20_폰_숫자_표');
  await click('#asTable');
  await sleep(100);
  eq(await overflow(), 0, '폰에서 그래프가 넘치지 않는다');
  await shot('06_폰_숫자');
  await size(1280);

  console.log('■ 달 고르기');
  ok(await ev("document.getElementById('monthNext').disabled"), '다음 달은 아직 못 고른다');
  S.metrics = (m) => ({ ...fullMetrics(m), subscribers: { single_monthly: 0, all_monthly: 0, all_semester: 0, total: m === '2027-02' ? 222 : 111 } });
  S.delay = { '2027-02': 500 };
  await click('#monthPrev'); await click('#monthPrev');
  await until("document.querySelector('.big')?.textContent.startsWith('111')");
  await sleep(600);
  ok((await text('.big')).startsWith('111') && (await ev("document.getElementById('monthPick').value")) === '2027-01', '늦게 온 다른 달의 답이 덮어쓰지 않는다');

  console.log('■ 서버가 준 글자는 글자로만 (XSS)');
  reset();
  S.user.name = EVIL;
  S.config.invite.shareText = EVIL;
  S.config.links.androidApp = `"><img src=x onerror="window.__xss=1">`;
  S.config.products.all_monthly = { googleProductId: EVIL, googleBasePlanId: EVIL, appleProductId: EVIL, refPrice: EVIL };
  S.config.invite.semesterStart = EVIL;
  S.status.google.missing = [EVIL];
  S.metrics = (m) => ({ ...fullMetrics(m), subscribers: { single_monthly: EVIL, all_monthly: 1, all_semester: 0, total: EVIL }, months: [{ month: EVIL, total: EVIL }, { month: '2027-02', total: EVIL, churn: EVIL }] });
  await login();
  await loaded();
  await click('[data-view=status]');
  await until("document.querySelector('#statusBody li')");
  ok((await text('#statusBody li')).includes('<img'), '꺾쇠가 글자 그대로 보인다');
  await click('[data-view=settings]');
  await formReady();
  await setting('invite.shareText', '새 글');
  await setting('products.all_monthly.googleProductId', 'new_id');
  await review();
  S.putError = { error: EVIL, code: 'bad_value', field: 'invite.shareText' };
  await save();
  ok((await text('[name="invite.shareText"] ~ div .error')).includes('<img'), '오류 글도 글자 그대로');
  await sleep(200);
  eq(await ev("[window.__xss ?? null, document.querySelectorAll('#appPane img, #confirm img, #appPane script').length]"), [null, 0], '서버 글자가 HTML 로 해석되지 않는다');

  console.log('■ 설정: 바뀐 칸만 보낸다');
  reset();
  await login('#settings');
  await formReady();
  ok(!(await seen('#savebar')), '바꾼 것이 없으면 저장 줄이 없다');
  ok((await text('#window')).includes('아직 정해지지'), '날짜가 비면 기간이 없다고 알린다');
  await setting('invite.semesterStart', '2027-03-02');
  await setting('invite.examDate', '2027-04-20');
  ok((await text('#window')).includes('2027년 3월 2일부터 2027년 3월 23일까지'), '보낼 수 있는 기간을 바로 계산한다 (문서의 예와 같다)', await text('#window'));
  await setting('invite.stopWeeksBefore', '8');
  ok((await text('#window')).includes('보낼 수 있는 날이 없습니다'), '거꾸로 된 기간을 알려 준다');
  await setting('invite.stopWeeksBefore', '4');
  await setting('invite.passMonths', '2');
  await setting('invite.passMonths', '1');
  eq(await text('#saveCount'), '바뀐 칸 2개', '되돌려 놓은 칸은 세지 않는다');
  await setting('products.all_monthly.refPrice', '12,345');
  await setting('invite.shareText', '같이 풀자');
  await shot('07_설정');
  await size(375, 812);
  eq(await overflow(), 0, '폰에서 설정이 넘치지 않는다');
  await shot('08_폰_설정');
  await size(1280);
  await review();
  ok((await text('.diff')).includes('비어 있음') && (await text('.diff')).includes('12,345원'), '무엇이 무엇으로 바뀌는지 보여 준다');
  ok((await text('.impact')).includes('즉시 학생이 초대권을 보낼 수'), '기간이 오늘을 포함하면 바로 열린다고 알린다');
  eq(S.puts.length, 0, '확인하기 전에는 보내지 않는다');
  await save();
  eq(S.puts, [{ invite: { semesterStart: '2027-03-02', examDate: '2027-04-20', shareText: '같이 풀자' }, products: { all_monthly: { refPrice: 12345 } } }], '바뀐 칸만 PUT 한다');
  ok((await text('#settingsDone')).includes('저장했습니다') && !(await seen('#savebar')), '저장했다고 알리고 저장 줄이 사라진다');

  console.log('■ 설정: 가입 쿠폰');
  eq(await ev("[...document.querySelectorAll('.set h2')].slice(0, 2).map((e) => e.textContent)"), ['가입 쿠폰', '전체 무료로 열기'], '쿠폰이 맨 앞, 전체 무료는 그 아래');
  ok((await text('#couponNote')).includes('지금 가입하면 1개월'), '지금 어떻게 되는지 알려 준다', await text('#couponNote'));
  await setting('signupCoupon.months', '2');
  await setting('signupCoupon.from', '2027-03-01');
  await setting('signupCoupon.to', '2027-02-01');
  ok((await text('#couponNote')).includes('받을 수 있는 날이 없습니다'), '거꾸로 된 기간을 알려 준다');
  await setting('signupCoupon.to', '2027-03-31');
  await setting('signupCoupon.useBy', '2027-04-30');
  await setting('signupCoupon.requirePhone', true);
  ok((await text('#couponNote')).includes('2027년 4월 30일까지 써야'), '쓸 수 있는 마지막 날을 말해 준다');
  await review();
  ok((await text('.impact')).includes('2027년 5월 1일부터 쓸 수 없습니다'), '안 쓴 쿠폰이 언제 막히는지 알린다', await text('.impact'));
  ok((await text('.impact')).includes('아무도 쿠폰을 쓸 수 없습니다'), '문자 업체 없이 휴대폰 인증을 켜면 경고한다');
  ok((await text('[data-path="signupCoupon.months"]')).includes('이미 받은 쿠폰의 개월 수는 그대로'), '개월 수는 새로 받는 쿠폰부터라고 알린다');
  await shot('18_쿠폰_저장전_확인', false);
  await click('#confirmCancel');
  S.status.sms = { ready: true, missing: [] };
  await review();
  ok(!(await text('.impact')).includes('아무도') && (await text('.impact')).includes('번호를 인증해야'), '문자 업체가 연결돼 있으면 막힌다고 하지 않는다');
  S.puts.length = 0;
  await save();
  eq(S.puts, [{ signupCoupon: { months: 2, from: '2027-03-01', to: '2027-03-31', useBy: '2027-04-30', requirePhone: true } }], '쿠폰도 바뀐 칸만 보낸다');
  await setting('signupCoupon.enabled', false);
  ok((await text('#couponNote')).includes('주지 않습니다'), '끄면 바로 알려 준다');
  await review();
  ok((await text('.impact')).includes('새로 주지 않습니다. 이미 받은 쿠폰은 그대로') && !(await text('.impact')).includes('번호'), '쿠폰을 끄는 영향을 알린다', await text('.impact'));
  await save();
  await setting('signupCoupon.useBy', '2027-03-09');
  await review();
  ok((await text('.impact')).includes('아직 쓰지 않은 쿠폰을 저장하는 즉시 쓸 수 없게'), '꺼 둔 동안에도 마지막 날을 당기면 받은 쿠폰이 막힌다고 알린다', await text('.impact'));
  await save();
  await setting('signupCoupon.useBy', '2027-04-30');
  await review();
  ok((await text('.impact')).includes('다시 쓸 수 있습니다'), '지난 마지막 날을 늦추면 다시 쓸 수 있다고 알린다', await text('.impact'));
  await save();
  await setting('signupCoupon.enabled', true);
  await review();
  ok((await text('.impact')).includes('이미 가입한 학생까지'), '다시 켜면 모두에게 나간다고 알린다');
  await save();

  console.log('■ 설정: 학생에게 바로 영향이 있는 변경');
  await setting('freeForAll.enabled', true);
  await review();
  ok((await text('.impact')).includes('모든 학생에게 전 과목이 열립니다') && (await text('.impact')).includes('쿠폰'), '전체 무료를 켜면 무엇이 멈추는지 알린다');
  await save();
  ok((await text('#couponNote')).includes('쿠폰을 쓸 수 없습니다'), '전체 무료인 동안은 쿠폰을 못 쓴다고 알린다');
  await setting('freeForAll.enabled', false);
  await setting('invite.stopWeeksBefore', '5');
  await review();
  ok((await text('.impact')).includes('바로 잠깁니다'), '무료를 끄면 바로 잠긴다고 알린다');
  ok((await text('.impact')).includes('2027년 3월 16일로 앞당겨'), '보낼 수 있는 마지막 날이 당겨지는 것도 알린다', await text('.impact'));
  ok(await ev("document.getElementById('confirmSave').disabled"), '읽었다고 누르기 전에는 저장할 수 없다');
  await shot('09_저장전_확인', false);
  await size(375, 812);
  await shot('10_폰_저장전_확인', false);
  await size(1280);
  await click('#confirmCancel');
  await click('#revert');
  ok(await ev("document.querySelector('[name=\"freeForAll.enabled\"]').checked") && !(await seen('#savebar')), '되돌리면 저장된 값으로 돌아온다');
  await setting('freeForAll.until', '2027-06-30');
  await review();
  ok((await text('.impact')).includes('2027년 7월 1일부터'), '끝나는 날이 생기면 언제부터 잠기는지 알린다', await text('.impact'));
  await click('#confirmCancel');
  await setting('freeForAll.until', '2027-03-09');
  await review();
  ok((await text('.impact')).includes('즉시 전체 무료가 끝납니다'), '지난 날짜를 넣으면 바로 끝난다고 알린다');
  await click('#confirmCancel');
  await click('#revert');

  console.log('■ 설정: 잘못 넣은 칸');
  await setting('links.publicBase', 'http://example.com');
  ok((await ev("document.querySelector('[name=\"links.publicBase\"]').closest('.field').innerText")).includes('https://'), 'https 가 아닌 주소는 받지 않는다');
  await click('#revert');
  await setting('invite.rewardMonths', '많이');
  ok((await text('[name="invite.rewardMonths"]') !== null) && await seen('.field.bad .error'), '숫자가 아니면 그 칸 옆에 알려 준다');
  const before = S.log.length;
  await click('#review');
  await sleep(150);
  ok(!(await ev("document.getElementById('confirm').open")) && S.log.length === before, '잘못된 칸이 있으면 저장으로 넘어가지 않는다');
  await click('#revert');
  // 날짜를 넣다 만 것: 진짜 키보드로 연도만 친다
  await ev("document.querySelector('[name=\"freeForAll.until\"]').focus()");
  for (const c of '2027') await cdp('Input.dispatchKeyEvent', { type: 'char', text: c });
  await ev("document.querySelector('[name=\"freeForAll.until\"]').dispatchEvent(new Event('input', { bubbles: true }))");
  if (await ev("document.querySelector('[name=\"freeForAll.until\"]').validity.badInput")) ok(await seen('.field.bad .error'), '넣다 만 날짜를 "끝나는 날 없음"으로 여기지 않는다');
  else console.log('  · 이 브라우저는 넣다 만 날짜를 만들지 못해 건너뜀');
  await click('#revert');
  S.putError = { error: '무료 이용 개월은 12 이하여야 합니다', code: 'bad_value', field: 'invite.passMonths' };
  await setting('invite.passMonths', '99');
  await review();
  await save();
  ok(!(await ev("document.getElementById('confirm').open")), '서버가 거절하면 확인 화면을 닫고');
  ok((await ev("document.querySelector('[name=\"invite.passMonths\"]').closest('.field').innerText")).includes('12 이하여야'), '서버가 알려 준 칸 옆에 이유를 보여 준다');
  eq(await ev('document.activeElement.name'), 'invite.passMonths', '그 칸으로 데려간다');
  ok(await seen('#savebar'), '고치던 내용은 남아 있다');
  await shot('11_설정_잘못된칸');
  S.putError = { error: '알 수 없는 오류', code: 'x' };
  await review(); await save();
  ok((await text('#confirmError')).includes('알 수 없는'), '칸을 모르면 확인 화면에 보여 준다');
  S.putError = null;
  await click('#confirmCancel');
  await click('#revert');

  console.log('■ 설정: 다른 창에서 먼저 바꿨을 때');
  await setting('invite.rewardMonths', '2');
  await setting('invite.passMonths', '3');
  S.config.invite.passMonths = 6; // 다른 창이 같은 칸을
  S.config.semesterMonths = 5; // 다른 창이 다른 칸을
  S.updatedAt += 1000;
  S.puts.length = 0;
  await review();
  const li = await ev("document.querySelector('[data-path=\"invite.passMonths\"]').innerText");
  ok(li.includes('다른 곳에서 먼저') && li.includes('6개월') && li.includes('3개월'), '같은 칸이 먼저 바뀌었으면 알려 준다', li);
  ok(!(await ev("document.querySelector('[data-path=\"invite.rewardMonths\"]').innerText")).includes('다른 곳'), '안 겹친 칸에는 알리지 않는다');
  await save();
  eq(S.puts, [{ invite: { rewardMonths: 2, passMonths: 3 } }], '남이 바꾼 다른 칸은 보내지 않는다');
  eq([S.config.semesterMonths, await ev("document.querySelector('[name=semesterMonths]').value")], [5, '5'], '남이 바꾼 칸은 그대로 두고 화면도 새 값으로');

  console.log('■ 설정: 확인 화면을 보는 사이 바뀌었을 때 (409)');
  await setting('invite.rewardMonths', '4');
  await review();
  const stamp = S.updatedAt;
  S.puts.length = 0;
  S.stamps.length = 0;
  S.beforePut = () => { S.config.invite.rewardMonths = 7; S.config.offlineGraceDays = 9; S.updatedAt += 5000; };
  await save();
  eq(S.stamps, [stamp], '읽을 때 받은 updatedAt 을 그대로 보낸다');
  eq([S.puts.length, S.config.invite.rewardMonths], [1, 7], '저절로 다시 보내지 않아 남의 값이 남아 있다');
  ok(await ev("document.getElementById('confirm').open") && (await text('#conflictNote')).includes('저장하지 않았습니다'), '저장하지 않았다고 알리고 확인 화면을 다시 보여 준다');
  const again = await text('[data-path="invite.rewardMonths"]');
  ok(again.includes('7개월') && again.includes('4개월') && again.includes('다른 곳에서 먼저'), '바뀐 칸을 새 값 기준으로 다시 보여 준다', again);
  ok((await text('#others')).includes('9일'), '다른 곳에서 바뀐 다른 칸도 알려 준다', await text('#others'));
  await shot('19_먼저_바뀐_설정', false);
  await save();
  eq([S.puts.at(-1), S.stamps.at(-1), S.config.invite.rewardMonths, S.config.offlineGraceDays], [{ invite: { rewardMonths: 4 } }, stamp + 5000, 4, 9], '다시 확인하면 새 updatedAt 으로 그 칸만 저장한다');
  await setting('invite.rewardMonths', '5');
  await review();
  S.beforePut = () => { S.config.invite.rewardMonths = 5; S.updatedAt += 5000; };
  await save();
  ok(!(await ev("document.getElementById('confirm').open")) && !(await seen('#savebar')) && (await text('#settingsDone')).includes('저장할 것이 없습니다'), '남이 같은 값으로 바꿨으면 저장할 것이 없다고 알린다');

  console.log('■ 쓰는 도중 권한이 끊기면');
  await setting('invite.passMonths', '4');
  S.deny = 401;
  await click('#review');
  await until("!document.getElementById('loginPane').hidden");
  ok((await text('#loginError')).includes('권한이 없습니다'), '로그인 화면에서 이유를 보여 준다');
  eq(await ev('sessionStorage.length'), 0, '토큰과 키를 지운다');
  S.deny = 0;
  await fill('#password', 'good-pass'); await fill('#adminKey', 'good-key'); await click('#loginBtn');
  await until("!document.getElementById('appPane').hidden");
  await sleep(200);
  eq([await ev("document.querySelector('[name=\"invite.passMonths\"]').value"), await text('#saveCount')], ['4', '바뀐 칸 1개'], '다시 들어오면 고치던 칸이 그대로');
  S.deny = 403;
  await click('[data-view=numbers]');
  await until("!document.getElementById('loginPane').hidden");
  eq(await ev("document.getElementById('numbersBody').childElementCount"), 0, '403 도 막고, 숫자를 화면 뒤에 남기지 않는다');

  console.log('■ 준비 상태');
  reset();
  await login('#status');
  await until("document.querySelectorAll('.ready').length === 3");
  eq(await ev("[...document.querySelectorAll('.ready .state')].map((e) => e.textContent)"), ['아직 연결되지 않음', '연결됨', '아직 연결되지 않음'], '세 가지를 따로 보여 준다');
  ok((await text('#statusBody')).includes('서비스 계정 키 파일'), '무엇이 없는지 보여 준다');
  await shot('12_준비상태');
  await size(375, 812);
  eq(await overflow(), 0, '폰에서 넘치지 않는다');
  await size(1280);
  await click('#logout');
  await sleep(150);
  ok(await seen('#loginPane') && await ev('sessionStorage.length') === 0, '로그아웃하면 토큰과 키가 지워진다');
  ok(S.log.some((r) => r.url === '/api/auth/logout' && r.auth === 'Bearer tok-1'), '서버에서도 로그아웃한다');

  console.log('■ 초대 화면');
  reset();
  await size(375, 812);
  const html = await (await fetch(`${BASE}/i/ABCD2345`)).text();
  ok(/og:title/.test(html) && /og:description/.test(html), '카카오톡 미리보기 글이 HTML 에 있다');
  ok(!/https?:\/\/(?!www\.w3\.org)/.test(html + fs.readFileSync(path.join(PUBLIC, 'invite/invite.js'), 'utf8')), '바깥 주소를 부르지 않는다');
  await go('/i/ABCD2345');
  await until("!document.getElementById('good').hidden");
  ok((await text('#from')).includes('홍*동') && (await text('h1')).includes('한 달 동안'), '누가 보냈는지, 몇 달인지');
  eq(await text('#code'), 'ABCD2345', '코드가 보인다');
  eq(await ev("document.getElementById('open').getAttribute('href')"), 'solvit://invite/ABCD2345', '앱에서 열기');
  ok(!(await seen('#getAndroid')) && !(await seen('#getIos')), '앱 받는 주소가 없으면 숨긴다');
  eq(await overflow(), 0, '폰에서 넘치지 않는다');
  await shot('13_폰_초대');
  await cdp('Browser.grantPermissions', { permissions: ['clipboardReadWrite'], origin: BASE });
  await click('#copy');
  await until("document.getElementById('copyState').textContent.includes('복사했어요')");
  eq(await ev('navigator.clipboard.readText()'), 'ABCD2345', '누르면 코드가 복사된다');

  S.code = { valid: true, reason: null, from: EVIL, months: 2, links: { androidApp: 'https://example.com/a', iosApp: 'javascript:window.__xss=1' } };
  await go('/i/ABCD2345');
  await until("!document.getElementById('good').hidden");
  ok((await text('#from')).includes('<img') && (await text('h1')).includes('2개월') && await ev('window.__xss ?? null') === null, '이름을 HTML 로 해석하지 않는다');
  ok(await seen('#getAndroid') && !(await seen('#getIos')), '앱 받는 주소는 https 일 때만 보인다');
  S.code = { ...S.code, from: '홍*동' };
  await go('/i/ABCD2345');
  await until("!document.getElementById('good').hidden");
  await shot('14_폰_초대_앱받기');

  for (const [reason, word] of [['invalid', '없는'], ['expired', '기간이 끝난'], ['used', '이미 쓰인'], ['free_for_all', '무료'], ['__proto__', '쓸 수 없는'], [null, '쓸 수 없는']]) {
    S.code = { valid: false, reason, from: null, months: 1 };
    await go('/i/ABCD2345');
    await until("!document.getElementById('bad').hidden");
    ok((await text('#badTitle')).includes(word), `못 쓰는 이유 ${reason}`, await text('#badTitle'));
    eq(await seen('#open'), reason === 'free_for_all', '  앱에서 열기는 쓸모 있을 때만');
    if (reason === 'expired') await shot('15_폰_초대_기간끝');
  }
  S.log.length = 0;
  await go(`/i/${encodeURIComponent('<img src=x onerror=1>')}`);
  await until("!document.getElementById('bad').hidden");
  ok((await text('#badTitle')).includes('없는') && S.log.length === 0, '이상한 코드는 서버에 묻지도 않는다');
  S.codeStatus = 500;
  await go('/i/ABCD2345');
  await until("!document.getElementById('bad').hidden");
  ok(await seen('#retry'), '서버가 답하지 않으면 다시 확인할 수 있다');
  S.codeStatus = 200;
  S.code = { valid: true, reason: null, from: '홍*동', months: 1 };
  await click('#retry');
  await until("!document.getElementById('good').hidden");
  ok(true, '다시 확인하면 열린다');
  await size(1280, 800);
  eq(await overflow(), 0, '넓은 화면에서도 넘치지 않는다');
  await shot('16_넓은화면_초대');

  if (SHOTS) {
    await go('/admin/');
    await sleep(400);
    await ev("document.querySelectorAll('dialog, .modal-back, .modal, .overlay').forEach((e) => e.remove())"); // 관리자 키 묻는 창을 치우고 메뉴만 본다
    await shot('17_출제실_들어가는길', false);
  }
  eq(errors.filter((e) => !/cdn\.jsdelivr|fonts\.g/.test(e)), [], '자바스크립트 오류가 없다');
} catch (e) {
  fails.push(`중단: ${e.message}`);
  console.error('  ✘', e.stack);
} finally {
  const gone = new Promise((r) => { chrome.once('exit', r); });
  await cdp('Browser.close').catch(() => chrome.kill());
  await Promise.race([gone, sleep(4000)]);
  server.close();
  server.closeAllConnections();
  try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 8, retryDelay: 200 }); } catch (_) { /* 임시 폴더라 남아도 된다 */ }
}
console.log(fails.length ? `\n✘ 실패 ${fails.length}: ${fails.join(' / ')}` : '\n✔ 모두 통과');
process.exit(fails.length ? 1 : 0);
