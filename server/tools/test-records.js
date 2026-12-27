#!/usr/bin/env node
'use strict';
/**
 * 여러 기기의 풀이 기록 · 오답노트 · 공부시간 합치기 점검 (server/record-sync.js)
 *
 *   npm run test:records
 */

const fs = require('fs');
const os = require('os');
const net = require('net');
const path = require('path');
const { spawn } = require('child_process');
const { openSync, changesOf, LIMITS } = require('../record-sync');

const SERVER_DIR = path.join(__dirname, '..');
const MIN = 60000, HOUR = 60 * MIN, DAY = 24 * HOUR;
let passed = 0, failed = 0;
function ok(cond, label, extra) {
  if (cond) { passed++; console.log(`  ✔ ${label}`); }
  else { failed++; console.log(`  ✘ ${label}${extra !== undefined ? ' — ' + JSON.stringify(extra).slice(0, 500) : ''}`); }
}
const eq = (a, b, label) => ok(JSON.stringify(a) === JSON.stringify(b), label, { got: a, want: b });
function section(t) { console.log(`\n■ ${t}`); }
const att = (id, pid, good, at, extra) => ({ id, pid, base: pid, sub: 'em1', unit: 'u', topic: 't', ans: '1', exp: good ? '1' : '2', ok: good, ms: 30000, at, mode: 'practice', v: 2, ...extra });

// ───────── 서버를 띄우지 않고 (시각을 정해서) ─────────
const NOW = Date.UTC(2026, 8, 10, 3); // 한국 시간 낮 12시
const student = () => ({ attempts: [] });
/** accounts.js 의 sync() 와 같은 순서로 */
function sync(r, body, now = NOW) {
  const m = openSync(r, body, now);
  const have = new Set(r.attempts.map((a) => a.id));
  for (const raw of body.attempts || []) {
    const a = { ...raw };
    if (!have.has(a.id) && m.take(a)) r.attempts.push(a);
  }
  return m.close().changes;
}

function unit() {
  section('구간 합치기와 거르기');
  let r = student();
  const s1 = NOW - 3 * HOUR;
  let c = sync(r, { since: 0, study: { since: NOW - DAY, spans: [[s1, s1 + HOUR, 'em1', 0], [s1, s1 + HOUR, 'em1', 0]] } });
  ok(r.spans.length === 1, '같은 구간은 한 번만 저장');
  eq(c.study.spans, [], '방금 보낸 것은 되돌려 주지 않는다');
  const a = c;
  c = sync(r, { since: 0, study: { since: NOW - 2 * DAY, spans: [[s1 + 30 * MIN, s1 + 90 * MIN, '', 2]] } });
  eq(c.study, { since: NOW - 2 * DAY, spans: [[s1, s1 + HOUR, 'em1', 0]] }, '다른 기기의 구간과 더 이른 시작 때를 받는다');
  c = sync(r, { since: a.rev, era: a.era });
  eq(c.study.spans, [[s1 + 30 * MIN, s1 + 90 * MIN, '', 2]], '다음에는 새로 생긴 것만');
  const rev = c.rev;
  c = sync(r, { since: rev, era: a.era });
  ok(c.rev === rev && !c.attempts.length && !c.marks.length && !c.study.spans.length, '바뀐 것이 없으면 번호도 그대로');
  sync(r, { since: 0, study: { spans: [[s1, s1 + 2 * HOUR, 'em1', 0]] } });
  sync(r, { since: 0, study: { spans: [[s1, s1 + HOUR, 'em1', 0]] } });
  eq(sync(r, { since: rev, era: a.era }).study.spans, [[s1, s1 + 2 * HOUR, 'em1', 0]], '이어 잰 구간은 늘어나고, 늦게 온 짧은 것이 줄이지 않는다');
  r = student();
  sync(r, { since: 0, study: { spans: [
    [NOW - HOUR, NOW + 11 * MIN, 'a', 0], [NOW + DAY, NOW + DAY + HOUR, 'a', 0], [NOW - 30 * HOUR, NOW - HOUR, '', 2], [NOW, NOW - 1, 'a', 0],
    [-5, 10, 'a', 0], [NOW - HOUR, NOW, 'a', 7], ['x', NOW, 'a', 0], null, 'x', [NOW - HOUR, NaN, 'a', 0], [NOW - HOUR, NOW + 5 * MIN, 'good', 0]] } });
  eq(r.spans.map((x) => x[2]), ['good'], '미래 · 24시간 넘는 것 · 거꾸로 된 것 · 모양이 틀린 것은 버린다');
  for (const bad of [{ study: [] }, { study: { spans: {} } }, { marks: {} }, { study: { spans: Array(LIMITS.spansPerSync + 1).fill([1, 2, '', 0]) } }, { marks: Array(LIMITS.marksPerSync + 1).fill({}) }]) {
    let st = 0;
    try { openSync(student(), bad, NOW); } catch (e) { st = e.status; }
    ok(st === 400, `모양이 틀리거나 너무 많으면 400 (${Object.keys(bad)[0]})`);
  }

  section('오래된 구간 줄이기');
  r = student();
  const old = NOW - 400 * DAY; // 한국 시간 낮 12시
  c = sync(r, { since: 0, study: { more: true, spans: [[old, old + HOUR, 'em1', 0], [NOW - HOUR, NOW, 'em1', 0]] } });
  ok(r.spans.length === 2 && !r.days, '나눠 보내는 중에는 줄이지 않는다');
  const seen = c.rev;
  c = sync(r, { since: seen, era: c.era, study: { spans: [
    [old + 30 * MIN, old + 90 * MIN, 'phy', 1], [old + HOUR, old + 2 * HOUR, '', 2], [old + 11 * HOUR + 30 * MIN, old + 12 * HOUR + 30 * MIN, 'phy', 0]] } });
  const [d1, d2] = Object.keys(r.days);
  eq(r.days[d1], { t: HOUR, a: 90 * MIN, s: { em1: HOUR, phy: HOUR } }, '하루 합계: 겹친 것은 한 번, 타이머와 겹친 것은 타이머로');
  eq(r.days[d2], { t: 0, a: 30 * MIN, s: { phy: 30 * MIN } }, '자정을 넘긴 구간은 두 날로');
  ok(r.spans.length === 1 && c.study.folded === r.folded && c.study.days[d1].t === HOUR, '구간은 지우고 합계를 내려준다');
  sync(r, { since: 0, study: { spans: [[old, old + HOUR, 'em1', 0], [old + 5 * HOUR, old + 6 * HOUR, 'em1', 0]] } });
  ok(r.spans.length === 1 && r.days[d1].a === 90 * MIN, '이미 줄인 날에 다시 온 구간은 더하지 않는다');
  eq(Object.keys(changesOf(r, r.seq).study), ['since', 'spans'], '바뀌지 않은 합계는 다시 보내지 않는다');
  r = student();
  for (let i = 0; i < 5; i++) {
    sync(r, { since: 0, study: { spans: Array.from({ length: 5000 }, (_, k) => [NOW - (100 - i * 10) * DAY + k * 2000, NOW - (100 - i * 10) * DAY + k * 2000 + 1000, 'a', 0]) } });
  }
  ok(r.spans.length <= LIMITS.spans && Object.values(r.days).reduce((n, d) => n + d.a, 0) + r.spans.length * 1000 === 25000 * 1000, '수가 한도를 넘으면 오래된 날부터 줄이고 합은 그대로', [r.spans.length]);

  section('오답노트 상태');
  r = student();
  const T = NOW - 10 * DAY;
  const review = (rv) => { sync(r, { since: 0, marks: [{ id: 'p', review: rv }] }); return r.marks.p.review; };
  review([1, T, T, 0, T + DAY]);
  eq(review([0, T + HOUR, T + HOUR, 0, 0]), [0, T + HOUR, T + HOUR, 0, 0], '틀린 뒤 졸업하면 졸업');
  eq(review([1, T, T + 5 * HOUR, 2, T + DAY]), [0, T + HOUR, T + HOUR, 0, 0], '졸업보다 먼저 틀린 것이 늦게 와도 되돌아오지 않는다');
  eq(review([1, T + 2 * HOUR, T + 2 * HOUR, 0, T + DAY]), [1, T + 2 * HOUR, T + 2 * HOUR, 0, T + DAY], '졸업한 뒤 다시 틀리면 오답노트로');
  eq(review([1, T + 2 * HOUR, T + 3 * HOUR, 1, T + 4 * DAY]), [1, T + 2 * HOUR, T + 3 * HOUR, 1, T + 4 * DAY], '같은 오답은 더 나중까지 푼 쪽');
  sync(r, { since: 0, marks: [{ id: 'p', bm: [1, T], memo: ['가', T + 5] }, { id: 'p', bm: [0, T - 1], memo: ['나', T] }, { id: '' }, { id: 'z' }, null] });
  eq([r.marks.p.bm, r.marks.p.memo, Object.keys(r.marks)], [[1, T], ['가', T + 5], ['p']], '북마크·메모는 나중 것이 이긴다');
  c = sync(r, { since: r.seq, era: r.era, marks: [{ id: 'p', bm: [0, T - 1] }] });
  eq(c.marks, [], '이미 받은 것은 다시 주지 않는다');
  sync(r, { since: 0, marks: [{ id: 'f', review: [0, NOW + 900 * DAY, NOW + 900 * DAY, 0, 0] }] });
  ok(r.marks.f.review[1] <= NOW + 10 * MIN, '앞서 가는 시계의 때는 지금으로 당긴다');

  section('기록 초기화');
  r = student();
  const R = NOW - HOUR;
  c = sync(r, { since: 0, attempts: [att('a1', 'p', false, NOW - 2 * HOUR), att('a2', 'p', true, NOW - 30 * MIN)],
    marks: [{ id: 'p', review: [0, NOW - 2 * HOUR, NOW - 2 * HOUR, 0, 0], bm: [1, NOW - MIN] }],
    study: { spans: [[NOW - 3 * HOUR, NOW - 2 * HOUR, 'em1', 1], [NOW - 90 * MIN, NOW - 30 * MIN, 'em1', 1], [NOW - 5 * HOUR, NOW - 4 * HOUR, 'em1', 0], [NOW - 7 * HOUR, NOW - 6 * HOUR, '', 2]] } });
  const before = c;
  sync(r, { since: 0, reset: R });
  eq(r.attempts.map((x) => x.id), ['a2'], '초기화보다 나중에 다른 기기에서 푼 것은 남는다');
  eq([r.marks.p.review, r.marks.p.bm], [undefined, [1, NOW - MIN]], '초기화 전 오답 상태만 지운다');
  eq(r.spans.map((x) => [x[3], x[1] - x[0]]), [[2, HOUR], [0, HOUR], [1, 30 * MIN]], '푼 시간만 지우고 읽은 시간과 타이머는 남긴다');
  c = sync(r, { since: before.rev, era: before.era, attempts: [att('a1', 'p', false, NOW - 2 * HOUR), att('a0', 'p', false, NOW - 4 * HOUR)],
    marks: [{ id: 'p', review: [1, NOW - 2 * HOUR, NOW - 2 * HOUR, 0, 0] }], study: { spans: [[NOW - 3 * HOUR, NOW - 2 * HOUR, 'em1', 1]] } });
  ok(c.reset === R && r.attempts.length === 1 && !r.marks.p.review && r.spans.length === 3, '지운 것을 다른 기기가 다시 올려도 되살아나지 않는다', r);
  sync(r, { since: 0, reset: R - DAY });
  ok(r.reset === R, '더 이른 초기화는 무시');
  sync(r, { since: 0, reset: NOW + 99 * DAY });
  ok(r.reset === NOW && r.attempts.length === 0, '미래의 초기화는 지금으로');
  sync(r, { since: 0, attempts: [att('b1', 'p', true, NOW + DAY)] }, NOW + MIN);
  ok(r.attempts[0].at === NOW + MIN, '미래에 푼 것은 지금으로 당긴다');

  section('서버를 되돌렸을 때');
  c = sync(r, { since: 5000, era: r.era });
  ok(c.full === true && c.attempts.length === 1, '기기가 아는 번호가 더 크면 전부 다시');
  c = sync(r, { since: 1, era: 'other' });
  ok(c.full === true, '창고가 바뀌었으면 전부 다시');
}

// ───────── 진짜 서버 ─────────
let child = null, base = '';
async function start(env) {
  const port = await new Promise((resolve, reject) => {
    const s = net.createServer();
    s.on('error', reject);
    s.listen(0, '127.0.0.1', () => { const { port: p } = s.address(); s.close(() => resolve(p)); });
  });
  base = `http://127.0.0.1:${port}`;
  let log = '';
  child = spawn(process.execPath, [path.join(SERVER_DIR, 'server.js')], { env: { ...process.env, PORT: String(port), HOST: '127.0.0.1', ...env }, stdio: ['ignore', 'pipe', 'pipe'] });
  child.stdout.on('data', (d) => { log += d; });
  child.stderr.on('data', (d) => { log += d; });
  for (let i = 0; i < 100; i++) {
    try { if ((await fetch(base + '/healthz')).ok) return; } catch (_) { /* 아직 */ }
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error('서버가 켜지지 않았습니다\n' + log);
}
async function stop() {
  const c = child;
  child = null;
  if (c) await new Promise((resolve) => { c.on('exit', resolve); c.kill('SIGTERM'); setTimeout(resolve, 3000); });
}
async function call(method, p, body, token) {
  const res = await fetch(base + p, { method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body && JSON.stringify(body) });
  return { status: res.status, json: await res.json() };
}

async function http() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'solvit-records-test-'));
  const env = { CONTENT_DIR: path.join(tmp, 'content'), DATA_DIR: path.join(tmp, 'data'), SEED_DIR: path.join(SERVER_DIR, '..', 'assets', 'problems'), SEED_ACCOUNTS: '',
    TEACHER_SIGNUP_CODE: 'T-CODE', STUDENT_SIGNUP_CODES: 'T-HYU:hyu' };
  try {
    await start(env);
    section('진짜 서버');
    const join = async (id) => (await call('POST', '/api/auth/signup', { role: 'student', studentCode: 'T-HYU', loginId: id, password: 'stud-pass', name: '가', grade: '한양대' })).json.token;
    const A = await join('rec.one'), B = await join('rec.two');
    const post = (b, t = A) => call('POST', '/api/student/sync', b, t);
    const now = Date.now();
    let r = await post({ attempts: [att('o1', 'p1', false, now - HOUR, { v: undefined })], learner: { grade: '한양대' }, wrongNote: ['p1'] });
    eq(Object.keys(r.json), ['ok', 'stored', 'total', 'syncedAt'], '옛 앱에게는 예전 답 그대로');
    r = await call('GET', '/api/student/records', undefined, A);
    ok(r.json.attempts.length === 1 && r.json.wrongNote[0] === 'p1' && r.json.learner.grade === '한양대' && !('q' in r.json.attempts[0]), '옛 앱의 되살리기도 그대로', r.json);
    r = await post({ since: 0, attempts: [att('n1', 'p2', true, now - MIN)], marks: [{ id: 'p1', bm: [1, now] }], study: { since: now - DAY, spans: [[now - HOUR, now - MIN, 'em1', 1]] } });
    ok(r.json.changes.attempts.map((x) => x.id).join() === 'o1' && r.json.changes.era.length === 16, '새 앱은 다른 기기의 풀이를 함께 받는다', r.json);
    const { era, rev } = r.json.changes;
    r = await post({ since: 0 }, B);
    ok(!r.json.changes.attempts.length && !r.json.changes.marks.length && !r.json.changes.study.spans.length && r.json.changes.era !== era, '남의 계정 기록은 섞이지 않는다', r.json);
    ok((await call('POST', '/api/student/sync', { since: 0 })).status === 401, '로그인 없이는 401');
    ok((await post({ since: 0, marks: 'x' })).status === 400, '모양이 틀리면 400');
    await stop();
    await start(env);
    r = await post({ since: 0 });
    ok(r.json.changes.era === era && r.json.changes.rev === rev && r.json.changes.attempts.length === 2 && r.json.changes.study.spans.length === 1 && r.json.changes.marks[0].bm[0] === 1, '서버를 껐다 켜도 남는다', r.json);
    const file = path.join(env.DATA_DIR, 'study.json');
    const at = fs.statSync(file).mtimeMs;
    await post({ since: rev, era });
    ok(fs.statSync(file).mtimeMs === at, '받아 가기만 하면 파일을 다시 쓰지 않는다');
    await post({ since: rev, era, reset: Date.now() });
    r = await call('GET', '/api/student/records', undefined, A);
    ok(r.json.attempts.length === 0 && r.json.wrongNote.length === 0 && r.json.reset > 0, '초기화하면 새 기기에서도 되살아나지 않는다', r.json);
  } finally {
    await stop();
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

(async () => {
  unit();
  await http();
  console.log(`\n결과: ${passed}개 통과, ${failed}개 실패`);
  process.exit(failed ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
