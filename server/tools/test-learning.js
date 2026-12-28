#!/usr/bin/env node
'use strict';
/**
 * "AI 학습에 활용" 점검 — 동의 없으면 거절, 거두면 삭제, 개수·크기 제한, 내보내기에 식별 정보 없음 (임시 폴더와 빈 포트로 서버를 직접 띄운다)
 *
 *   npm run test:learning
 */

const fs = require('fs');
const os = require('os');
const net = require('net');
const path = require('path');
const { spawn, spawnSync } = require('child_process');
const { createLearningApi } = require('../learning');

const SERVER_DIR = path.join(__dirname, '..');
const TC = 'test-teacher-code';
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
async function req(method, p, body, token) {
  const headers = { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}) };
  const res = await fetch(base + p, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  let json = null;
  try { json = await res.json(); } catch (_) { /* 글 */ }
  return { status: res.status, json };
}
const isKo = (r) => r.json && typeof r.json.error === 'string' && /[가-힣]/.test(r.json.error);
let seq = 0;
const newId = () => `t_test_${String(++seq).padStart(4, '0')}`;
const stroke = (n = 5) => ({ at: 0, points: Array.from({ length: n }, (_, i) => [10 + i, 20 + i, 0.5, i * 8]) });
const item = (x = {}) => ({ id: newId(), at: Date.now(), pid: 'em1-ode-005', sub: 'em1', unit: '1계 미분방정식', topic: '변수분리', mode: 'practice', box: [211.8, 66.8],
  strokes: [stroke(), stroke(3)], cands: ['3/8', '8/3'], answer: '8/3', how: 'picked', ok: true, build: 142, ...x });
const attempt = (x = {}) => ({ id: newId(), pid: 'em1-ode-005', base: 'em1-ode-005', sub: 'em1', unit: '1계 미분방정식', topic: '변수분리', ans: '8/3', exp: '8/3', ok: true, ms: 41000, at: Date.now(), mode: 'practice', ...x });

async function main() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'solvit-learning-test-'));
  const data = path.join(tmp, 'data');
  const env = { DATA_DIR: data, CONTENT_DIR: path.join(tmp, 'content'), SEED_ACCOUNTS: '', STUDENT_SIGNUP_CODES: 'T-UNIV:univ', TEACHER_SIGNUP_CODE: TC, ADMIN_KEY: 'test-admin-key-0001' };
  const boxFile = (id) => path.join(data, 'learning', `${id}.jsonl`);
  const lines = (id) => (fs.existsSync(boxFile(id)) ? fs.readFileSync(boxFile(id), 'utf8').trim().split('\n').map((l) => JSON.parse(l)) : []);
  const join = (loginId, name, more = {}) => req('POST', '/api/auth/signup', { role: 'student', loginId, password: 'secret12', name, grades: ['한양대'], studentCode: 'T-UNIV', ...more });
  const send = (token, items) => req('POST', '/api/learning', { items }, token);
  try {
    await startServer(env);

    section('동의');
    let r = await join('nochoice1', '김무동');
    const no = { t: r.json.token, id: r.json.user.id };
    ok(r.status === 200 && r.json.learning.on === false && r.json.learning.version === 0, '고르지 않아도 가입되고, 꺼져 있다', r.json);
    r = await join('unchecked', '이꺼짐', { learning: { on: false, version: 1 } });
    ok(r.status === 200 && r.json.learning.on === false, '켜지 않은 것을 켠 것으로 읽지 않는다');
    r = await join('noversion', '박판번', { learning: { on: true } });
    ok(r.status === 400 && isKo(r), '어떤 문구에 동의했는지 모르면 받지 않는다');
    const before = Date.now();
    r = await join('yeschoice', '최동의', { learning: { on: true, version: 1 }, school: '비밀고등학교' });
    const yes = { t: r.json.token, id: r.json.user.id };
    ok(r.json.learning.on === true && r.json.learning.version === 1 && r.json.learning.at >= before, '켜고 가입하면 문구 판과 때가 남는다', r.json.learning);
    r = await req('POST', '/api/auth/signup', { role: 'teacher', loginId: 'teacher01', password: 'secret12', name: '정선생', teacherCode: TC, learning: { on: true, version: 1 } });
    const teacher = { t: r.json.token, id: r.json.user.id, invite: r.json.inviteCode };
    ok(r.status === 200 && !('learning' in r.json), '선생님에게는 없는 항목');
    r = await req('POST', '/api/me/learning', { on: true, version: 1 }, teacher.t);
    ok(r.status === 403, '선생님은 켤 수 없다');
    ok((await req('POST', '/api/me/learning', { on: 'yes', version: 1 }, no.t)).status === 400 && (await req('POST', '/api/me/learning', { on: true }, no.t)).status === 400, '모양이 잘못되면 400');
    ok((await req('POST', '/api/me/learning', { on: true, version: 1 })).status === 401, '로그인이 필요하다');
    await req('POST', '/api/student/teachers', { code: teacher.invite }, yes.t);
    r = await req('GET', '/api/teacher/students', undefined, teacher.t);
    ok(r.json.students.length === 1 && !JSON.stringify(r.json).includes('learning'), '동의했는지는 선생님에게 보이지 않는다');

    section('받기');
    ok((await send(undefined, [item()])).status === 401, '로그인하지 않으면 401');
    r = await send(no.t, [item()]);
    ok(r.status === 403 && r.json.code === 'consent_off' && isKo(r) && !fs.existsSync(boxFile(no.id)), '동의하지 않은 학생 것은 403 이고 남지 않는다', r.json);
    ok((await send(teacher.t, [item()])).status === 403, '선생님 것은 받지 않는다');
    const one = item({ name: '최동의', expected: '8/3', cands: ['3/8', '8/3', 7] });
    r = await send(yes.t, [one, one, item({ how: 'kept', answer: '3/8', ok: false })]);
    ok(r.status === 200 && r.json.stored === 2 && lines(yes.id).length === 2, '같은 id 는 한 번만', r.json);
    r = await send(yes.t, [one]);
    ok(r.status === 200 && r.json.stored === 0 && lines(yes.id).length === 2, '다시 보내도 늘지 않는다');
    const kept = lines(yes.id)[0];
    ok(Object.keys(kept).sort().join() === 'answer,at,box,build,cands,how,id,mode,ok,pid,strokes,sub,topic,unit' && kept.cands.length === 2, '아는 칸만 남긴다', Object.keys(kept));
    ok(JSON.stringify(kept.strokes[0].points[1]) === '[11,21,0.5,8]' && kept.box[0] === 211.8, '획의 자리·필압·시간과 칸 크기');
    r = await send(yes.t, [null, item({ how: 'guess' }), item({ strokes: [] }), item({ box: [0, 10] }), item({ strokes: [{ points: [['x', 1, 1, 1]] }] }), item({ id: '../../x' }), item({ answer: '' }), item({ ok: 1 }),
      item({ strokes: Array.from({ length: 61 }, () => stroke(1)) }), item({ strokes: [stroke(6001)] })]);
    ok(r.status === 200 && r.json.stored === 0, '모양이 잘못된 것은 조용히 버린다', r.json);
    ok((await send(yes.t, Array.from({ length: 21 }, () => item()))).status === 400 && (await req('POST', '/api/learning', {}, yes.t)).status === 400, '한 번에 20개까지');
    r = await send(yes.t, [item({ at: Date.now() - 86400000 })]);
    ok(r.json.stored === 0, '동의하기 전에 쓴 것은 받지 않는다');
    ok((await req('GET', '/api/learning', undefined, yes.t)).status === 404 && (await req('GET', `/learning/${yes.id}.jsonl`)).status === 404, '내려받는 주소가 없다');

    section('내보내기');
    const link = attempt();
    await req('POST', '/api/me/learning', { on: true, version: 1 }, no.t);
    await send(no.t, [item({ answer: '7', how: 'typed', ok: false })]);
    await req('POST', '/api/me/learning', { on: false }, no.t);
    await req('POST', '/api/student/sync', { attempts: [attempt()] }, no.t);
    await req('POST', '/api/student/sync', { attempts: [link, attempt({ ok: false, topic: '완전미분' }), attempt({ at: Date.now() - 5 * 86400000 }), attempt({ sub: 'custom', pid: 'my-1', unit: '최동의가 만든 문제' })] }, yes.t);
    await send(yes.t, [item({ id: link.id, how: 'typed', answer: '5/3', ok: false }), item({ sub: 'custom', pid: 'my-1', unit: '최동의가 만든 문제' })]);
    const run = (...args) => spawnSync(process.execPath, [path.join(__dirname, 'export-learning.js'), ...args], { encoding: 'utf8' });
    const out1 = path.join(tmp, 'a.jsonl'), out2 = path.join(tmp, 'b.jsonl');
    const ran = run('--data', data, '--out', out1);
    run('--data', data, '--out', out2);
    const text = fs.readFileSync(out1, 'utf8');
    const rows = text.trim().split('\n').map((l) => JSON.parse(l));
    const ink = rows.filter((x) => x.kind === 'answer'), solved = rows.filter((x) => x.kind === 'attempt');
    ok(ran.status === 0 && ink.length === 3 && solved.length === 2, '켜 둔 사람의, 켠 뒤의 손글씨와 풀이만 (직접 만든 문제는 빼고)', { ink: ink.length, solved: solved.length, err: ran.stderr });
    const accounts = JSON.parse(fs.readFileSync(path.join(data, 'accounts.json'), 'utf8')).users;
    const secrets = accounts.flatMap((u) => [u.id, u.loginId, u.name, u.communityKey, u.salt, u.school]).filter(Boolean).concat(link.id, one.id, 'T-UNIV', '한양대');
    ok(secrets.every((x) => !text.includes(x)), '이름·아이디·계정 id·학교·풀이 id 가 없다', secrets.filter((x) => text.includes(x)));
    ok(!/\d{13}/.test(text) && !/@/.test(text), '시각과 메일도 없다');
    ok(new Set(rows.map((x) => x.who)).size === 1 && ink.some((x) => solved.some((s) => s.n === x.n)), '같은 사람은 한 번호로 묶이고, 손글씨와 그 풀이가 이어진다');
    ok(solved.every((x) => !('ans' in x) && !('exp' in x) && x.ms === 41000 && x.sub && x.topic), '풀이는 과목·유형·맞음·시간만', solved[0]);
    ok(JSON.parse(fs.readFileSync(out2, 'utf8').split('\n')[0]).who !== rows[0].who, '번호는 내보낼 때마다 새로');
    ok(run('--data', data, '--out', out1).status !== 0 && run('--data', data).status === 2 && run('--data', data, '--out', path.join(SERVER_DIR, 'public', 'x.jsonl')).status === 2 && !fs.existsSync(path.join(SERVER_DIR, 'public', 'x.jsonl')), '있는 파일은 덮지 않고, 웹에 열린 폴더에는 쓰지 않는다');

    section('거두기');
    ok(!fs.existsSync(boxFile(no.id)), '끄면 그 학생의 파일이 없어진다');
    ok(lines(yes.id).length > 0, '다른 학생 것은 그대로');
    ok((await send(no.t, [item()])).status === 403, '끈 뒤에는 다시 받지 않는다');
    const log = () => JSON.parse(fs.readFileSync(path.join(data, 'accounts.json'), 'utf8')).users.find((u) => u.id === no.id).learning;
    ok(log().on === false && log().log.map((x) => x.on).join() === 'true,false' && log().log.every((x) => x.version === 1 && x.at > 0), '켜고 끈 이력이 남는다', log());
    await req('POST', '/api/me/learning', { on: false }, no.t);
    ok(log().log.length === 2, '같은 것을 또 보내도 이력은 늘지 않는다');
    const second = (await req('POST', '/api/auth/login', { loginId: 'yeschoice', password: 'secret12' })).json;
    ok(second.learning.on === true, '다른 기기에서 로그인하면 켜져 있다');
    await req('POST', '/api/student/sync', { attempts: [], reset: Date.now(), since: 0 }, yes.t);
    ok(!fs.existsSync(boxFile(yes.id)) && (await req('GET', '/api/me', undefined, yes.t)).json.learning.on === true, '기록을 초기화하면 손글씨도 지워지고 동의는 그대로');
    // 파일을 지우지 못해 초기화 전 것이 남아 있어도 내보내지 않는다
    fs.mkdirSync(path.dirname(boxFile(yes.id)), { recursive: true });
    fs.writeFileSync(boxFile(yes.id), `${JSON.stringify({ id: 'left_over_1', at: Date.now() - 3600000, pid: 'p1', sub: 'calc', strokes: [], cands: [], answer: '1', how: 'kept', ok: true })}\n`);
    ok(require('./export-learning').collect(data).answers === 0, '동의 전·초기화 전 손글씨는 남아 있어도 내보내지 않는다');
    fs.unlinkSync(boxFile(yes.id));
    await send(yes.t, [item({ at: Date.now() + 1000 })]);
    // 보내기와 끄기가 엇갈려도 남지 않는다
    await Promise.all([...Array.from({ length: 12 }, () => send(yes.t, [item(), item()])), req('POST', '/api/me/learning', { on: false }, second.token), ...Array.from({ length: 6 }, () => send(yes.t, [item()]))]);
    ok(!fs.existsSync(boxFile(yes.id)), '보내는 도중에 꺼도 남는 것이 없다');
    ok((await req('GET', '/api/me', undefined, yes.t)).json.learning.on === false, '다른 기기에서 끈 것이 보인다');
    ok((await req('GET', '/healthz')).status === 200 && !/learning.*오류|API 오류/.test(logBuf), '서버는 멀쩡하다', logBuf.slice(-300));
    await stopServer();

    section('다시 켜기');
    fs.mkdirSync(path.join(data, 'learning'), { recursive: true });
    fs.writeFileSync(boxFile(yes.id), `${JSON.stringify(item())}\n`);
    fs.writeFileSync(boxFile('u_gone'), 'x\n');
    await startServer(env);
    ok(!fs.existsSync(boxFile(yes.id)) && !fs.existsSync(boxFile('u_gone')), '동의가 없거나 없는 계정의 것이 남아 있으면 지운다');
    await stopServer();
  } finally { await stopServer(); fs.rmSync(tmp, { recursive: true, force: true }); }

  section('제한');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'solvit-learning-limit-'));
  try {
    const agreed = { u1: { since: 1 }, u2: { since: 1 } };
    const accounts = { auth: (q) => ({ id: q.id, role: 'student' }), need: () => {}, learningOf: (id) => agreed[id] || null };
    const { Readable } = require('stream');
    const call = (api, id, items) => new Promise((resolve) => {
      const q = Object.assign(Readable.from([Buffer.from(JSON.stringify({ items }))]), { id, method: 'POST', headers: {} });
      const res = { writeHead(s) { this.status = s; return this; }, end(x) { resolve({ status: this.status, json: x ? JSON.parse(x) : null }); } };
      api.handle(q, res, new URL('http://x/api/learning'));
    });
    let api = createLearningApi({ dataDir: dir, accounts, log: () => {}, limits: { userItems: 3, postsPerHour: 3 } });
    let r = await call(api, 'u1', [item(), item(), item(), item(), item()]);
    ok(r.json.stored === 3 && r.json.full === true, '한 사람의 개수', r.json);
    await call(api, 'u1', []); await call(api, 'u1', []);
    r = await call(api, 'u1', []);
    ok(r.status === 429 && (await call(api, 'u2', [item()])).json.stored === 1, '횟수 제한은 사람마다', r);
    const file = path.join(dir, 'learning', 'u1.jsonl');
    const size = fs.statSync(file).size;
    api = createLearningApi({ dataDir: dir, accounts, log: () => {}, limits: { userBytes: size + 100 } });
    r = await call(api, 'u1', [item()]);
    ok(r.json.stored === 0 && r.json.full && fs.statSync(file).size === size, '한 사람의 크기 (다시 켜도 센다)', r.json);
    const all = size + fs.statSync(path.join(dir, 'learning', 'u2.jsonl')).size;
    api = createLearningApi({ dataDir: dir, accounts, log: () => {}, limits: { totalBytes: all + 100 } });
    ok((await call(api, 'u2', [item()])).json.full, '전체 크기');
    await api.removeUser('u1');
    ok((await call(api, 'u2', [item()])).json.stored === 1 && !fs.existsSync(file), '지우면 자리가 난다');
    ok(await api.removeUser('u1') === false, '없는 것을 지워도 괜찮다');
    fs.appendFileSync(path.join(dir, 'learning', 'u2.jsonl'), '{"id":"t_cut');
    api = createLearningApi({ dataDir: dir, accounts, log: () => {} });
    const next = item();
    await call(api, 'u2', [next]);
    ok(fs.readFileSync(path.join(dir, 'learning', 'u2.jsonl'), 'utf8').trim().split('\n').pop() === JSON.stringify({ ...JSON.parse(fs.readFileSync(path.join(dir, 'learning', 'u2.jsonl'), 'utf8').trim().split('\n').pop()), id: next.id }), '쓰다 끊긴 줄 다음에도 새 줄로 이어 쓴다');
    r = await call(api, '../x', [item()]);
    ok(r.status === 403 || r.status === 400, '이상한 계정 번호로 다른 곳에 쓰지 못한다');
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }

  console.log(`\n${failed ? '✘' : '✔'} 통과 ${passed} · 실패 ${failed}`);
  process.exit(failed ? 1 : 0);
}
main().catch((e) => { console.error(e); if (child) child.kill(); process.exit(1); });
