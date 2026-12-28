#!/usr/bin/env node
'use strict';
/**
 * 필기 창고 API 점검 — 두 기기가 쓴 필기가 합쳐지는지, 지운 것이 되살아나지 않는지, 남의 필기를 못 보는지 (서버를 직접 띄워서 확인)
 *
 *   npm run test:notes
 */

const fs = require('fs');
const os = require('os');
const net = require('net');
const path = require('path');
const zlib = require('zlib');
const { spawn } = require('child_process');
const { createNotesApi } = require('../notes');

const SERVER_DIR = path.join(__dirname, '..');
const SEED_DIR = path.join(SERVER_DIR, '..', 'assets', 'problems');
const TC = 'test-teacher-code';
let passed = 0;
let failed = 0;
function ok(cond, label, extra) {
  if (cond) { passed++; console.log(`  ✔ ${label}`); }
  else { failed++; console.log(`  ✘ ${label}${extra !== undefined ? ' — ' + JSON.stringify(extra).slice(0, 400) : ''}`); }
}
function section(t) { console.log(`\n■ ${t}`); }

function freePort() {
  return new Promise((resolve, reject) => {
    const s = net.createServer();
    s.unref();
    s.on('error', reject);
    s.listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => resolve(port)); });
  });
}
let child = null;
let base = '';
let logBuf = '';
async function startServer(env) {
  const port = await freePort();
  base = `http://127.0.0.1:${port}`;
  child = spawn(process.execPath, [path.join(SERVER_DIR, 'server.js')], {
    env: Object.assign({}, process.env, { PORT: String(port), HOST: '127.0.0.1' }, env),
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  child.stdout.on('data', (d) => { logBuf += d; });
  child.stderr.on('data', (d) => { logBuf += d; });
  for (let i = 0; i < 100; i++) {
    try { const r = await fetch(base + '/healthz'); if (r.ok) return; } catch (_) { /* 아직 */ }
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error('서버가 켜지지 않았습니다\n' + logBuf);
}
async function stopServer() {
  if (!child) return;
  const c = child;
  child = null;
  await new Promise((resolve) => { c.on('exit', resolve); c.kill('SIGTERM'); setTimeout(resolve, 3000); });
}
async function req(method, p, body, token, headers = {}) {
  const h = Object.assign({}, headers);
  if (token) h.Authorization = `Bearer ${token}`;
  if (body !== undefined && !h['Content-Type']) h['Content-Type'] = 'application/json';
  const res = await fetch(base + p, { method, headers: h, body: body === undefined ? undefined : Buffer.isBuffer(body) ? body : JSON.stringify(body) });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch (_) { /* 글 */ }
  return { status: res.status, json, text, headers: res.headers };
}
const list = (t, since = 0, q = '') => req('GET', `/api/notes?since=${since}${q}`, undefined, t);
const sync = (t, papers, extra = {}) => req('POST', '/api/notes/sync', Object.assign({ papers }, extra), t);
const isKo = (r) => r.json && typeof r.json.error === 'string' && /[가-힣]/.test(r.json.error);

const stroke = (id, x = 10) => ({ id, tool: 'pen', color: '#1B2A4A', alpha: 255, width: 3.2, startedAt: 1, points: [[x, 10, 0.5, 0], [x + 20, 12.5, 0.6, 8]] });
const live = (id, x, c = 1, n = 1) => ({ id, c, n, s: stroke(id, x) });
const gone = (id, c = 2) => ({ id, c });
const ids = (p) => p.entries.filter((e) => e.c % 2 === 1).map((e) => e.id).sort().join(',');
const dead = (p) => p.entries.filter((e) => e.c % 2 === 0).map((e) => e.id).sort().join(',');

async function main() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'solvit-notes-test-'));
  const env = { CONTENT_DIR: path.join(tmp, 'content'), DATA_DIR: path.join(tmp, 'data'), ADMIN_KEY: 'k-1234', SEED_DIR, TEACHER_SIGNUP_CODE: TC, STUDENT_SIGNUP_CODES: 'T-HYU:hyu', CLOSED_COHORTS: '', NOTES_USER_MAX_MB: '1' };
  await startServer(env);

  section('계정 준비');
  const join = async (loginId, extra) => (await req('POST', '/api/auth/signup', Object.assign({ loginId, password: 'pass-1234', name: '시험' }, extra))).json;
  const a = await join('note.one', { role: 'student', studentCode: 'T-HYU', grade: '한양대' });
  const b = await join('note.two', { role: 'student', studentCode: 'T-HYU', grade: '한양대' });
  const t = await join('note.teach', { role: 'teacher', teacherCode: TC });
  const A = a.token, B = b.token, T = t.token;
  ok(A && B && T, '학생 둘과 선생님 하나');
  await req('POST', '/api/student/teachers', { code: t.inviteCode }, A);
  const dirA = path.join(env.DATA_DIR, 'notes', a.user.id);

  section('로그인과 모양');
  let r = await list('');
  ok(r.status === 401 && isKo(r), '로그인 없이 목록 401');
  r = await sync('', []);
  ok(r.status === 401, '로그인 없이 저장 401');
  r = await list(A);
  ok(r.status === 200 && r.json.papers.length === 0 && r.json.rev === 0 && r.json.era, '처음에는 비어 있다', r.json);
  r = await req('POST', '/api/notes/sync', Buffer.from('{'), A);
  ok(r.status === 400 && isKo(r), '깨진 JSON 은 400');
  r = await sync(A, 'x');
  ok(r.status === 400, 'papers 가 배열이 아니면 400');
  r = await sync(A, Array.from({ length: 41 }, (_, i) => ({ key: `c/${i}` })));
  ok(r.status === 400, '한 번에 41장은 400');
  for (const key of ['../../accounts', 'c/../x', 'c/a/b', 'c/', 'c/..', 'x/abc', 'c\\..\\x', 'c/a\u0000', 'c/' + 'a'.repeat(500), '__proto__', 7]) {
    r = await sync(A, [{ key, entries: [live('s1')] }]);
    ok(r.status === 200 && r.json.papers[0].error === 'bad', `나쁜 종이 이름은 거절: ${JSON.stringify(key).slice(0, 24)}`, r.json);
  }
  ok(!fs.existsSync(path.join(env.DATA_DIR, 'accounts')) && fs.readdirSync(env.DATA_DIR).every((x) => !/\.gz$/.test(x)), '사용자 폴더 밖에는 아무것도 안 생긴다');
  for (const [label, e] of [
    ['획 내용 없음', { id: 's', c: 1, n: 1 }], ['점이 글자', { id: 's', c: 1, n: 1, s: { ...stroke('s'), points: [['a', 1]] } }],
    ['색이 이상함', { id: 's', c: 1, n: 1, s: { ...stroke('s'), color: 'red' } }], ['id 없음', { c: 1, n: 1, s: stroke('s') }], ['c 가 0', { ...live('s'), c: 0 }],
  ]) {
    r = await sync(A, [{ key: 'c/bad', entries: [e] }, { key: 'c/none' }]);
    ok(r.json.papers[0].error === 'bad' && r.json.papers[1].rev === 0, `잘못된 획은 그 종이만 거절: ${label}`, r.json);
  }

  section('쓰고 받기');
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 0, meta: { pageHeight: 1414 }, entries: [live('s1'), live('s2', 50)] }]);
  const p1 = r.json.papers[0];
  ok(p1.rev === 1 && p1.entries.length === 0, '보낸 것은 되돌려 받지 않는다', p1);
  r = await list(A);
  const era = r.json.era;
  ok(r.json.papers.length === 1 && r.json.papers[0].key === 'c/ch1%40p3' && r.json.papers[0].strokes === 2 && r.json.next === 1, '목록에 보인다', r.json);
  r = await list(A, 1);
  ok(r.json.papers.length === 0, '그 번호 뒤로는 바뀐 것이 없다');
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 0 }]);
  ok(ids(r.json.papers[0]) === 's1,s2' && r.json.papers[0].meta.pageHeight === 1414, '다른 기기가 받는다', r.json);
  ok(JSON.stringify(r.json.papers[0].entries[0].s) === JSON.stringify(stroke('s1')), '획이 그대로다', r.json.papers[0].entries[0]);
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 1, entries: [live('s1'), live('s2', 50)] }]);
  ok(r.json.papers[0].rev === 1 && r.json.rev === 1, '같은 것을 또 보내도 번호가 안 오른다', r.json);

  section('펜 종류');
  const penned = (id, pen) => ({ ...live(id), s: { ...stroke(id), pen } });
  const P = (await join('note.pens', { role: 'student', studentCode: 'T-HYU', grade: '한양대' })).token;
  await sync(P, [{ key: 'c/pens', entries: [...['fountain', 'ballpoint', 'pencil', 'brush', 'felt'].map((p) => penned(`k-${p}`, p)), penned('bad1', 'crayon'), penned('bad2', { a: 1 }), penned('bad3', 'constructor'), live('old')] }]);
  r = await sync(P, [{ key: 'c/pens', since: 0 }]);
  const pens = Object.fromEntries(r.json.papers[0].entries.map((e) => [e.id, e.s]));
  ok(['fountain', 'ballpoint', 'pencil', 'brush', 'felt'].every((p) => pens[`k-${p}`].pen === p), '다섯 펜은 그대로 남는다', r.json.papers[0]);
  ok(['bad1', 'bad2', 'bad3'].every((k) => pens[k] && !('pen' in pens[k])), '모르는 펜 이름은 빼고 획은 받는다');
  ok(JSON.stringify(pens.old) === JSON.stringify(stroke('old')), '예전 앱이 보낸 획(펜 없음)은 그대로다');

  section('두 기기가 함께');
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 1, entries: [live('a1')] }]);
  ok(r.json.papers[0].rev === 2, '기기 1 이 a1 을 쓴다');
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 1, entries: [live('b1'), gone('s1')] }]);
  ok(r.json.papers[0].rev === 3 && ids(r.json.papers[0]) === 'a1' && dead(r.json.papers[0]) === '', '기기 2 는 보내면서 a1 을 함께 받는다', r.json.papers[0]);
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 2 }]);
  ok(ids(r.json.papers[0]) === 'b1' && dead(r.json.papers[0]) === 's1', '기기 1 은 b1 과 지운 s1 만 받는다', r.json.papers[0]);
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 1, entries: [live('s1')] }]);
  ok(dead(r.json.papers[0]).includes('s1') && r.json.rev === 3, '예전 획을 다시 보내도 되살아나지 않는다', r.json);
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 3, entries: [live('s1', 99, 1, 5)] }]);
  ok(dead(r.json.papers[0]) === 's1', '지운 사이에 옮긴 획도 지워진 채로 둔다', r.json);
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 3, entries: [live('s1', 10, 3)] }]);
  ok(r.json.papers[0].rev === 4, '되돌리기(c=3)로 살린 것은 살아난다');
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 4, entries: [live('s2', 70, 1, 2)] }]);
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 4, entries: [live('s2', 80, 1, 2)] }]);
  ok(r.json.papers[0].entries.length === 1 && r.json.papers[0].entries[0].s.points[0][0] === 70, '같은 획을 서로 다르게 옮기면 먼저 온 쪽으로 맞춘다', r.json);
  {
    const many = await Promise.all(Array.from({ length: 20 }, (_, i) => sync(A, [{ key: 'd/same', since: 0, entries: [live(`m${i}`)] }])));
    ok(many.every((x) => x.status === 200), '스무 요청이 한꺼번에 와도 받는다');
    r = await sync(A, [{ key: 'd/same', since: 0 }]);
    ok(r.json.papers[0].entries.length === 20, '하나도 안 잃는다', r.json.papers[0].entries.length);
  }

  section('종이 정보 합치기');
  await sync(A, [{ key: 'd/m', since: 0, meta: { pageHeight: 900, sheet: 2 }, entries: [live('x')] }]);
  r = await sync(A, [{ key: 'd/m', since: 0, meta: { pageHeight: 1500, sheet: 0, notAnswer: ['y'] }, entries: [live('y')] }]);
  ok(JSON.stringify(r.json.papers[0].meta) === JSON.stringify({ pageHeight: 1500, sheet: 0, notAnswer: ['y'] }), '긴 종이·예전 배치를 남긴다', r.json);
  await sync(A, [{ key: 'd/m', since: 0, entries: [gone('x'), gone('y')] }]);
  r = await sync(A, [{ key: 'd/m', since: 0, meta: { pageHeight: 800, sheet: 2 }, entries: [live('z')] }]);
  ok(r.json.papers[0].meta.sheet === 2 && r.json.papers[0].meta.pageHeight === 800, '다 지운 종이는 새 배치로 다시 시작한다', r.json);

  section('남의 필기');
  r = await list(B);
  ok(r.json.papers.length === 0, '다른 학생에게는 목록이 비어 있다');
  r = await sync(B, [{ key: 'c/ch1%40p3', since: 0 }]);
  ok(r.json.papers[0].rev === 0 && r.json.papers[0].entries.length === 0, '같은 열쇠로 물어도 남의 필기는 없다');
  r = await sync(B, [{ key: 'c/ch1%40p3', since: 0, entries: [live('bbb')] }]);
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 0 }]);
  ok(!ids(r.json.papers[0]).includes('bbb'), '남이 같은 쪽에 써도 섞이지 않는다');
  r = await list(T);
  ok(r.status === 200 && r.json.papers.length === 0, '연결된 선생님에게도 안 보인다');
  r = await sync(T, [{ key: 'c/ch1%40p3', since: 0, entries: [live('t1')] }]);
  ok(r.json.papers[0].rev === 1, '선생님도 자기 필기는 저장한다');

  section('압축과 크기 제한');
  r = await req('POST', '/api/notes/sync', zlib.gzipSync(JSON.stringify({ papers: [{ key: 'c/gz', entries: [live('g1')] }] })), A, { 'Content-Encoding': 'gzip' });
  ok(r.status === 200 && r.json.papers[0].rev > 0, 'gzip 본문을 받는다', r.json);
  r = await req('POST', '/api/notes/sync', zlib.gzipSync(Buffer.alloc(40 * 1024 * 1024, 32)), A, { 'Content-Encoding': 'gzip' });
  ok(r.status === 413 && isKo(r), '풀면 40MB 가 되는 본문은 413', r.status);
  r = await req('POST', '/api/notes/sync', Buffer.from('nope'), A, { 'Content-Encoding': 'gzip' });
  ok(r.status === 400, '깨진 압축은 400');
  {
    const big = (id, seed) => ({ id, c: 1, n: 1, s: { ...stroke(id), points: Array.from({ length: 50000 }, (_, i) => [(i * seed * 7919) % 9973 / 10, (i * seed * 104729) % 9967 / 10, 0.5, i]) } });
    let full = null;
    for (let i = 1; i <= 8 && !full; i++) {
      r = await sync(A, [{ key: `c/big${i}`, entries: [big(`b${i}`, i)] }, { key: 'c/small', entries: [live(`k${i}`)] }]);
      if (r.json.papers[0].error) full = r.json;
    }
    ok(full && full.papers[0].error === 'full' && /[가-힣]/.test(full.papers[0].message), '한 사람 저장 공간(시험에서는 1MB)이 차면 거절한다', full);
    const used = fs.readdirSync(dirA).filter((x) => /\.gz$/.test(x)).reduce((n, x) => n + fs.statSync(path.join(dirA, x)).size, 0);
    ok(used <= 1024 * 1024 * 1.01, '파일도 한도를 넘지 않는다', used);
    r = await sync(A, [{ key: 'c/big1', since: 0, entries: [gone('b1')] }]);
    ok(!r.json.papers[0].error, '가득 차도 지우는 것은 된다', r.json.papers[0].error);
  }

  section('목록 나눠 받기');
  r = await list(A);
  const total = r.json.papers.length;
  let seen = 0, cur = 0, rounds = 0;
  do { r = await list(A, cur, '&limit=2'); seen += r.json.papers.length; cur = r.json.next; rounds++; } while (r.json.more);
  ok(seen === total && rounds >= total / 2, '두 장씩 끊어 받아도 빠짐이 없다', { seen, total, rounds });

  section('다시 켜도 · 파일이 깨져도');
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 0 }]);
  const before = JSON.stringify(r.json.papers[0]);
  const rev = r.json.rev;
  await stopServer();
  await startServer(env);
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 0 }], { era });
  ok(JSON.stringify(r.json.papers[0]) === before && r.json.rev === rev, '껐다 켜도 그대로다');
  ok(!fs.readdirSync(dirA).some((x) => /\.tmp$/.test(x)), '임시 파일이 남지 않는다');
  await stopServer();
  fs.writeFileSync(path.join(dirA, 'index.json'), '{"broken');
  await startServer(env);
  r = await list(A);
  ok(r.json.papers.length === total && r.json.era !== era && r.json.rev >= rev, '목록이 깨지면 종이에서 다시 만든다', { n: r.json.papers.length, total });
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 0 }], { era });
  ok(r.status === 409, '예전 era 를 들고 오면 409 (기기가 처음부터 다시 맞춘다)');
  const file = path.join(dirA, `${require('crypto').createHash('sha256').update('c/ch1%40p3').digest('hex')}.gz`);
  fs.writeFileSync(file, 'broken');
  r = await sync(A, [{ key: 'c/ch1%40p3', since: 2, entries: [live('re1')] }]);
  ok(r.status === 200 && r.json.papers[0].reset === true && r.json.papers[0].rev > rev, '종이가 깨지면 기기에게 다시 보내 달라고 한다', r.json);
  ok(fs.readdirSync(dirA).some((x) => x.includes('.broken-')), '깨진 파일은 지우지 않고 따로 둔다');
  await stopServer();

  section('지움 표시 정리 · 목록 요청의 비용');
  {
    const dataDir = path.join(tmp, 'unit');
    const http = require('http');
    const api = createNotesApi({ dataDir, accounts: { auth: () => ({ id: 'u_unit' }), isHere: () => true }, log: () => {}, limits: { gone: 3, cachedUsers: 1 } });
    const srv = http.createServer((q, s) => api.handle(q, s, new URL(q.url, 'http://x')));
    await new Promise((res) => srv.listen(0, '127.0.0.1', res));
    base = `http://127.0.0.1:${srv.address().port}`;
    const names = ['p', 'q', 'r', 's', 't', 'keep'];
    await sync('x', [{ key: 'c/t', entries: names.map((x) => live(x)) }]);
    for (const x of names.slice(0, 5)) await sync('x', [{ key: 'c/t', since: 1, entries: [gone(x)] }]);
    r = await sync('x', [{ key: 'c/t', since: 1 }]);
    ok(r.json.papers[0].full === true && ids(r.json.papers[0]) === 'keep', '지움 표시를 버린 뒤 늦게 온 기기에게는 전부를 준다', r.json);
    r = await sync('x', [{ key: 'c/t', since: 5 }]);
    ok(!r.json.papers[0].full && dead(r.json.papers[0]) === 't', '최근까지 맞춘 기기는 바뀐 것만', r.json);
    // 목록은 종이 파일을 읽지 않는다: 종이 파일을 모두 망가뜨려도 목록은 나온다
    const dir = path.join(dataDir, 'notes', 'u_unit');
    for (const x of fs.readdirSync(dir)) if (/\.gz$/.test(x)) fs.writeFileSync(path.join(dir, x), 'x');
    const again = createNotesApi({ dataDir, accounts: { auth: () => ({ id: 'u_unit' }), isHere: () => true }, log: () => {} });
    const srv2 = http.createServer((q, s) => again.handle(q, s, new URL(q.url, 'http://x')));
    await new Promise((res) => srv2.listen(0, '127.0.0.1', res));
    base = `http://127.0.0.1:${srv2.address().port}`;
    r = await list('x');
    ok(r.json.papers.length === 1 && !fs.readdirSync(dir).some((x) => x.includes('.broken-')), '목록 요청은 종이 파일을 열지 않는다', r.json);
    srv.close(); srv2.close();
  }

  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(`\n${failed === 0 ? '✔ 모두 통과' : '✘ 실패 있음'} — 성공 ${passed}, 실패 ${failed}\n`);
  process.exit(failed === 0 ? 0 : 1);
}

main().catch(async (e) => {
  console.error(e);
  console.error(logBuf.slice(-3000));
  await stopServer();
  process.exit(1);
});
