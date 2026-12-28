#!/usr/bin/env node
'use strict';
/**
 * 버그·불편 신고 API 점검 — 권한, 두 번 접수 안 되기, 개수·크기 제한, 오류 묶기, 상태와 답장 (서버를 직접 띄워서 확인)
 *
 *   npm run test:feedback
 */

const fs = require('fs');
const os = require('os');
const net = require('net');
const path = require('path');
const { spawn } = require('child_process');
const { createFeedbackApi } = require('../feedback');

const SERVER_DIR = path.join(__dirname, '..');
const TC = 'test-teacher-code';
const KEY = 'test-admin-key-0001';
let passed = 0;
let failed = 0;
function ok(cond, label, extra) {
  if (cond) { passed++; console.log(`  ✔ ${label}`); } else { failed++; console.log(`  ✘ ${label}${extra !== undefined ? ' — ' + JSON.stringify(extra).slice(0, 400) : ''}`); }
}
const section = (t) => console.log(`\n■ ${t}`);
const freePort = () => new Promise((resolve, reject) => {
  const s = net.createServer();
  s.on('error', reject);
  s.listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => resolve(port)); });
});

let child = null;
let base = '';
let logBuf = '';
async function startServer(env) {
  const port = await freePort();
  base = `http://127.0.0.1:${port}`;
  child = spawn(process.execPath, [path.join(SERVER_DIR, 'server.js')], { env: { ...process.env, PORT: String(port), HOST: '127.0.0.1', ...env }, stdio: ['ignore', 'pipe', 'pipe'] });
  child.stdout.on('data', (d) => { logBuf += d; });
  child.stderr.on('data', (d) => { logBuf += d; });
  for (let i = 0; i < 100; i++) {
    try { if ((await fetch(base + '/healthz')).ok) return; } catch (_) { /* 아직 */ }
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error('서버가 켜지지 않았습니다\n' + logBuf);
}
async function stopServer() {
  const c = child;
  child = null;
  if (c) await new Promise((resolve) => { c.on('exit', resolve); c.kill('SIGTERM'); setTimeout(resolve, 3000); });
}
async function req(method, p, body, token, key) {
  const headers = { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(key ? { 'X-Admin-Key': key } : {}), ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}) };
  const res = await fetch(base + p, { method, headers, redirect: 'manual', body: body === undefined ? undefined : typeof body === 'string' ? body : JSON.stringify(body) });
  const buf = Buffer.from(await res.arrayBuffer());
  let json = null;
  try { json = JSON.parse(buf.toString('utf8')); } catch (_) { /* 글·그림 */ }
  return { status: res.status, json, buf, headers: res.headers };
}
const isKo = (r) => r.json && typeof r.json.error === 'string' && /[가-힣]/.test(r.json.error);
const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(400, 7)]);
const JPG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(200, 3)]);
const EVIL = '<img src=x onerror="window.__xss=1"><script>window.__xss=1</script>';
let seq = 0;
const cid = () => `r_test_${String(++seq).padStart(4, '0')}`;
const info = (x = {}) => ({ version: '0.1 (빌드 120)', build: 120, device: 'UP1A.231005.007.TEST', size: '369×905', where: '문제 풀기', problemId: 'calc-1', ...x });
const report = (x = {}) => ({ id: cid(), kind: 'broken', text: '지우개를 떼면 글씨가 써져요', info: info(), ...x });
const err = (x = {}) => ({ id: `e_test_${String(++seq).padStart(4, '0')}`, message: 'RangeError (length): Not in inclusive range 0..3: 7', stack: '#0 _SolveScreenState._next (package:study_app/screens/solve_screen.dart:410:12)\n#1 _InkState.up (package:study_app/ink/ink_canvas.dart:88:3)', where: '문제 풀기', version: '0.1 (빌드 120)', build: 120, n: 1, at: Date.now() - 5000, ...x });

async function main() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'solvit-feedback-test-'));
  const env = { CONTENT_DIR: path.join(tmp, 'content'), DATA_DIR: path.join(tmp, 'data'), ADMIN_KEY: KEY, SEED_DIR: path.join(SERVER_DIR, '..', 'assets', 'problems'), SEED_ACCOUNTS: '', TEACHER_SIGNUP_CODE: TC, STUDENT_SIGNUP_CODES: 'T-HYU:hyu', FEEDBACK_MAX_MB: '1' };
  await startServer(env);
  try {
    const join = async (loginId, name, extra) => (await req('POST', '/api/auth/signup', { loginId, password: 'pass-1234', name, ...extra })).json;
    const a = await join('fb.one', '시험하나', { role: 'student', studentCode: 'T-HYU', grade: '한양대' });
    const b = await join('fb.two', '시험둘', { role: 'student', studentCode: 'T-HYU', grade: '한양대' });
    const t = await join('fb.teach', '시험쌤', { role: 'teacher', teacherCode: TC });
    const [A, B, T] = [a.token, b.token, t.token];
    const send = (body, token = A) => req('POST', '/api/feedback', body, token);
    const mine = async (token = A) => (await req('GET', '/api/feedback', undefined, token)).json.reports;
    const admin = (q = '') => req('GET', `/api/admin/feedback${q}`, undefined, T, KEY);
    const file = path.join(env.DATA_DIR, 'feedback', 'feedback.json');

    section('권한');
    let r = await send(report(), '');
    ok(r.status === 401 && isKo(r), '로그인 없이 보내기 401');
    ok((await req('GET', '/api/feedback')).status === 401, '로그인 없이 내 신고 401');
    ok((await req('POST', '/api/feedback/errors', { errors: [err()] })).status === 401, '로그인 없이 오류 보내기 401');
    ok((await req('GET', '/api/admin/feedback', undefined, '', KEY)).status === 401, '관리자 키만으로는 401 (선생님 로그인도 있어야 한다)');
    ok((await req('GET', '/api/admin/feedback', undefined, A)).status === 403, '학생은 목록 403');
    ok((await req('GET', '/api/admin/feedback', undefined, A, KEY)).status === 403, '학생은 키가 있어도 403');
    ok((await req('GET', '/api/admin/feedback', undefined, T, 'wrong-key')).status === 401, '틀린 키 401');
    ok(!fs.existsSync(file), '거절한 것은 저장하지 않는다');

    section('보내기와 두 번 접수 막기');
    const first = report({ text: '  지우개를 떼면\r\n글씨가 써져요\u0000 ', photo: `data:image/png;base64,${PNG.toString('base64')}`, name: '몰래', phone: '010-0000-0000' });
    r = await send(first);
    ok(r.status === 200 && r.json.report.status === 'open' && r.json.report.id === first.id && r.json.report.photo === true, '신고가 접수된다', r.json);
    ok(r.json.report.text === '지우개를 떼면\n글씨가 써져요', '줄바꿈은 남기고 보이지 않는 글자는 뺀다', r.json.report.text);
    r = await send(first);
    ok(r.status === 200 && r.json.again === true && (await mine()).length === 1, '같은 신고를 다시 보내도 하나');
    const twin = report({ text: '동시에 두 번' });
    const two = await Promise.all([send(twin), send(twin), send(twin)]);
    ok(two.every((x) => x.status === 200) && (await mine()).filter((x) => x.id === twin.id).length === 1, '거의 동시에 세 번 보내도 하나');
    r = await send({ ...first, text: '다른 사람의 같은 번호' }, B);
    ok(r.status === 200 && !r.json.again && (await mine(B)).length === 1, '다른 사람이 같은 번호를 써도 섞이지 않는다');
    ok((await mine(B)).every((x) => x.text !== first.text.trim()), '남의 신고는 보이지 않는다');
    ok((await send(report(), T)).status === 200, '선생님도 보낼 수 있다');
    const raw = fs.readFileSync(file, 'utf8');
    ok(!/몰래|010-0000|시험하나|시험둘|fb\.one/.test(raw), '저장한 파일에 이름·아이디·정해지지 않은 칸이 없다');

    section('잘못된 것과 제한');
    for (const [label, body, status] of [
      ['종류가 없음', report({ kind: 'x' }), 400], ['글이 없음', report({ text: ' \n ' }), 400], ['글이 2001자', report({ text: '가'.repeat(2001) }), 400],
      ['번호가 이상함', report({ id: '../../x' }), 400], ['PNG 라고 적었지만 아님', report({ photo: `data:image/png;base64,${Buffer.from('<svg onload=alert(1)>').toString('base64')}` }), 400],
      ['사진이 글자가 아님', report({ photo: { a: 1 } }), 400], ['사진이 2.5MB 넘음', report({ photo: Buffer.concat([PNG, Buffer.alloc(2.6 * 1024 * 1024)]).toString('base64') }), 413],
      ['깨진 JSON', '{', 400], ['본문이 너무 큼', report({ text: 'a'.repeat(5 * 1024 * 1024) }), 413],
    ]) { r = await send(body); ok(r.status === status && isKo(r), `${label}: ${status}`, { status: r.status, j: r.json }); }
    ok((await send(report({ text: '가'.repeat(2000), info: 'x', errors: 'x' }), B)).status === 200, '2000자까지는 된다. 이상한 정보는 버린다');
    r = await send(report({ text: '사진이 커요', photo: Buffer.concat([JPG, Buffer.alloc(1.2 * 1024 * 1024)]).toString('base64') }), B);
    ok(r.status === 200 && r.json.photoDropped === true && r.json.report.photo === false, '사진 자리가 없으면 글만 받고 알린다', r.json);
    const C = (await join('fb.many', '많이', { role: 'student', studentCode: 'T-HYU', grade: '한양대' })).token;
    let last;
    for (let i = 0; i < 21; i++) last = await send(report({ text: `연달아 ${i}`, info: info({ where: '설정' }) }), C);
    ok(last.status === 429 && isKo(last) && (await mine(C)).length === 20, '한 시간에 20개까지');
    ok((await send(report({ text: '다른 사람은 된다' }), B)).status === 200, '남의 제한에 걸리지 않는다');

    section('오류 묶기');
    const e1 = err();
    const post = (errors, token = A) => req('POST', '/api/feedback/errors', { info: info(), errors }, token);
    r = await post([e1, err({ message: 'RangeError (length): Not in inclusive range 0..9: 12', stack: e1.stack.replace(':410:12', ':455:9'), version: '0.1 (빌드 121)', build: 121 })]);
    ok(r.status === 200 && r.json.stored === 2, '오류 기록을 받는다', r.json);
    await post([{ ...e1, n: 5 }]);
    await post([{ ...e1, n: 5 }]); // 답을 못 받아 다시 보낸 것
    await post([err({ n: 2 })], B);
    await post([err({ message: 'Null check operator used on a null value', stack: '#0 _HomeState.build (package:study_app/screens/home_shell.dart:9:1)', where: '홈' })], B);
    const groups = async (q = '') => (await req('GET', `/api/admin/feedback/errors${q}`, undefined, T, KEY)).json;
    let g = await groups();
    ok(g.total === 2, '숫자와 줄 번호만 다른 오류는 하나로 묶는다', g.errors);
    ok(g.errors[0].count === 8 && g.errors[0].people === 2, '횟수 8 (5+1+2), 사람 2. 다시 보낸 것은 세지 않는다', g.errors[0]);
    ok(g.errors[0].versions.length === 2 && g.errors[0].versions[0].count === 7 && g.errors[0].stack[0].includes(':455:9'), '버전마다 세고 가장 새 버전의 줄 번호를 보인다', g.errors[0]);
    ok(g.errors[0].first > 0 && g.errors[0].first <= g.errors[0].last, '처음과 마지막 시각');
    ok((await groups('?sort=new')).errors.length === 2 && (await groups('?where=%ED%99%88')).total === 1 && (await groups('?q=null%20check')).total === 1, '화면·글자로 거른다');
    r = await send(report({ text: '오류도 함께', errors: [{ ...e1, n: 6 }, err({ message: 'at a@b.com 010-1234-5678 x', stack: '' })] }));
    g = await groups();
    ok(r.status === 200 && g.errors[0].count === 9, '신고에 붙여 보낸 오류도 같은 묶음에 (늘어난 만큼만)', g.errors[0].count);
    ok(!/a@b\.com|1234-5678/.test(fs.readFileSync(file, 'utf8')), '오류 글에 섞인 메일·전화번호는 가린다');
    const key = g.errors[0].key;
    r = await req('POST', `/api/admin/feedback/errors/${key}`, { status: 'done' }, T, KEY);
    ok(r.status === 200 && r.json.error.status === 'done', '오류를 고쳤다고 표시');
    await post([err({ build: 121 })]);
    ok((await groups('?status=done')).total === 1, '고치기 전 버전에서 또 나면 그대로 둔다');
    await post([err({ build: 122, version: '0.1 (빌드 122)' })]);
    g = await groups();
    ok(g.errors[0].status === 'open' && g.errors[0].again === true, '고친 뒤 버전에서 또 나면 다시 연다');
    ok((await post([])).status === 200 && (await post('x')).status === 400 && (await post(Array.from({ length: 41 }, () => err()))).status === 400, '오류는 한 번에 40개까지');
    for (let i = 0; i < 31; i++) last = await post([err()], C);
    ok(last.status === 429, '오류 기록도 한 시간에 30번까지');
    ok((await req('POST', '/api/admin/feedback/errors/__proto__', { status: 'done' }, T, KEY)).status === 404, '없는 오류는 404');

    section('관리자: 목록과 거르기');
    r = await admin();
    const all = r.json.total;
    ok(r.status === 200 && all === (await mine()).length + (await mine(B)).length + 21, '모두 보인다', all);
    ok(r.json.reports[0].name && r.json.reports[0].info.where === '문제 풀기' && r.json.reports[0].errors.length === 2, '이름·화면·오류가 함께 보인다', r.json.reports[0]);
    ok((await admin('?where=%EC%84%A4%EC%A0%95')).json.total === 20 && (await admin('?kind=wish')).json.total === 0 && (await admin('?status=open&limit=5')).json.reports.length === 5, '상태·종류·화면으로 거른다');
    ok((await admin('?version=0.1%20(%EB%B9%8C%EB%93%9C%20120)')).json.total === all - 1 && (await admin('?version=9')).json.total === 0, '버전으로 거른다 (버전을 안 보낸 하나는 빠진다)');
    ok((await admin('?status=x')).status === 400, '없는 상태는 400');
    r = await admin('?sort=many&limit=20');
    ok(r.json.reports.every((x) => x.info.where === '설정') && r.json.counts.where[0].name === '설정' && r.json.counts.where[0].count === 20, '많이 나온 순: 같은 화면·종류가 많은 것부터');

    section('선생님 로그인만 (읽기 도구)');
    r = await req('GET', '/api/admin/feedback', undefined, T);
    ok(r.status === 200 && r.json.total === all && r.json.reports[0].text, '키 없이도 목록은 읽는다');
    ok(r.json.reports.every((x) => x.name === undefined && /^[0-9a-f]{6}$/.test(x.who)) && !/시험하나|시험둘|fb\.one/.test(JSON.stringify(r.json)), '보낸 사람 이름은 주지 않는다');
    ok((await req('GET', '/api/admin/feedback/errors', undefined, T)).status === 200, '오류 목록도 읽는다');
    const target = (await admin()).json.reports.find((x) => x.photo && x.text.startsWith('지우개'));
    ok((await req('GET', `/api/admin/feedback/${target.id}/photo`, undefined, T)).status === 401, '사진은 키가 있어야 한다');
    ok((await req('POST', `/api/admin/feedback/${target.id}`, { status: 'done' }, T)).status === 401 && (await req('DELETE', `/api/admin/feedback/${target.id}`, undefined, T)).status === 401, '바꾸기·지우기는 키가 있어야 한다');

    section('상태·답장·사진·지우기');
    r = await req('GET', `/api/admin/feedback/${target.id}/photo`, undefined, T, KEY);
    ok(r.status === 200 && r.buf.equals(PNG) && r.headers.get('content-type') === 'image/png' && r.headers.get('x-content-type-options') === 'nosniff', '사진이 그대로 나온다');
    r = await req('POST', `/api/admin/feedback/${target.id}`, { status: 'fixing', reply: '찾았어요.\n이번 주에 고칠게요.' }, T, KEY);
    ok(r.status === 200 && r.json.report.status === 'fixing' && r.json.report.replies.length === 1, '상태를 바꾸고 답장한다', r.json);
    let me = (await mine()).find((x) => x.id === first.id);
    ok(me.status === 'fixing' && me.replies[0].text === '찾았어요.\n이번 주에 고칠게요.' && me.updatedAt > me.at, '보낸 사람이 상태와 답장을 본다', me);
    ok((await req('POST', `/api/admin/feedback/${target.id}`, {}, T, KEY)).status === 400 && (await req('POST', `/api/admin/feedback/${target.id}`, { status: 'x' }, T, KEY)).status === 400
      && (await req('POST', `/api/admin/feedback/${target.id}`, { status: 'done', reply: '가'.repeat(2001) }, T, KEY)).status === 400, '빈 것·없는 상태·너무 긴 답장은 400');
    ok((await mine()).find((x) => x.id === first.id).status === 'fixing', '거절한 답장은 상태도 바꾸지 않는다');
    const photos = path.join(env.DATA_DIR, 'feedback', 'photos');
    ok(fs.readdirSync(photos).length === 2, '사진 파일은 받은 만큼만 있다', fs.readdirSync(photos));
    r = await req('DELETE', `/api/admin/feedback/${target.id}`, undefined, T, KEY);
    ok(r.status === 200 && !fs.existsSync(path.join(photos, `${target.id}.png`)) && !(await mine()).some((x) => x.id === first.id), '지우면 사진도 지운다');
    ok((await req('DELETE', `/api/admin/feedback/${target.id}`, undefined, T, KEY)).status === 404 && (await req('GET', '/api/admin/feedback/errors/x/y', undefined, T, KEY)).status === 404, '없는 신고·주소는 404');

    section('XSS');
    await send(report({ text: EVIL, info: info({ where: EVIL, version: EVIL, problemId: EVIL, device: EVIL }), errors: [err({ message: EVIL, where: EVIL })] }), B);
    r = await admin();
    ok(/^application\/json/.test(r.headers.get('content-type')) && r.json.reports[0].text === EVIL, '서버는 글을 바꾸지 않고 JSON 으로만 준다');
    const pub = path.join(SERVER_DIR, 'public', 'admin', 'feedback');
    const js = fs.readFileSync(path.join(pub, 'feedback.js'), 'utf8').replace(/\/\*[\s\S]*?\*\/|\/\/.*$/gm, '');
    ok(!/innerHTML|outerHTML|insertAdjacentHTML|document\.write|\beval\b|new Function/.test(js), '관리 화면은 글을 HTML 로 넣는 길을 쓰지 않는다');
    const page = await req('GET', '/admin/feedback/');
    ok(page.status === 200 && /script-src 'self'/.test(page.buf.toString()) && !/unsafe-inline/.test(page.buf.toString()) && !/<script>|\son\w+=/.test(page.buf.toString()), '관리 화면은 자기 스크립트만 돌린다 (CSP)');
    r = await req('GET', '/admin/feedback');
    ok(r.status === 301 && r.headers.get('location') === '/admin/feedback/', '/admin/feedback 은 화면으로 보낸다');

    section('껐다 켜기');
    const before = (await admin()).json;
    await stopServer();
    await startServer(env);
    const after = (await admin()).json;
    ok(after.total === before.total && JSON.stringify(after.reports) === JSON.stringify(before.reports), '다시 켜도 그대로');
    r = await send(twin);
    ok(r.json.again === true, '다시 켠 뒤에도 같은 신고는 한 번만');
  } finally { await stopServer(); }

  section('자리 비우기와 탈퇴');
  const dir = path.join(tmp, 'unit');
  const people = new Map([['u1', { id: 'u1', role: 'student', name: '하나' }], ['t1', { id: 't1', role: 'teacher', name: '쌤' }]]);
  const accounts = { isHere: () => true, auth: (q) => people.get(q.headers.authorization), need: () => {}, userById: (id) => people.get(id) || null };
  const api = createFeedbackApi({ dataDir: dir, accounts, checkKey: () => {}, log: () => {}, limits: { perUser: 3, perHour: 100, groups: 2 } });
  const call = (method, p, body, who = 'u1') => new Promise((resolve) => {
    const { Readable } = require('stream');
    const q = Object.assign(Readable.from(body ? [Buffer.from(JSON.stringify(body))] : []), { method, url: p, headers: { authorization: who, 'x-admin-key': 'k' } });
    api.handle(q, { writeHead(status) { this.status = status; return this; }, end(x) { resolve({ status: this.status, json: x ? JSON.parse(x) : null }); } }, new URL(p, 'http://x'));
  });
  const made = [];
  for (let i = 0; i < 3; i++) made.push((await call('POST', '/api/feedback', report({ text: `${i}`, photo: PNG.toString('base64'), errors: [err({ message: `오류 ${'가나다'[i]}` })] }))).json.report.id);
  ok((await call('POST', '/api/feedback', report())).status === 429, '답을 기다리는 신고가 한도만큼이면 더 받지 않는다');
  ok(Object.keys((await call('GET', '/api/admin/feedback/errors', null, 't1')).json.errors).length === 2, '서로 다른 오류도 한도까지만 (오래된 것부터 비운다)');
  const rows = (await call('GET', '/api/admin/feedback', null, 't1')).json.reports;
  await call('POST', `/api/admin/feedback/${rows[2].id}`, { status: 'done' }, 't1');
  ok((await call('POST', '/api/feedback', report({ text: '새것' }))).status === 200 && !(await call('GET', '/api/feedback')).json.reports.some((x) => x.id === made[0]), '고친 신고가 있으면 그것을 비우고 받는다');
  people.delete('u1');
  ok((await call('GET', '/api/admin/feedback', null, 't1')).json.reports.every((x) => x.name === '(탈퇴)'), '계정이 없어지면 이름도 보이지 않는다');
  ok(await api.removeUser('u1') === 3 && !fs.readFileSync(path.join(dir, 'feedback', 'feedback.json'), 'utf8').includes('u1') && fs.readdirSync(path.join(dir, 'feedback', 'photos')).length === 0, 'removeUser: 신고·사진·표시가 모두 없어진다');
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(`\n통과 ${passed}, 실패 ${failed}`);
  process.exit(failed ? 1 : 0);
}
main().catch(async (e) => { console.error(e); await stopServer(); process.exit(1); });
