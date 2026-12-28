#!/usr/bin/env node
'use strict';
/**
 * 계정 삭제 점검: 모든 저장소에 자료를 남긴 학생이 계정을 지우면 저장 폴더 어디에도 흔적이 없어야 한다
 *
 *   npm run test:delete
 *
 * 처방침·약관 화면(/privacy …)도 여기서 함께 본다.
 */

const fs = require('fs');
const os = require('os');
const net = require('net');
const path = require('path');
const zlib = require('zlib');
const { spawn } = require('child_process');

const SERVER_DIR = path.join(__dirname, '..');
const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
let passed = 0, failed = 0, child = null, base = '', logBuf = '';
function ok(cond, label, extra) {
  if (cond) { passed++; console.log(`  ✔ ${label}`); } else { failed++; console.log(`  ✘ ${label}${extra !== undefined ? ' — ' + JSON.stringify(extra).slice(0, 500) : ''}`); }
}
const section = (t) => console.log(`\n■ ${t}`);
const freePort = () => new Promise((resolve) => { const s = net.createServer(); s.listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => resolve(port)); }); });
async function start(env) {
  const port = await freePort();
  base = `http://127.0.0.1:${port}`;
  child = spawn(process.execPath, [path.join(SERVER_DIR, 'server.js')], { env: { ...process.env, PORT: String(port), HOST: '127.0.0.1', ...env }, stdio: ['ignore', 'pipe', 'pipe'] });
  for (const s of [child.stdout, child.stderr]) s.on('data', (d) => { logBuf += d; });
  for (let i = 0; i < 100; i++) { try { if ((await fetch(`${base}/healthz`)).ok) return; } catch (_) { /* 아직 */ } await new Promise((r) => setTimeout(r, 100)); }
  throw new Error(`서버가 켜지지 않았습니다\n${logBuf}`);
}
async function stop() {
  const c = child;
  child = null;
  if (c) await new Promise((resolve) => { c.on('exit', resolve); c.kill('SIGTERM'); setTimeout(resolve, 3000); });
}
async function req(method, p, body, token) {
  const headers = { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body === undefined ? {} : { 'Content-Type': 'application/json' }) };
  const res = await fetch(base + p, { method, headers, body: body === undefined ? undefined : Buffer.isBuffer(body) ? body : JSON.stringify(body) });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch (_) { /* 화면 */ }
  return { status: res.status, json, text };
}
const get = (p, t) => req('GET', p, undefined, t);
const post = (p, b, t) => req('POST', p, b, t);

/** 저장 폴더에서 이 말들이 나오는 파일 (압축한 필기는 풀어서, 파일 이름도 본다). .bak 은 직전 저장본이라 빼고 센다 */
function traces(dir, words) {
  const out = [];
  for (const e of fs.readdirSync(dir, { recursive: true, withFileTypes: true })) {
    const file = path.join(e.parentPath || e.path, e.name);
    const rel = path.relative(dir, file);
    if (rel.endsWith('.bak')) continue;
    let text = rel;
    if (e.isFile()) { const b = fs.readFileSync(file); text += e.name.endsWith('.gz') ? zlib.gunzipSync(b) : b; }
    for (const w of words) if (text.includes(w)) out.push(`${rel} ← ${w}`);
  }
  return out;
}
const files = (dir) => (fs.existsSync(dir) ? fs.readdirSync(dir).length : 0);

async function main() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'pulinote-delete-test-'));
  const DATA_DIR = path.join(tmp, 'data');
  const env = { CONTENT_DIR: path.join(tmp, 'content'), DATA_DIR, ADMIN_KEY: 'k-1234', SEED_DIR: path.join(SERVER_DIR, '..', 'assets', 'problems'), SEED_ACCOUNTS: '', TEACHER_SIGNUP_CODE: 'tc-1', CLOSED_COHORTS: 'high,nsu' };
  await start(env);
  let r;

  section('추천코드 없이 가입');
  r = await post('/api/auth/signup', { role: 'student', loginId: 'leaver01', password: 'leave-pass', name: '떠나는이', grades: ['한양대', '취준'], agreed: 1, learning: { on: true, version: 1 } });
  ok(r.status === 200 && r.json.token, '학교만 고르면 가입된다', r.json);
  const S = { t: r.json.token, id: r.json.user.id, ck: r.json.communityKey };
  let users = JSON.parse(fs.readFileSync(path.join(DATA_DIR, 'accounts.json'), 'utf8')).users;
  ok(users.find((u) => u.id === S.id).agreed.version === 1 && users.find((u) => u.id === S.id).cohort === 'hyu', '동의한 약관의 판과 부류를 적어 둔다');
  r = await post('/api/auth/signup', { role: 'student', loginId: 'other001', password: 'other-pass', name: '남는이', grades: ['인하대'] });
  ok(r.status === 200, '다른 대학도', r.json);
  const O = { t: r.json.token, id: r.json.user.id, ck: r.json.communityKey };
  ok((await post('/api/auth/signup', { role: 'student', loginId: 'none0001', password: 'other-pass', name: '과정없음' })).status === 400, '학교나 과정을 안 고르면 400');
  ok((await post('/api/auth/signup', { role: 'student', loginId: 'high0001', password: 'other-pass', name: '고교', grades: ['고3'] })).status === 403, '지금 받지 않는 과정은 코드가 없어도 403');
  ok((await post('/api/auth/signup', { role: 'student', loginId: 'mix00001', password: 'other-pass', name: '섞음', grades: ['한양대', '고3'] })).status === 403, '섞어 골라도 403');
  ok((await post('/api/auth/signup', { role: 'student', studentCode: 'NOPE-1234', loginId: 'code0001', password: 'other-pass', name: '틀림', grades: ['한양대'] })).status === 403, '코드를 적었는데 틀리면 403');

  section('모든 곳에 자료 남기기');
  r = await post('/api/auth/signup', { role: 'teacher', loginId: 'teach001', password: 'teach-pass', name: '선생', teacherCode: 'tc-1' });
  const T = { t: r.json.token, id: r.json.user.id, code: r.json.inviteCode };
  await post('/api/student/teachers', { code: T.code }, S.t);
  await post('/api/student/teachers', { code: T.code }, O.t);
  const now = Date.now();
  const at = { id: 'att-leaver', pid: 'p-1', base: 'p-1', sub: 'p', unit: '단원', topic: '유형', ans: '1', exp: '1', ok: true, ms: 1000, at: now, mode: 'practice' };
  ok((await post('/api/student/sync', { attempts: [at] }, S.t)).status === 200, '풀이 기록');
  await post('/api/student/sync', { attempts: [{ ...at, id: 'att-other' }] }, O.t);
  const stroke = { id: 's1', c: 1, n: 1, s: { id: 's1', tool: 'pen', color: '#1B2A4A', alpha: 255, width: 3.2, startedAt: 1, points: [[10, 10, 0.5, 0], [30, 12.5, 0.6, 8]] } };
  ok((await post('/api/notes/sync', { papers: [{ key: 'c/leaver', since: 0, meta: { pageHeight: 1414 }, entries: [stroke] }] }, S.t)).status === 200 && files(path.join(DATA_DIR, 'notes', S.id)) > 0, '필기');
  r = await post('/api/learning', { items: [{ id: 'learn-item-1', at: Date.now(), pid: 'p-1', how: 'kept', answer: '3', read: '3', ok: true, box: [100, 50], strokes: [{ at: 0, points: [[1, 1, 0.5, 0], [2, 2, 0.5, 5]] }], cands: ['3'] }] }, S.t);
  ok(r.status === 200 && r.json.stored === 1, '학습에 활용하는 답칸 손글씨', r.json);
  r = await post('/api/questions', { teacherId: T.id, body: '질문이에요', image: PNG }, S.t);
  ok(r.status === 200 && files(path.join(DATA_DIR, 'question-images')) === 1, '1:1 질문과 그림', r.json);
  await post('/api/questions', { teacherId: T.id, body: '남는 질문' }, O.t);
  const postOf = (u, extra) => ({ userId: u.ck, author: '닉', grade: '한양대생', board: 'request', title: '글', body: '본문이에요', ...extra });
  const mine = (await post('/api/community/posts', postOf(S))).json.post;
  const theirs = (await post('/api/community/posts', postOf(O))).json.post;
  r = await fetch(`${base}/api/community/posts/${mine.id}/attachments?userId=${S.ck}&name=a.pdf`, { method: 'POST', body: Buffer.from('%PDF-1.4 abc') });
  ok(r.status === 200 && files(path.join(DATA_DIR, 'community-files')) === 1, '커뮤니티 글과 첨부');
  await post(`/api/community/posts/${theirs.id}/comments`, { userId: S.ck, author: '닉', body: '댓글이에요' });
  await post(`/api/community/posts/${theirs.id}/like`, { userId: S.ck });
  await post(`/api/community/posts/${theirs.id}/report`, { userId: S.ck, reason: '기타' });
  await post(`/api/community/posts/${theirs.id}/block`, { userId: S.ck });
  await post(`/api/community/posts/${mine.id}/block`, { userId: O.ck });
  const day = new Date(now + 9 * 3600000).toISOString().slice(0, 10);
  ok((await post('/api/ranking/report', { userId: S.ck, name: '떠나는이', grade: '한양대', day, studyMs: 1000, solved: 1 })).status === 200, '공부시간 순위');
  r = await post('/api/feedback', { id: 'fb-leaver-1', kind: 'broken', text: '안 돼요', photo: `data:image/png;base64,${PNG}`, info: { device: 'x' }, errors: [] }, S.t);
  ok(r.status === 200, '버그 신고', r.json);
  await get('/api/entitlement', S.t);
  await get('/api/billing/plans', S.t);
  const secrets = [S.id, S.ck, 'leaver01', '떠나는이'];
  const before = traces(DATA_DIR, secrets);
  const has = (name) => before.some((x) => x.startsWith(name));
  ok(['accounts.json', 'study.json', 'notes', 'learning', 'questions.json', 'community.json', 'ranking.json', 'feedback', 'billing.json'].every(has), '지우기 전에는 저장소마다 흔적이 있다', before);

  section('지우기');
  r = await post('/api/me/delete', { password: 'wrong' }, S.t);
  ok(r.status === 403 && (await get('/api/me', S.t)).status === 200, '비밀번호가 틀리면 지우지 않는다', r.json);
  ok((await post('/api/me/delete', { password: 'leave-pass' })).status === 401, '로그인하지 않으면 401');
  const second = (await post('/api/auth/login', { loginId: 'leaver01', password: 'leave-pass' })).json.token;
  r = await post('/api/me/delete', { password: 'leave-pass' }, S.t);
  ok(r.status === 200 && r.json.ok === true, '맞으면 지운다', r.json);
  ok((await get('/api/me', S.t)).status === 401 && (await get('/api/me', second)).status === 401, '모든 기기의 로그인이 끊긴다');
  ok((await post('/api/auth/login', { loginId: 'leaver01', password: 'leave-pass' })).status === 401, '다시 로그인할 수 없다');
  // 번호는 백업 정리용으로 accounts.json 의 gone 에만, 추가만 하는 결제 원장에는 번호만 남는다
  const after = traces(DATA_DIR, secrets).filter((x) => x !== `accounts.json ← ${S.id}` && !/^billing(-ledger\.jsonl|\.json) ← u_/.test(x));
  ok(after.length === 0, '저장 폴더 어디에도 이름·아이디·글·필기가 없다', after);
  const acc = JSON.parse(fs.readFileSync(path.join(DATA_DIR, 'accounts.json'), 'utf8'));
  ok(acc.gone.length === 1 && acc.gone[0].id === S.id && Object.keys(acc.gone[0]).length === 2, '백업 정리용으로는 번호와 때만 남는다', acc.gone);
  const bill = JSON.parse(fs.readFileSync(path.join(DATA_DIR, 'billing.json'), 'utf8'));
  ok(!bill.coupons[S.id] && !Object.values(bill.tags).includes(S.id), '쓰지 않은 쿠폰과 결제 표시도 지운다');
  ok(files(path.join(DATA_DIR, 'question-images')) === 0 && files(path.join(DATA_DIR, 'community-files')) === 0, '그림과 첨부 파일도 없다');

  section('남은 사람은 그대로');
  ok((await get('/api/student/records', O.t)).json.attempts.length === 1, '다른 학생의 풀이');
  r = await get(`/api/community/posts/${theirs.id}?me=${O.ck}`);
  ok(r.status === 200 && r.json.post.comments.length === 0 && r.json.post.likes === 0, '다른 학생의 글 (지운 사람의 댓글과 응원만 빠짐)', r.json);
  r = await get('/api/teacher/students', T.t);
  ok(r.json.students.length === 1 && r.json.students[0].id === O.id, '선생님의 학생 목록에서 빠진다');
  ok((await get('/api/questions', T.t)).json.questions.length === 1, '선생님의 질문 목록에서도');
  r = await post('/api/auth/signup', { role: 'student', loginId: 'leaver01', password: 'again-pass', name: '다시', grades: ['한양대'] });
  ok(r.status === 200 && r.json.user.id !== S.id && (await get('/api/student/records', r.json.token)).json.attempts.length === 0, '같은 아이디로 새로 가입하면 빈 계정이다');

  section('선생님 계정');
  r = await post('/api/me/delete', { password: 'teach-pass' }, T.t);
  ok(r.status === 200, '올린 교재가 없으면 지울 수 있다', r.json);
  ok((await get('/api/me', O.t)).json.teachers.length === 0, '학생과의 연결도 끊긴다');

  section('다시 켜도 지워진 채');
  await stop();
  await start(env);
  ok((await post('/api/auth/login', { loginId: 'teach001', password: 'teach-pass' })).status === 401 && (await get('/api/me', O.t)).status === 200, '지운 계정은 없고 남은 계정은 있다');

  section('공개 화면');
  for (const p of ['/privacy', '/terms', '/support', '/delete-account']) {
    r = await get(p);
    ok(r.status === 200 && /<html lang="ko">/.test(r.text) && !/\{\{/.test(r.text), `${p} 가 열리고 빈칸이 없다`);
  }
  fs.writeFileSync(path.join(DATA_DIR, 'legal.json'), JSON.stringify({ operator: '운영 <이름>', officer: '책임 이름', contact: 'help@example.com', publicBase: 'https://example.com/' }));
  r = await get('/privacy');
  ok(r.text.includes('운영 &lt;이름&gt;') && r.text.includes('책임 이름') && r.text.includes('help@example.com') && r.text.includes('https://example.com/delete-account'), '운영자·책임자·연락처·주소를 채운다');
  r = await get('/api/legal/privacy');
  ok(r.json.title === '솔빗 개인정보처리방침' && r.json.text.includes('help@example.com'), '앱이 받는 글도 같다');
  ok((await get('/api/legal/etc')).status === 404, '없는 글은 404');

  await stop();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(`\n결과: 통과 ${passed} · 실패 ${failed}`);
  process.exit(failed ? 1 : 0);
}
main().catch(async (e) => { console.error('\n테스트 중 오류:', e, `\n--- 서버 로그 ---\n${logBuf.slice(-3000)}`); await stop(); process.exit(1); });
