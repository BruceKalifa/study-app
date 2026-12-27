/**
 * 신고 화면(/admin/feedback/)을 진짜 서버와 진짜 브라우저(창 없는 크롬)로 눌러 본다. 사용자가 쓴 글이 코드로 돌지 않는지가 핵심.
 *
 *   node tools/test-feedback-web.mjs [--shots <그림 폴더>]
 *
 * 크롬이나 엣지가 있어야 한다. 못 찾으면 CHROME=<실행 파일> 로 알려 준다 (Node 22 이상). CI 는 돌리지 않는다. 글과 이름은 모두 지어낸 것이다.
 */
import fs from 'node:fs';
import os from 'node:os';
import net from 'node:net';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const SERVER = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const SHOTS = process.argv.includes('--shots') ? path.resolve(process.argv[process.argv.indexOf('--shots') + 1]) : '';
const KEY = 'web-test-key-0001';
const EVIL = '<img src=x onerror="window.__xss=1"><script>window.__xss=1</script>';
const fails = [];
let passed = 0;
const ok = (cond, what, seen) => { if (cond) { passed++; console.log('  ✔', what); } else { fails.push(what); console.log('  ✘', what, seen === undefined ? '' : `— ${JSON.stringify(seen)}`); } };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'solvit-feedback-web-'));
const port = await new Promise((r) => { const s = net.createServer().listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => r(p)); }); });
const BASE = `http://127.0.0.1:${port}`;
const server = spawn(process.execPath, [path.join(SERVER, 'server.js')], { stdio: 'ignore', windowsHide: true, env: { ...process.env, PORT: String(port), HOST: '127.0.0.1', DATA_DIR: path.join(tmp, 'data'), CONTENT_DIR: path.join(tmp, 'content'),
  ADMIN_KEY: KEY, SEED_ACCOUNTS: '', TEACHER_SIGNUP_CODE: 'tc', STUDENT_SIGNUP_CODES: 'T-UNIV:univ' } });
for (let i = 0; i < 100; i++) { try { if ((await fetch(`${BASE}/healthz`)).ok) break; } catch { await sleep(100); } }
const api = async (p, body, token, method = 'POST', key = '') => (await fetch(BASE + p, { method, headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}`, 'X-Admin-Key': key }, body: body && JSON.stringify(body) })).json();

const exe = [process.env.CHROME, ...[process.env.PROGRAMFILES, process.env['PROGRAMFILES(X86)'], process.env.LOCALAPPDATA].filter(Boolean)
  .flatMap((d) => [path.join(d, 'Google/Chrome/Application/chrome.exe'), path.join(d, 'Microsoft/Edge/Application/msedge.exe')]), '/usr/bin/google-chrome', '/usr/bin/chromium'].find((f) => f && fs.existsSync(f));
if (!exe) { server.kill(); console.error('크롬을 찾지 못했습니다. CHROME=<실행 파일> 로 알려 주세요.'); process.exit(2); }
const chrome = spawn(exe, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${path.join(tmp, 'chrome')}`, '--no-first-run', '--no-default-browser-check',
  '--disable-extensions', '--disable-background-networking', '--hide-scrollbars', '--lang=ko-KR', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'], windowsHide: true });

try {
  const wsUrl = await new Promise((resolve, reject) => {
    let buf = '';
    chrome.stderr.on('data', (d) => { buf += d; const m = /listening on (ws:\S+)/.exec(buf); if (m) resolve(m[1]); });
    setTimeout(() => reject(new Error('크롬이 켜지지 않습니다')), 30000).unref();
  });
  const ws = new WebSocket(wsUrl);
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  let seq = 0;
  let sessionId;
  const waiting = new Map();
  const errors = [];
  const cdp = (method, params = {}) => new Promise((resolve, reject) => { const id = ++seq; waiting.set(id, { resolve, reject }); ws.send(JSON.stringify({ id, method, params, sessionId })); });
  ws.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.id) { const w = waiting.get(m.id); waiting.delete(m.id); if (m.error) w.reject(new Error(m.error.message)); else w.resolve(m.result); return; }
    if (m.method === 'Runtime.exceptionThrown') errors.push(m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text);
    if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error' && m.params.entry.source !== 'network') errors.push(m.params.entry.text);
    if (m.method === 'Page.javascriptDialogOpening') cdp('Page.handleJavaScriptDialog', { accept: true }).catch(() => {});
  };
  const { targetId } = await cdp('Target.createTarget', { url: 'about:blank' });
  ({ sessionId } = await cdp('Target.attachToTarget', { targetId, flatten: true }));
  for (const d of ['Page', 'Runtime', 'Log']) await cdp(`${d}.enable`);
  const ev = async (expression) => {
    const r = await cdp('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true, userGesture: true });
    if (r.exceptionDetails) throw new Error(`${expression.slice(0, 90)} → ${r.exceptionDetails.exception?.description || r.exceptionDetails.text}`);
    return r.result.value;
  };
  const until = async (expression, what = expression) => {
    for (let i = 0; i < 400; i++) { try { if (await ev(expression)) return; } catch { /* 옮겨 가는 중 */ } await sleep(50); }
    throw new Error(`기다려도 안 됨: ${what} / ${await ev("document.querySelector('#list').innerText.slice(0, 500)")}`);
  };
  const size = async (width, height) => { await cdp('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 500 }); await sleep(150); };
  const set = (sel, v) => ev(`(() => { const e = document.querySelector(${JSON.stringify(sel)}); e.value = ${JSON.stringify(v)}; for (const t of ['input', 'change']) e.dispatchEvent(new Event(t, { bubbles: true })); })()`);
  const click = (sel) => ev(`document.querySelector(${JSON.stringify(sel)}).click()`);
  const rows = () => ev("[...document.querySelectorAll('.item .say')].map((e) => e.textContent)");
  const overflow = () => ev('document.documentElement.scrollWidth - document.documentElement.clientWidth');
  const shot = async (name) => {
    if (!SHOTS) return;
    fs.mkdirSync(SHOTS, { recursive: true });
    const { data } = await cdp('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(path.join(SHOTS, `${name}.png`), Buffer.from(data, 'base64'));
  };

  // ── 자료 ──
  const t = await api('/api/auth/signup', { role: 'teacher', loginId: 'web.teach', password: 'pass-1234', name: '시험', teacherCode: 'tc' });
  const kids = [];
  for (const name of ['가나', '다라', EVIL.slice(0, 20)]) kids.push((await api('/api/auth/signup', { role: 'student', loginId: `web.kid${kids.length}`, password: 'pass-1234', name, studentCode: 'T-UNIV', grade: '대학생' })).token);
  let n = 0;
  const info = (where) => ({ version: '0.1 (빌드 120)', build: 120, device: 'UP1A.231005.007', size: '369×905', where, problemId: where === '문제 풀기' ? 'calc-3-12' : '' });
  const pngOf = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==', 'base64').toString('base64');
  const send = (kid, kind, text, where, extra = {}) => api('/api/feedback', { id: `web_test_${++n}`, kind, text, info: info(where), ...extra }, kids[kid]);
  const err = (message, where, count) => ({ id: `web_err_${++n}`, message, stack: '#0 _SolveScreenState._next (package:study_app/screens/solve_screen.dart:410:12)\n#1 _InkCanvasState._up (package:study_app/ink/ink_canvas.dart:88:3)', where, version: '0.1 (빌드 120)', build: 120, n: count, at: Date.now() - 60000 });
  await send(0, 'broken', '지우개 버튼을 누른 채로 지우다가 펜을 떼면 갑자기 글씨가 써져요.', '문제 풀기', { photo: pngOf, errors: [err('RangeError (index): Not in range 0..3: 4', '문제 풀기', 3)] });
  await send(1, 'annoying', '가로로 들고 풀 때 펜 바꾸는 바가 위에서 오른쪽으로 움직여요.', '문제 풀기');
  await send(1, 'wish', '답에 쓴 허수 i를 더 잘 알아봤으면 좋겠어요.', '문제 풀기');
  await send(0, 'book', '3단원 예제 4번 답이 해설과 달라요.', '교재 보기');
  await send(2, 'broken', EVIL, EVIL, { errors: [err(EVIL, EVIL, 1)] });
  await api('/api/feedback/errors', { info: info('홈'), errors: [err('Null check operator used on a null value', '홈', 41)] }, kids[1]);

  console.log('■ 들어가기');
  await size(1280, 900);
  await cdp('Page.navigate', { url: `${BASE}/admin/feedback/` });
  await until("!document.getElementById('loginPane').hidden");
  await set('#loginId', 'web.teach'); await set('#password', 'pass-1234'); await set('#adminKey', 'nope'); await click('#loginBtn');
  await until("document.getElementById('loginError').textContent.includes('관리자 키')");
  ok(await ev("document.getElementById('appPane').hidden && sessionStorage.length === 0"), '관리자 키가 틀리면 못 들어간다');
  await set('#adminKey', KEY); await click('#loginBtn');
  await until("document.querySelectorAll('.item').length === 5", '목록');
  ok(await ev("localStorage.length === 0 && !location.href.includes('key')"), '키는 주소와 localStorage 에 남지 않는다');

  console.log('■ XSS');
  ok((await rows())[0] === EVIL, '쓴 글이 글자 그대로 보인다');
  await ev("document.querySelectorAll('.item').forEach((e) => { e.open = true; })");
  await sleep(300);
  ok(await ev("window.__xss === undefined && !document.querySelector('#appPane script, #appPane img')"), '글·이름·화면·오류에 든 태그가 하나도 만들어지지 않는다');
  await ev("document.querySelectorAll('.item').forEach((e) => { e.open = false; })");

  console.log('■ 거르기와 답장');
  await api(`/api/admin/feedback/${await ev("document.querySelector('.item').dataset.id")}`, undefined, t.token, 'DELETE', KEY);
  await click('#reload');
  await until("document.querySelectorAll('.item').length === 4");
  await set('#f-kind', 'wish');
  await until("document.querySelectorAll('.item').length === 1");
  ok((await rows())[0].includes('허수'), '종류로 거른다');
  await set('#f-kind', ''); await set('#f-sort', 'many');
  await until("document.querySelectorAll('.item').length === 4");
  await set('#f-q', '지우개');
  await until("document.querySelectorAll('.item').length === 1");
  await click('.item summary');
  await until("!!document.querySelector('.item textarea')");
  await ev("[...document.querySelectorAll('.item .link')].find((b) => b.textContent === '사진 보기').click()");
  await until("document.querySelector('.item img')?.naturalWidth === 1", '사진');
  ok(true, '사진은 눌러야 불러온다');
  await set('.item textarea', '찾았어요. 다음 버전에서 고칠게요.');
  await set('.item .acts select', 'fixing');
  await click('.item .primary');
  await until("document.querySelector('.item .state').textContent === '고치는 중' && !!document.querySelector('.item .reply')", '저장');
  const seen = (await api('/api/feedback', undefined, kids[0], 'GET')).reports.find((r) => r.text.includes('지우개'));
  ok(seen.status === 'fixing' && seen.replies[0].text.startsWith('찾았어요'), '보낸 사람에게 상태와 답장이 간다');
  await set('#f-q', '');
  await until("document.querySelectorAll('.item').length === 4");
  await ev("[...document.querySelectorAll('.item')].find((e) => e.textContent.includes('지우개')).open = true");
  await sleep(200);
  ok(await overflow() === 0, '넓은 화면에서 넘치지 않는다');
  await shot('신고_목록');
  await size(375, 812);
  ok(await overflow() === 0, '폰에서 넘치지 않는다', await overflow());
  await shot('신고_폰');
  await size(1280, 900);

  console.log('■ 오류 기록');
  await click('[data-view=errors]');
  await until("document.querySelectorAll('.item.code').length === 3");
  ok((await rows())[0].startsWith('Null check') && await ev("document.querySelector('.state.big').textContent.startsWith('41번')"), '많이 나온 순으로 보인다');
  ok(await ev("window.__xss === undefined && !document.querySelector('#appPane img')"), '오류 글의 태그도 글자로만');
  await click('.item summary');
  await until("!!document.querySelector('.item pre')");
  await shot('신고_오류');
  await set('.item .acts select', 'done'); await click('.item .primary');
  await until("document.querySelector('.item .meta').textContent.includes('고쳤어요')", '오류 상태');
  ok(true, '오류를 고쳤다고 표시한다');
  await click('#logout');
  await until("!document.getElementById('loginPane').hidden");
  ok(await ev("sessionStorage.length === 0 && !document.querySelector('.item')"), '로그아웃하면 글과 키가 지워진다');
  ok(!errors.length, '스크립트 오류가 없다', errors);
  await cdp('Browser.close').catch(() => {});
} catch (e) { fails.push(e.message); console.log('  ✘', e.message); } finally {
  chrome.kill();
  server.kill();
  await sleep(500);
  try { fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); } catch { /* 크롬이 아직 잡고 있으면 둔다 */ }
}
console.log(`\n통과 ${passed}, 실패 ${fails.length}`);
process.exit(fails.length ? 1 : 0);
