#!/usr/bin/env node
'use strict';
/**
 * 저장소(json-store.js) 점검: 잠긴 파일 · 깨진 파일 · 저장 실패에서 자료를 잃지 않는가
 *
 *   npm run test:store
 */

const fs = require('fs');
const os = require('os');
const net = require('net');
const path = require('path');
const { spawn } = require('child_process');

const SERVER_DIR = path.join(__dirname, '..');
const { JsonStore } = require('../json-store');

let passed = 0;
let failed = 0;
function ok(cond, label, extra) {
  if (cond) { passed++; console.log(`  ✔ ${label}`); }
  else { failed++; console.log(`  ✘ ${label}${extra !== undefined ? ' — ' + (typeof extra === 'string' ? extra : JSON.stringify(extra)).slice(0, 600) : ''}`); }
}
function section(t) { console.log(`\n■ ${t}`); }
const sleep = (ms) => new Promise((r) => { setTimeout(r, ms); });
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'solvit-store-test-'));
let no = 0;
const newDir = () => { const d = path.join(root, `d${++no}`); fs.mkdirSync(d); return d; };
const errno = (code) => Object.assign(new Error(code), { code });
/** 잠깐 fs 함수를 바꿔 끼운다 */
async function patched(obj, name, make, run) {
  const real = obj[name];
  obj[name] = make(real.bind(obj));
  try { return await run(); } finally { obj[name] = real; }
}
const open = (file, logs = []) => new JsonStore({ file, empty: () => ({ version: 1, rows: [] }), log: (m) => logs.push(m) });
const tryLoad = (s) => { try { s.load(); return null; } catch (e) { return e; } };

async function testLoad() {
  section('읽기');
  const dir = newDir();
  const file = path.join(dir, 'a.json');
  let s = open(file).load();
  ok(s.data.rows.length === 0, '파일이 없으면 새로 시작한다');
  fs.writeFileSync(file, '{"version":1,"rows":[1,2]}\n');
  // 잠김
  const locked = (times) => (real) => (f, ...a) => { if (String(f) === file && times-- > 0) throw errno('EBUSY'); return real(f, ...a); };
  s = open(file);
  let e = await patched(fs, 'readFileSync', locked(4), async () => tryLoad(s));
  ok(!e && s.data.rows.length === 2, '잠깐 잠긴 파일은 기다렸다 읽는다', e && e.message);
  const logs = [];
  s = open(file, logs);
  e = await patched(fs, 'readFileSync', locked(Infinity), async () => tryLoad(s));
  ok(e && e.code === 'STORE_UNREADABLE' && fs.readFileSync(file, 'utf8').includes('[1,2]') && fs.readdirSync(dir).length === 1, '계속 잠겨 있으면 멈추고, 파일은 그대로 둔다', [e && e.code, fs.readdirSync(dir)]);
  // 깨짐
  for (const [bad, why] of [['{"rows":[1', '잘린 파일'], ['', '빈 파일'], ['\0\0\0\0', '0으로 채워진 파일'], ['[1]', '객체가 아닌 파일']]) {
    const d = newDir();
    const f = path.join(d, 'a.json');
    fs.writeFileSync(f, bad);
    e = tryLoad(open(f));
    ok(e && e.code === 'STORE_UNREADABLE' && fs.readFileSync(f, 'utf8') === bad, `${why}: 되살릴 것이 없으면 멈추고 원본을 둔다`, e && e.message);
  }
  // 직전 정상본
  const d = newDir();
  const f = path.join(d, 'a.json');
  s = open(f).load();
  s.data.rows.push(1); await s.save();
  s.data.rows.push(2); await s.save();
  ok(JSON.parse(fs.readFileSync(f, 'utf8')).rows.length === 2 && JSON.parse(fs.readFileSync(`${f}.bak`, 'utf8')).rows.length === 1, '저장할 때마다 직전 정상본을 .bak 으로 남긴다', fs.readdirSync(d));
  fs.writeFileSync(f, '{"rows":[1,2');
  const said = [];
  s = open(f, said).load();
  ok(s.data.rows.length === 1 && s.recovered === true && said.length > 0 && fs.readdirSync(d).some((x) => x.includes('.broken-')), '깨지면 .bak 으로 되살리고 깨진 파일도 보관한다', [s.data, fs.readdirSync(d)]);
  ok(open(f).load().data.rows.length === 1, '되살린 뒤 다시 켜도 같다');
  fs.rmSync(f);
  ok(open(f).load().data.rows.length === 1, '파일만 사라졌으면 .bak 으로 되살린다');
}

async function testSave() {
  section('쓰기');
  let dir = newDir();
  let file = path.join(dir, 'a.json');
  let s = open(file).load();
  const order = [];
  await patched(fs.promises, 'open', (real) => async (f, ...a) => { const h = await real(f, ...a); const sync = h.sync.bind(h); h.sync = async () => { if (String(f).endsWith('.tmp')) order.push('sync'); return sync(); }; return h; }, () =>
    patched(fs.promises, 'rename', (real) => async (a, b) => { if (b === file) order.push('rename'); return real(a, b); }, async () => { s.data.rows.push(1); await s.save(); }));
  ok(order.join() === 'sync,rename', '디스크에 내려쓴 뒤에 바꿔 끼운다', order);
  // 잠깐 잠긴 rename
  let n = 3;
  let got = await patched(fs.promises, 'rename', (real) => async (a, b) => { if (b === file && n-- > 0) throw errno('EPERM'); return real(a, b); }, async () => { s.data.rows.push(2); return s.save(); });
  ok(got === true && JSON.parse(fs.readFileSync(file, 'utf8')).rows.length === 2, 'rename 이 잠깐 막히면 다시 해 본다', got);
  // 바뀐 것이 없으면
  let writes = 0;
  await patched(fs.promises, 'rename', (real) => async (a, b) => { if (b === file) writes++; return real(a, b); }, async () => { await s.save(); await s.save(); });
  ok(writes === 0, '바뀐 것이 없으면 쓰지 않는다', writes);
  // 오래 막힘 → 뒤에서 이어 간다
  let blocked = true;
  await patched(fs.promises, 'rename', (real) => async (a, b) => { if (b === file && blocked) throw errno('EBUSY'); return real(a, b); }, async () => {
    s.data.rows.push(3);
    got = await s.save().catch((e) => e);
    ok(got === false && s.stuck === true, '끝내 막히면 false 를 돌려주고 막혔다고 표시한다', String(got));
    blocked = false;
    await sleep(2500);
  });
  ok(s.stuck === false && JSON.parse(fs.readFileSync(file, 'utf8')).rows.length === 3, '풀리면 뒤에서 저절로 저장한다', fs.readFileSync(file, 'utf8'));
  // 끄는 중: 쓰던 옛 내용이 새 내용을 덮지 않는다
  dir = newDir();
  file = path.join(dir, 'a.json');
  s = open(file).load();
  s.data.rows.push('old');
  await patched(fs.promises, 'rename', (real) => async (a, b) => { await sleep(100); return real(a, b); }, async () => {
    await patched(fs.promises, 'open', (real) => async (...a) => { await sleep(100); return real(...a); }, async () => {
      const slow = s.save();
      await sleep(30);
      s.data.rows.push('new');
      s.touch();
      s.saveSync();
      await slow.catch(() => {});
      await sleep(400);
    });
  });
  ok(JSON.parse(fs.readFileSync(file, 'utf8')).rows.join() === 'old,new', '끌 때 저장한 새 내용을 쓰던 옛 내용이 덮지 않는다', fs.readFileSync(file, 'utf8'));
}

/** JsonStore 를 쓰는 모든 것 */
function makers(dir) {
  const log = () => {};
  const accounts = () => require('../accounts').createAccountsApi({ dataDir: dir, log });
  const stub = { setBillingHooks: () => {}, allStudents: () => [], userById: () => null };
  return {
    'accounts.json': accounts,
    'study.json': accounts,
    'books.json': () => require('../books').createBooksApi({ dataDir: dir, accounts: stub, covers: () => false, log }),
    'questions.json': () => require('../questions').createQuestionsApi({ dataDir: dir, accounts: stub, log }),
    'community.json': () => require('../community').createCommunityApi({ dataDir: dir, checkKey: () => {}, accounts: stub, log }),
    'ranking.json': () => require('../ranking').createRankingApi({ dataDir: dir, log }),
    'billing.json': () => require('../billing').createBillingApi({ dataDir: dir, accounts: stub, checkKey: () => {}, subjects: () => [], log }),
  };
}
async function testEveryStore() {
  section('저장소를 쓰는 모든 파일');
  for (const name of Object.keys(makers(root))) {
    const dir = newDir();
    fs.writeFileSync(path.join(dir, name), '{"users":[{"id":"u1"');
    let e = null;
    try { makers(dir)[name](); } catch (x) { e = x; }
    await sleep(50);
    ok(e && e.code === 'STORE_UNREADABLE' && fs.readFileSync(path.join(dir, name), 'utf8') === '{"users":[{"id":"u1"', `${name}: 깨졌으면 멈추고 덮지 않는다`, [e && e.message, fs.readdirSync(dir)]);
  }
}

// ───────────────────────── 실제 서버 ─────────────────────────
async function start(dir, env = {}) {
  const port = await new Promise((resolve) => { const s = net.createServer(); s.listen(0, '127.0.0.1', () => { const { port: p } = s.address(); s.close(() => resolve(p)); }); });
  const child = spawn(process.execPath, [path.join(SERVER_DIR, 'server.js')], {
    env: { ...process.env, PORT: String(port), HOST: '127.0.0.1', DATA_DIR: dir, CONTENT_DIR: path.join(dir, 'content'), ADMIN_KEY: '', SEED_ACCOUNTS: '', STUDENT_SIGNUP_CODES: 'T-UNIV:univ', CLOSED_COHORTS: '', ...env },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  const srv = { child, out: '', code: null, base: `http://127.0.0.1:${port}` };
  child.stdout.on('data', (d) => { srv.out += d; });
  child.stderr.on('data', (d) => { srv.out += d; });
  const gone = new Promise((r) => { child.on('exit', (c) => { srv.code = c; r(); }); });
  srv.stop = async () => { child.kill(); await gone; };
  for (let i = 0; i < 150 && srv.code === null; i++) { try { if ((await fetch(`${srv.base}/healthz`)).ok) break; } catch (_) { /* 아직 */ } await sleep(100); }
  let n = 0;
  srv.signup = async (loginId = `stud${++n}`) => {
    const r = await fetch(`${srv.base}/api/auth/signup`, { method: 'POST', body: JSON.stringify({ role: 'student', loginId, password: 'pass-word-1', name: '학생', studentCode: 'T-UNIV', grades: ['대학생'] }) });
    return { status: r.status, json: await r.json() };
  };
  return srv;
}
const stopped = (srv) => srv.code !== null && srv.code !== 0;

async function testServer() {
  section('실제 서버: 켜지 않아야 할 때');
  const broken = newDir();
  fs.writeFileSync(path.join(broken, 'accounts.json'), '{"users":[');
  const lost = newDir();
  fs.mkdirSync(path.join(lost, 'billing-keys'));
  fs.writeFileSync(path.join(lost, 'billing-keys', 'server-secret.txt'), `${'ab'.repeat(32)}\n`);
  const locked = newDir();
  fs.mkdirSync(path.join(locked, 'study.json')); // 읽을 수 없는 파일 대신 폴더
  const [a, b, c] = await Promise.all([start(broken), start(lost), start(locked)]);
  for (const x of [a, b, c]) if (x.code === null) await x.stop().then(() => { x.code = null; });
  ok(stopped(a) && a.out.includes('accounts.json') && fs.readFileSync(path.join(broken, 'accounts.json'), 'utf8') === '{"users":[', '계정 파일이 깨졌으면 켜지지 않는다', [a.code, a.out]);
  ok(stopped(b) && b.out.includes('billing.json') && !fs.existsSync(path.join(lost, 'billing.json')) && !b.out.includes('abab'), '비밀값은 있는데 결제 기록이 없으면 켜지지 않는다', [b.code, b.out]);
  ok(stopped(c) && c.out.includes('study.json'), '읽을 수 없으면 켜지지 않는다', [c.code, c.out]);

  section('실제 서버: 처음 켜고 바로 껐다 켜기 · 예전 자료');
  const dir = newDir();
  let s = await start(dir);
  const key = (s.out.match(/관리자 키:\s+(\S+)/) || [])[1] || '';
  ok(/^[A-Za-z0-9_-]{32,}$/.test(key) && fs.readFileSync(path.join(dir, 'admin-key.txt'), 'utf8').trim() === key, '저절로 만드는 관리자 키는 긴 무작위 글', key.length);
  await s.stop();
  s = await start(dir);
  ok(s.code === null && s.out.includes(key), '아무것도 안 하고 껐다 켜도 켜지고, 키도 그대로다', s.out.slice(-600));
  // 요금제가 없던 때의 자료 (billing.json · .bak 없음)
  await s.signup('oldone');
  await s.stop();
  const old = newDir();
  const acc = JSON.parse(fs.readFileSync(path.join(dir, 'accounts.json'), 'utf8'));
  fs.writeFileSync(path.join(old, 'accounts.json'), JSON.stringify(acc));
  fs.writeFileSync(path.join(old, 'admin-key.txt'), '482913\n');
  s = await start(old);
  const r = await fetch(`${s.base}/api/auth/login`, { method: 'POST', body: JSON.stringify({ loginId: 'oldone', password: 'pass-word-1' }) });
  ok(r.status === 200 && fs.readFileSync(path.join(old, 'admin-key.txt'), 'utf8') === '482913\n' && /관리자 키가 짧/.test(s.out), '예전 자료로 켜지고, 짧은 관리자 키는 바꾸지 않고 알린다', [r.status, s.out.slice(-800)]);

  section('실제 서버: 저장이 막힘');
  const file = path.join(old, 'accounts.json');
  fs.rmSync(file);
  fs.mkdirSync(file); // 파일을 바꿔 끼울 수 없게
  const first = await s.signup();
  const second = await s.signup();
  const read = await fetch(`${s.base}/api/content/manifest`);
  ok(first.status === 200 && second.status === 503 && second.json.code === 'save_failed' && read.status !== 503, '이미 받은 변경은 지키고, 막힌 동안 새 변경은 받기 전에 거절한다', [first, second, read.status]);
  fs.rmdirSync(file);
  for (let i = 0; i < 60 && !fs.existsSync(file); i++) await sleep(100);
  const third = await s.signup();
  const names = JSON.parse(fs.readFileSync(file, 'utf8')).users.map((u) => u.loginId);
  ok(third.status === 200 && names.join() === 'oldone,stud1,stud3', '풀리면 저절로 저장하고 다시 받는다', names);
  await s.stop();
}

(async () => {
  for (const fn of [testLoad, testSave, testEveryStore, testServer]) {
    try { await fn(); } catch (e) { ok(false, `${fn.name} 이 끝까지 돌지 못함`, e.stack); }
  }
  fs.rmSync(root, { recursive: true, force: true });
  console.log(`\n${failed === 0 ? '✔ 모두 통과' : '✘ 실패 있음'} — 성공 ${passed}, 실패 ${failed}\n`);
  process.exit(failed === 0 ? 0 : 1);
})();
