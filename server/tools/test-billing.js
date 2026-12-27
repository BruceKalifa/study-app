#!/usr/bin/env node
'use strict';
/**
 * 요금제 · 가입 쿠폰 · 초대권 · 관리자 설정 점검 (docs/billing-api.md)
 *
 *   npm run test:billing
 *
 * 규칙은 이 파일이 만든 가짜 스토어·가짜 문자·가짜 시계를 모듈에 직접 넘겨 확인한다. 실제 서버에는 이것들을 켜는 방법이 없다는 것도 확인한다.
 * 실제 스토어 연결부는 가짜 fetch 로 주소와 본문을 확인한다 (실제 스토어에는 접속하지 않는다).
 */

const fs = require('fs');
const os = require('os');
const net = require('net');
const http = require('http');
const path = require('path');
const zlib = require('zlib');
const crypto = require('crypto');
const { spawn } = require('child_process');
const { WebSocket } = require('ws');

const SERVER_DIR = path.join(__dirname, '..');
const TC = 'test-teacher-code';
const KEY = 'k-1234';
Object.assign(process.env, { TEACHER_SIGNUP_CODE: TC, STUDENT_SIGNUP_CODES: 'T-UNIV:univ', CLOSED_COHORTS: '', TRUST_PROXY: 'cloudflare', TZ_OFFSET_MIN: '540' });

const { createAccountsApi } = require('../accounts');
const { createBooksApi } = require('../books');
const { createBillingApi } = require('../billing');
const { createContentApi } = require('../content-api');
const { ContentStore } = require('../content-store');
const { clientIp } = require('../http-util');
const { StoreError } = require('../billing/store-error');
const { createGoogleStore } = require('../billing/google-store');
const { createAppleStore, createAppleVerifier } = require('../billing/apple-store');
const { addMonths } = require('../billing/dates');

let passed = 0;
let failed = 0;
function ok(cond, label, extra) {
  if (cond) { passed++; console.log(`  ✔ ${label}`); }
  else { failed++; console.log(`  ✘ ${label}${extra !== undefined ? ' — ' + (typeof extra === 'string' ? extra : JSON.stringify(extra)).slice(0, 500) : ''}`); }
}
function section(t) { console.log(`\n■ ${t}`); }
const DAY = 86400000;
const kst = (s) => Date.parse(`${s}+09:00`);
const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'solvit-billing-test-'));
let dirNo = 0;
let userNo = 0;
const newDir = () => { const d = path.join(tmpRoot, `d${++dirNo}`); fs.mkdirSync(d, { recursive: true }); return d; };
let ipNo = 0;
const nextIp = () => `10.${(++ipNo >> 16) & 255}.${(ipNo >> 8) & 255}.${ipNo & 255}`;

function bundle(id, ...subjects) {
  return zlib.gzipSync(JSON.stringify({
    format: 'pulinote-bundle', version: 1, id, title: `교재 ${id}`,
    courses: subjects.map(([sid, name], i) => ({ ...(sid ? { subjectId: sid } : {}), subject: name, problems: [{ id: `${id}-${i}`, stem: `비밀본문-${id}`, answer: '1' }] })),
    workbooks: [],
  }));
}

// ───────────────────────── 가짜 스토어 ─────────────────────────
function fakeStore(name, clock) {
  const rows = new Map(); // ref → snapshot
  // 애플은 거래마다 끝나는 때와 산 계정이 적혀 있다
  const pay = (id, at, paid, tag) => Object.assign({ id, at, paid }, name === 'apple' ? { until: addMonths(at, 1), tag } : {});
  const f = { rows, acked: [], consumed: [], extended: [], voided: [], down: false, ackDown: false, hang: null, extendMode: 'ok', delays: [], calls: 0 };
  async function fetchOne(ref) {
    f.calls++;
    const wait = f.delays.shift();
    const row = rows.get(ref);
    const copy = row ? structuredClone(row) : null; // 물은 때의 상태
    if (wait) await new Promise((r) => { setTimeout(r, wait); });
    if (f.hang) await f.hang;
    if (f.down) throw new StoreError('unavailable', '시험');
    if (!copy) throw new StoreError('not_found', '시험');
    return copy;
  }
  Object.assign(f, {
    adapter: {
      decode: (jws) => { try { return JSON.parse(jws); } catch (_) { throw new StoreError('invalid', '시험'); } },
      fetchSubscription: fetchOne,
      fetchProduct: fetchOne,
      acknowledge: async (kind, productId, ref) => { if (f.down || f.ackDown) throw new StoreError('unavailable', '시험'); f.acked.push(ref); rows.get(ref).needsAck = false; },
      consume: async (productId, ref) => { f.consumed.push(ref); rows.get(ref).consumed = true; },
      extend: async (ref, a) => {
        f.extended.push({ ref, ...a });
        if (f.extendMode === 'refused') throw new StoreError('refused', '시험');
        if (f.extendMode === 'down') throw new StoreError('unavailable', '시험');
        rows.get(ref).endsAt += a.ms;
        if (f.extendMode === 'lost') throw new StoreError('unavailable', '응답을 못 받음');
        return rows.get(ref).endsAt;
      },
      listVoided: async () => { if (f.hang) await f.hang; return f.voided; },
      verifyPush: async (h) => { if (h !== 'Bearer good') throw new StoreError('invalid', '시험'); },
      parsePush: (b) => b,
      openNotification: (p) => { if (!p) throw new StoreError('invalid', '시험'); return JSON.parse(p); },
    },
    /** 애플: 끝난 뒤 같은 Apple ID 로 다시 구독 (같은 originalTransactionId) */
    again(ref, tag, at = clock.t, product) {
      const r = rows.get(ref);
      const id = `${ref}-${r.payments.length}`;
      r.payments.push(pay(id, at, true, tag));
      return Object.assign(r, { lastPaymentId: id, status: 'active', autoRenew: true, endsAt: addMonths(at, 1), accountTag: tag }, product ? { productId: product } : {});
    },
    /** 구독 하나 */
    sub(ref, tag, product, more = {}) {
      const at = more.startAt || clock.t;
      const row = Object.assign({
        store: name, kind: 'sub', ref, env: 'production', productId: product, basePlanId: '', next: null, status: 'active', autoRenew: true,
        startAt: at, endsAt: addMonths(at, 1), accountTag: tag, linkedRef: '', expiredRef: '', test: false, needsAck: name === 'google', etag: 'e',
        payments: [pay(`${ref}-0`, at, true, tag)], lastPaymentId: `${ref}-0`,
      }, more);
      rows.set(ref, row);
      return row;
    },
    once(ref, tag, product, more = {}) {
      return Object.assign(f.sub(ref, tag, product), { kind: 'once', status: 'paid', autoRenew: false, endsAt: 0, consumed: false }, more);
    },
    renew(ref, paid = true) {
      const r = rows.get(ref);
      const id = `${ref}-${r.payments.length}`;
      r.payments.push(pay(id, r.endsAt, paid, r.accountTag));
      r.lastPaymentId = id;
      r.status = 'active';
      r.endsAt = addMonths(r.endsAt, 1);
      return id;
    },
  });
  return f;
}

const PRODUCTS = {
  single_monthly: { googleProductId: 'g.single', appleProductId: 'a.single' },
  all_monthly: { googleProductId: 'g.all', appleProductId: 'a.all' },
  all_semester: { googleProductId: 'g.sem', appleProductId: 'a.sem' },
};
const INVITING = { semesterStart: '2027-03-02', examDate: '2027-04-20' };

/** 가짜 시계·스토어·문자를 끼운 작은 서버 하나 */
async function world({ at = '2027-03-10T12:00:00', config = {}, before, noSms, noStores, dir = newDir(), books = true, publicDir } = {}) {
  const clock = { t: kst(at) };
  const logs = [];
  const log = (m) => logs.push(String(m));
  const google = fakeStore('google', clock);
  const apple = fakeStore('apple', clock);
  const sms = { sent: [], fail: false, send: async (m) => { if (sms.fail) throw new Error(`발송 실패 ${m.to}`); sms.sent.push(m); } };
  const content = createContentApi({ store: new ContentStore({ dir: path.join(dir, 'content'), seedDir: path.join(dir, 'none'), log }).init(), adminKey: KEY, log });
  const accounts = createAccountsApi({ dataDir: dir, log });
  if (content.setTeacherOf) content.setTeacherOf(accounts.teacherOf);
  let billing;
  const booksApi = createBooksApi({ dataDir: dir, accounts, covers: (u, ids) => billing.covers(u, ids), log });
  const make = () => {
    billing = createBillingApi({
      dataDir: dir, accounts, checkKey: content.checkKey, subjects: () => booksApi.subjects(), log, now: () => clock.t, publicDir,
      stores: noStores ? undefined : { google: google.adapter, apple: apple.adapter }, sms: noSms ? undefined : sms,
    });
  };
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    for (const api of [billing, accounts, booksApi, content]) if (api.handle(req, res, url)) return;
    res.writeHead(404).end();
  });
  await new Promise((r) => { server.listen(0, '127.0.0.1', r); });
  const base = `http://127.0.0.1:${server.address().port}`;
  async function call(method, p, body, who, headers = {}) {
    const res = await fetch(base + p, {
      method, redirect: 'manual',
      headers: { 'CF-Connecting-IP': (who && who.ip) || nextIp(), ...(who && who.token ? { Authorization: `Bearer ${who.token}` } : {}), ...headers },
      body: body === undefined ? undefined : Buffer.isBuffer(body) ? body : JSON.stringify(body),
    });
    const text = await res.text();
    let json = null;
    try { json = JSON.parse(text); } catch (_) { /* 파일 */ }
    return { status: res.status, json, text, headers: res.headers, code: json && json.code };
  }
  async function signup(role, name = '홍길동', studentCode = 'T-UNIV') {
    const ip = nextIp();
    const r = await call('POST', '/api/auth/signup', { role, loginId: `user${++userNo}`, password: 'pass-word-1', name, studentCode, teacherCode: TC, grades: role === 'student' ? ['대학생'] : undefined }, { ip });
    if (r.status !== 200) throw new Error(`가입 실패 ${r.text}`);
    return { ip, token: r.json.token, id: r.json.user.id, grades: r.json.user.grades };
  }
  const w = {
    clock, logs, google, apple, sms, dir, base, call, accounts, content,
    get billing() { return billing; },
    student: (name, code) => signup('student', name, code),
    signTeacher: () => signup('teacher', '우네'),
    ent: async (s) => (await call('GET', '/api/entitlement', undefined, s)).json,
    tag: async (s) => (await call('GET', '/api/billing/plans', undefined, s)).json.accountTag,
    buy: (s, store, productId, token, subjectId) => call('POST', '/api/billing/purchase', { store, productId, token, subjectId }, s),
    set: (patch, updatedAt) => call('PUT', '/api/admin/billing/config', updatedAt === undefined ? patch : { updatedAt, ...patch }, w.teacher, { 'X-Admin-Key': KEY }),
    metrics: async (m) => (await call('GET', `/api/admin/billing/metrics?month=${m}`, undefined, w.teacher, { 'X-Admin-Key': KEY })).json,
    push: (note) => call('POST', '/api/billing/google/rtdn', note, null, { Authorization: 'Bearer good' }),
    to: async (s) => { clock.t = typeof s === 'number' ? s : kst(s); await billing.tick(); await billing.idle(); },
    settle: () => billing.idle(),
    disk: () => JSON.parse(fs.readFileSync(path.join(dir, 'billing.json'), 'utf8')),
    ledger: (type) => w.rows().filter((e) => e.type === type),
    /** 원장 파일의 모든 줄 */
    rows: () => fs.readFileSync(path.join(dir, 'billing-ledger.jsonl'), 'utf8').split('\n').filter(Boolean).map((x) => JSON.parse(x)),
    async phone(s, number) {
      const r = await call('POST', '/api/phone/request', { phone: number, consent: true }, s);
      if (r.status !== 200) return r;
      return call('POST', '/api/phone/verify', { phone: number, code: sms.sent[sms.sent.length - 1].text.match(/\d{6}/)[0] }, s);
    },
    async restart() { billing.close(); await billing.idle(); make(); await billing.tick(); await billing.idle(); },
    async close() { billing.close(); await billing.idle(); await new Promise((r) => { server.close(r); server.closeAllConnections(); }); },
  };
  if (before) {
    // 요금제가 생기기 전에 가입한 학생들
    billing = { handle: () => false };
    accounts.setBillingHooks({ inviteFor: () => null, onStudentSignup: async () => {} });
    await before(w);
  }
  make();
  await billing.tick();
  w.teacher = await w.signTeacher();
  if (books) {
    const up = async (id, ...subj) => (await call('POST', '/api/books', bundle(id, ...subj), w.teacher)).json.book;
    w.books = { calc: await up('calc', ['calc2', '미적분학2']), phys: await up('phys', ['phys', '일반물리학']), mix: await up('mix', ['calc2', '미분적분학2'], ['phys', '일반물리학']), odd: await up('odd', ['', '']) };
  }
  const r = await w.set({ products: PRODUCTS, ...config });
  if (r.status !== 200) throw new Error(`설정 실패 ${r.text}`);
  return w;
}
const file = (w, s, b) => w.call('GET', `/api/books/${b.id}/file`, undefined, s);

// ───────────────────────── 시험 ─────────────────────────
async function testCoupon() {
  section('가입 쿠폰');
  let old;
  let w = await world({ at: '2027-01-31T15:00:00', before: async (x) => { old = await x.student('옛학생'); } });
  let s = await w.student();
  let e = await w.ent(s);
  ok(e.coupon && e.coupon.status === 'available' && e.coupon.months === 1 && e.coupon.needsPhone === false && e.coupon.startedAt === null, '새로 가입하면 쿠폰이 들어온다', e.coupon);
  ok(e.access.source === 'none' && !e.access.all && e.access.offlineUntil === 0 && e.subscription === null && e.pass === null && e.freeForAll.active === false, '쓰기 전에는 아무것도 열리지 않는다 (전체 무료 기본값은 꺼짐)', e);
  ok((await w.ent(old)).coupon.status === 'available', '이미 가입한 학생도 받는다');
  ok(w.ledger('coupon_issued').length === 2, '발급이 원장에 남는다');
  await w.to('2027-01-31T23:30:00');
  const two = await Promise.all([1, 2, 3].map(() => w.call('POST', '/api/coupon/use', {}, s)));
  ok(two.filter((r) => r.status === 200).length === 1 && two.filter((r) => r.code === 'used').length === 2, '동시에 세 번 눌러도 한 번만 쓰인다', two.map((r) => [r.status, r.code]));
  ok(w.ledger('coupon_used').length === 1, '원장에도 한 번만 남는다');
  e = await w.ent(s);
  ok(e.access.all && e.access.source === 'coupon' && e.access.until === kst('2027-02-28T23:30:00') && e.coupon.endsAt === e.access.until, '1월 31일 + 1개월 = 2월 28일 같은 시각', new Date(e.access.until).toISOString());
  ok(e.access.offlineUntil === w.clock.t + 3 * DAY, '인터넷 없이는 사흘까지');
  ok(e.canUseInviteReason === null, '쿠폰을 써도 초대권을 쓸 수 있는 사람으로 남는다');
  await w.to('2027-02-28T12:00:00');
  ok((await w.ent(s)).access.offlineUntil === kst('2027-02-28T23:30:00'), '끝날 무렵에는 끝나는 때까지만');
  await w.to('2027-02-28T23:30:00');
  e = await w.ent(s);
  ok(!e.access.all && e.access.source === 'none' && e.coupon.status === 'ended', '끝나면 닫히고 저절로 결제되지 않는다', e.access);
  ok((await w.call('POST', '/api/coupon/use', {}, s)).code === 'used', '평생 한 번');
  await w.restart();
  ok((await w.ent(s)).coupon.status === 'ended' && w.ledger('coupon_issued').length === 2, '서버를 다시 켜도 또 주지 않는다');
  ok((await w.call('POST', '/api/coupon/use', {}, w.teacher)).status === 403, '선생님은 쿠폰이 없다');
  await w.close();

  section('쿠폰 기간 · 개월 수 · 끄기');
  w = await world({ at: '2027-02-10T12:00:00', config: { signupCoupon: { enabled: false } } });
  s = await w.student();
  ok((await w.ent(s)).coupon === null && (await w.call('POST', '/api/coupon/use', {}, s)).code === 'none', '꺼져 있으면 주지 않는다');
  await w.set({ signupCoupon: { enabled: true, from: '2027-03-01', to: '2027-03-31', useBy: '2027-04-10', months: 2 } });
  ok((await w.ent(s)).coupon === null, '주기 시작하는 날 전에는 없다');
  await w.to('2027-02-28T23:59:59');
  ok((await w.ent(s)).coupon === null, '시작 전날 밤에도 없다');
  await w.to('2027-03-01T00:00:00');
  e = await w.ent(s);
  ok(e.coupon.status === 'available' && e.coupon.months === 2 && e.coupon.useBy === '2027-04-10', '시작하는 날 0시에 기존 가입자도 받는다', e.coupon);
  const b = await w.student();
  await w.set({ signupCoupon: { months: 1 } });
  ok((await w.ent(s)).coupon.months === 2 && (await w.ent(await w.student())).coupon.months === 1, '개월 수는 받은 때 값으로 고정된다');
  await w.set({ signupCoupon: { enabled: false } });
  ok((await w.ent(s)).coupon.status === 'available' && (await w.ent(await w.student())).coupon === null, '끄면 새로 주는 것만 멈춘다');
  await w.set({ signupCoupon: { enabled: true } });
  await w.to('2027-04-01T00:00:00');
  ok((await w.ent(await w.student())).coupon === null, '주는 마지막 날이 지나 가입하면 없다');
  await w.to('2027-04-10T23:59:00');
  const r = await w.call('POST', '/api/coupon/use', {}, s);
  ok(r.status === 200 && r.json.coupon.endsAt === kst('2027-06-10T23:59:00'), '쓸 수 있는 마지막 날 밤까지 쓸 수 있다', r.json);
  await w.to('2027-04-11T00:00:00');
  ok((await w.ent(b)).coupon.status === 'expired' && (await w.call('POST', '/api/coupon/use', {}, b)).code === 'expired', '지나면 못 쓴다');
  await w.set({ signupCoupon: { useBy: '2027-04-30' } });
  ok((await w.ent(b)).coupon.status === 'available', '쓸 수 있는 날은 지금 설정을 따른다');
  await w.close();

  section('쿠폰 겹침 · 휴대폰');
  w = await world();
  s = await w.student();
  w.google.sub('t1', await w.tag(s), 'g.single');
  await w.buy(s, 'google', 'g.single', 't1', 'calc2');
  ok((await w.call('POST', '/api/coupon/use', {}, s)).code === 'already_active', '구독 중에는 막는다');
  await w.set({ freeForAll: { enabled: true } });
  ok((await w.call('POST', '/api/coupon/use', {}, s)).code === 'free_for_all', '전체 무료 중에는 막는다');
  await w.set({ freeForAll: { enabled: false }, signupCoupon: { requirePhone: true } });
  const c = await w.student();
  const d = await w.student();
  ok((await w.ent(c)).coupon.needsPhone === true && (await w.call('POST', '/api/coupon/use', {}, c)).code === 'phone_needed', '이미 받은 쿠폰에도 쓰는 때의 휴대폰 설정을 적용한다');
  await w.phone(c, '010-1111-2222');
  await w.phone(d, '+82 10 1111 2222');
  const both = await Promise.all([c, d].map((x) => w.call('POST', '/api/coupon/use', {}, x)));
  ok(both.filter((x) => x.status === 200).length === 1 && both.filter((x) => x.code === 'used').length === 1, '번호 하나에 한 번만 (동시에 와도)', both.map((x) => [x.status, x.code]));
  await w.close();
}

async function testBooks() {
  section('교재 잠금');
  const w = await world();
  const s = await w.student();
  let r = await w.call('GET', '/api/books', undefined, s);
  ok(r.json.books.length === 4 && r.json.books.every((b) => b.locked === true), '권한이 없어도 공개 교재가 잠긴 채 보인다', r.json);
  ok(JSON.stringify(r.json.books.find((b) => b.id === w.books.calc.id).subjects) === '[{"id":"calc2","name":"미분적분학2"}]', '과목을 파일에서 읽고 옛 이름을 바꿔 준다', r.json.books);
  r = await file(w, s, w.books.calc);
  ok(r.status === 402 && r.code === 'subscription_needed' && !r.text.includes('비밀본문'), '잠긴 파일은 402');
  const e = await w.ent(s);
  ok(JSON.stringify(e.subjects.map((x) => x.id)) === '["calc2","phys"]', '과목 목록은 공개 교재에서 만든다', e.subjects);
  w.google.sub('t1', await w.tag(s), 'g.single');
  await w.buy(s, 'google', 'g.single', 't1', 'calc2');
  const got = async (u) => { const o = {}; for (const [k, b] of Object.entries(w.books)) o[k] = (await file(w, u, b)).status; return JSON.stringify(o); };
  ok(await got(s) === '{"calc":200,"phys":402,"mix":402,"odd":402}', '한 과목 구독은 그 과목 교재만. 섞인 교재와 과목을 모르는 교재는 안 열린다', await got(s));
  const c = await w.student();
  await w.call('POST', '/api/coupon/use', {}, c);
  ok(await got(c) === '{"calc":200,"phys":200,"mix":200,"odd":200}', '전 과목 이용자는 모두 연다', await got(c));
  // 선생님이 콕 집어 준 교재
  const p = await w.student();
  const me = await w.call('GET', '/api/me', undefined, w.teacher);
  await w.call('POST', '/api/student/teachers', { code: me.json.inviteCode }, p);
  await w.call('POST', `/api/books/${w.books.phys.id}`, { students: [p.id] }, w.teacher);
  ok(await got(p) === '{"calc":402,"phys":200,"mix":402,"odd":402}', '선생님이 지정한 교재는 요금제와 상관없다', await got(p));
  ok((await w.call('GET', '/api/books', undefined, w.teacher)).json.books.every((b) => b.locked === false && b.subjects), '선생님 교재는 잠기지 않는다');
  // 예전에 올린 교재: 과목 정보가 없던 books.json
  const f = path.join(w.dir, 'books.json');
  const j = JSON.parse(fs.readFileSync(f, 'utf8'));
  for (const b of j.books) delete b.subjects;
  const dir = newDir();
  fs.cpSync(path.join(w.dir, 'books'), path.join(dir, 'books'), { recursive: true });
  fs.writeFileSync(path.join(dir, 'books.json'), JSON.stringify(j));
  const again = createBooksApi({ dataDir: dir, accounts: w.accounts, covers: () => false, log: () => {} });
  await new Promise((x) => { setTimeout(x, 200); });
  ok(again.subjects().length === 2 && JSON.parse(fs.readFileSync(path.join(dir, 'books.json'), 'utf8')).books.every((b) => Array.isArray(b.subjects)), '예전 교재는 켤 때 파일에서 과목을 채운다', again.subjects());
  await w.close();
}

async function testPurchase() {
  section('결제 확인');
  let w = await world();
  let s = await w.student();
  const other = await w.student();
  let r = await w.call('GET', '/api/billing/plans', undefined, s);
  ok(r.json.open && r.json.plans.length === 3 && r.json.plans[2].months === 4 && /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(r.json.accountTag), '요금제 목록과 계정 표시(UUID)', r.json);
  ok(!/refPrice|won|원/.test(r.text), '가격은 보내지 않는다');
  const tag = r.json.accountTag;
  w.google.sub('t1', tag, 'g.all');
  r = await w.buy(other, 'google', 'g.all', 't1');
  ok(r.status === 409 && r.code === 'other_account', '다른 계정이 가져다 쓰면 거절', r.json);
  const same = await Promise.all([1, 2, 3].map(() => w.buy(s, 'google', 'g.all', 't1')));
  ok(same.every((x) => x.status === 200 && x.json.access.all && x.json.access.source === 'subscription'), '구독하면 전 과목이 열린다', same.map((x) => x.json));
  ok(w.google.acked.length === 1, '스토어에 확인 표시를 한 번 한다', w.google.acked);
  let inv = (await w.call('GET', '/api/invites', undefined, s)).json;
  ok(inv.tickets.left === 1 && inv.tickets.total === 1 && w.ledger('payment').length === 1, '같은 결제를 여러 번 보내도 초대권은 한 장', inv.tickets);
  ok((await w.buy(s, 'google', 'g.nope', 't1')).code === 'unknown_product' && (await w.buy(s, 'google', 'g.all', 'nope')).code === 'invalid_purchase', '모르는 상품·없는 결제는 거절');
  w.google.down = true;
  ok((await w.buy(s, 'google', 'g.all', 't9')).status === 503, '스토어가 답하지 않으면 503');
  w.google.down = false;
  w.google.sub('tp', tag, 'g.all', { status: 'pending', payments: [], lastPaymentId: '' });
  ok((await w.buy(s, 'google', 'g.all', 'tp')).code === 'pending', '결제 대기 중이면 pending');
  // 갱신: 알림 중복
  w.clock.t = w.google.rows.get('t1').endsAt + 1000;
  ok((await w.ent(s)).access.all, '갱신 확인을 기다리는 동안 바로 닫지 않는다');
  w.google.renew('t1');
  for (let i = 0; i < 3; i++) await w.push({ id: 'm1', kind: 'sub', ref: 't1' });
  await w.push({ id: 'm2', kind: 'sub', ref: 't1' });
  inv = (await w.call('GET', '/api/invites', undefined, s)).json;
  ok(inv.tickets.total === 2, '갱신마다 한 장, 알림이 겹쳐도 한 장', inv.tickets);
  // 뒤바뀐 알림: 먼저 물은 옛 답이 늦게 와도 새 상태를 덮지 않는다
  w.google.delays = [150, 0];
  const slow = w.push({ id: 'm3', kind: 'sub', ref: 't1' });
  await new Promise((x) => { setTimeout(x, 30); });
  Object.assign(w.google.rows.get('t1'), { status: 'canceled', autoRenew: false });
  await Promise.all([slow, w.push({ id: 'm4', kind: 'sub', ref: 't1' })]);
  let e = await w.ent(s);
  ok(e.subscription.status === 'canceled' && !e.subscription.autoRenew && e.access.all, '알림 순서가 뒤바뀌어도 마지막 상태가 남고, 해지해도 남은 기간은 쓴다', e.subscription);
  await w.to(w.google.rows.get('t1').endsAt);
  e = await w.ent(s);
  ok(!e.access.all && e.subscription.status === 'expired', '해지한 구독은 끝나는 때 닫힌다', e.subscription);
  ok((await w.call('POST', '/api/billing/google/rtdn', { kind: 'none' }, null, { Authorization: 'Bearer bad' })).status === 403, '구글이 보낸 것이 아닌 알림은 거절');
  // 앱보다 먼저 온 알림
  const s2 = await w.student();
  w.google.sub('t2', await w.tag(s2), 'g.all');
  await w.push({ id: 'm5', kind: 'sub', ref: 't2' });
  ok((await w.ent(s2)).access.all, '알림이 앱보다 먼저 와도 주인을 찾는다');
  // 표시 없는 결제
  const s3 = await w.student();
  w.google.sub('t3', '', 'g.all');
  ok((await w.buy(s3, 'google', 'g.all', 't3')).status === 200 && (await w.buy(other, 'google', 'g.all', 't3')).code === 'other_account', '표시 없는 결제는 처음 가져온 계정에 묶인다');
  // 유예 · 밀림
  Object.assign(w.google.rows.get('t2'), { status: 'grace' });
  await w.push({ id: 'm6', kind: 'sub', ref: 't2' });
  e = await w.ent(s2);
  ok(e.access.all && e.subscription.status === 'grace', '유예 기간에는 열려 있다');
  Object.assign(w.google.rows.get('t2'), { status: 'hold' });
  await w.push({ id: 'm7', kind: 'sub', ref: 't2' });
  ok(!(await w.ent(s2)).access.all, '결제가 끝내 밀리면 닫힌다');
  // 알림을 못 받은 갱신
  await w.to(w.google.rows.get('t3').endsAt - 1000);
  w.google.renew('t3');
  await w.to(w.clock.t + 5 * 60000);
  ok(w.ledger('payment').filter((x) => x.uid === s3.id).length === 2, '알림이 없어도 끝날 때가 되면 스스로 확인한다');
  await w.close();

  section('시험 결제');
  w = await world({ config: { invite: INVITING } });
  s = await w.student();
  w.google.sub('x1', await w.tag(s), 'g.all', { test: true });
  await w.buy(s, 'google', 'g.all', 'x1');
  e = await w.ent(s);
  inv = (await w.call('GET', '/api/invites', undefined, s)).json;
  const m = await w.metrics('2027-03');
  ok(e.access.all && inv.tickets.total === 0 && m.subscribers.total === 0 && e.canUseInvite === true, '권한은 주고 초대권·숫자·구독 이력에서는 뺀다', { inv: inv.tickets, m: m.subscribers });
  await w.close();

  section('애플');
  w = await world();
  s = await w.student();
  w.apple.sub('1000', await w.tag(s), 'a.single', { needsAck: false });
  r = await w.buy(s, 'apple', 'a.single', JSON.stringify({ kind: 'sub', env: 'Production', ref: '1000' }), 'phys');
  ok(r.status === 200 && r.json.subscription.store === 'apple' && r.json.access.subjects[0] === 'phys', '애플 구독', r.json);
  w.apple.rows.get('1000').payments[0].refundedAt = w.clock.t;
  Object.assign(w.apple.rows.get('1000'), { status: 'revoked' });
  r = await w.call('POST', '/api/billing/apple/notifications', { signedPayload: JSON.stringify({ id: 'u1', kind: 'sub', ref: '1000', env: 'Production' }) });
  ok(r.status === 200 && (await w.ent(s)).access.source === 'none', '애플 환불 알림으로 닫힌다');
  ok((await w.buy(s, 'apple', 'a.single', 'garbage')).code === 'invalid_purchase', '서명이 틀린 거래는 거절');
  await w.close();
}

async function testSubjects() {
  section('한 과목 · 상품 바꾸기 · 한 학기권');
  const w = await world({ at: '2027-01-31T10:00:00' });
  let s = await w.student();
  const tag = await w.tag(s);
  w.google.sub('t1', tag, 'g.single');
  let r = await w.buy(s, 'google', 'g.single', 't1', 'nope');
  ok(r.status === 200 && r.json.subscription.needsSubject === true && r.json.access.subjects.length === 0, '과목을 잘못 보내도 결제는 살리고 과목을 고르게 한다', r.json);
  ok((await w.call('POST', '/api/billing/subject', { subjectId: 'zzz' }, s)).code === 'bad_subject', '없는 과목은 거절');
  r = await w.call('POST', '/api/billing/subject', { subjectId: 'calc2' }, s);
  ok(r.json.access.subjects[0] === 'calc2', '처음 고르면 바로');
  r = await w.call('POST', '/api/billing/subject', { subjectId: 'phys' }, s);
  ok(r.json.subscription.nextSubjectId === 'phys' && r.json.access.subjects[0] === 'calc2', '바꾸면 다음 결제일부터');
  await w.to(w.google.rows.get('t1').endsAt);
  w.google.renew('t1');
  await w.push({ id: 'a', kind: 'sub', ref: 't1' });
  let e = await w.ent(s);
  ok(e.access.subjects[0] === 'phys' && e.subscription.nextSubjectId === null, '새 결제가 확인되면 바뀐다', e.subscription);
  ok((await w.call('GET', '/api/invites', undefined, s)).json.tickets.total === 0, '한 과목 요금제는 초대권이 없다');
  // 업그레이드
  w.google.sub('t2', tag, 'g.all', { linkedRef: 't1' });
  Object.assign(w.google.rows.get('t1'), { status: 'expired' });
  const seenPays = w.ledger('payment').length;
  w.google.rows.get('t2').payments.unshift({ id: 't1-0', at: w.google.rows.get('t1').startAt, paid: true }); // 앞 구독의 결제가 새 구독에도 보일 때
  r = await w.buy(s, 'google', 'g.all', 't2');
  ok(w.ledger('payment').length === seenPays + 1 && (await w.call('GET', '/api/invites', undefined, s)).json.tickets.total === 1, '앞 구독의 결제를 새 구독에서 또 세지 않는다');
  await w.push({ id: 'b', kind: 'sub', ref: 't1' });
  e = await w.ent(s);
  ok(e.subscription.plan === 'all_monthly' && e.access.all, '전 과목으로 바꾼다', e.subscription);
  let m = await w.metrics('2027-02');
  ok(m.subscribers.total === 1 && m.subscribers.single_monthly === 0 && m.subscribers.all_monthly === 1, '바꾼 구독을 두 번 세지 않는다', m.subscribers);
  // 옛 토큰이 나중에 와도
  const s2 = await w.student();
  const tag2 = await w.tag(s2);
  w.google.sub('n2', tag2, 'g.all', { linkedRef: 'n1' });
  await w.buy(s2, 'google', 'g.all', 'n2');
  w.google.sub('n1', tag2, 'g.single');
  await w.push({ id: 'c', kind: 'sub', ref: 'n1' });
  ok((await w.ent(s2)).subscription.plan === 'all_monthly', '옛 구독 알림이 늦게 와도 새 구독이 남는다');
  // 상품 id 를 바꿔도 예전 구독자를 안다
  await w.set({ products: { all_monthly: { googleProductId: 'g.all2' } } });
  await w.push({ id: 'd', kind: 'sub', ref: 't2' });
  ok((await w.ent(s)).access.all, '설정에서 상품을 바꿔도 예전 상품 구독이 이어진다');

  // 한 학기권
  s = await w.student();
  const tag3 = await w.tag(s);
  await w.to('2027-10-31T10:00:00');
  w.google.once('p1', tag3, 'g.sem');
  r = await w.buy(s, 'google', 'g.sem', 'p1');
  ok(r.json.access.source === 'semester' && r.json.access.until === kst('2028-02-29T10:00:00') && r.json.subscription.autoRenew === false, '10월 31일 + 4개월 = 2월 29일', new Date(r.json.access.until).toISOString());
  ok((await w.call('GET', '/api/invites', undefined, s)).json.tickets.left === 3, '초대권 3장');
  await w.set({ semesterMonths: 5 });
  ok((await w.ent(s)).access.until === kst('2028-02-29T10:00:00'), '설정을 바꿔도 산 기간은 그대로');
  await w.to('2027-11-01T10:00:00');
  w.google.once('p2', tag3, 'g.sem');
  await w.buy(s, 'google', 'g.sem', 'p2');
  ok((await w.ent(s)).access.until === kst('2028-07-29T10:00:00'), '겹쳐 사면 뒤에 이어 붙는다');
  await w.to('2028-02-29T10:00:01');
  await w.to(w.clock.t + 1000);
  ok(w.google.consumed.includes('p1') && !w.google.consumed.includes('p2'), '끝난 학기권은 다시 살 수 있게 마감한다', w.google.consumed);
  w.google.voided = [{ orderId: 'p2-0', at: w.clock.t }];
  Object.assign(w.google.rows.get('p2'), { status: 'revoked' });
  await w.to(w.clock.t + 7 * 3600000);
  e = await w.ent(s);
  ok(!e.access.all, '알림을 놓친 환불도 목록에서 찾아 닫는다', e.access);
  m = await w.metrics('2028-03');
  ok(m.churn.activeAtStart === 0 || m.churn.byPlan.all_semester === undefined, '학기권은 해지율에서 뺀다');
  await w.close();
}

async function testFree() {
  section('전체 무료 스위치');
  const w = await world({ config: { freeForAll: { enabled: true, until: '2027-03-20' }, invite: INVITING } });
  const s = await w.student();
  let e = await w.ent(s);
  ok(e.access.all && e.access.source === 'free' && e.access.until === kst('2027-03-21T00:00:00') - 1 && e.canUseInviteReason === 'free_for_all', '모두에게 열리고 그날 끝까지', e.access);
  let r = await w.call('GET', '/api/billing/plans', undefined, s);
  ok(r.json.open === false && r.json.closedReason === 'free_for_all', '새 결제는 받지 않는다', r.json);
  ok((await w.call('POST', '/api/invites', {}, s)).code === 'free_for_all', '초대권도 만들지 않는다');
  ok((await w.call('POST', '/api/invites/redeem', { code: 'ABCDEFGH', subjectId: 'calc2' }, s)).code === 'free_for_all', '초대권도 쓰지 않는다');
  w.google.sub('t1', await w.tag(s), 'g.all');
  ok((await w.buy(s, 'google', 'g.all', 't1')).status === 200, '이미 낸 결제는 잃어버리지 않고 기록한다');
  await w.to('2027-03-21T00:00:00');
  e = await w.ent(s);
  ok(e.access.source === 'subscription' && e.freeForAll.active === false, '끝나면 저절로 꺼진다', e.access);
  ok((await w.ent(w.teacher)).access.all, '선생님은 늘 본다');
  await w.close();
}

async function buyAll(w, s, ref) { w.google.sub(ref, await w.tag(s), 'g.all'); return w.buy(s, 'google', 'g.all', ref); }
let phoneNo = 0;
/** 초대 링크 하나. 보내는 사람이 휴대폰 인증을 안 했으면 하고 보낸다 */
async function link(w, s) {
  if (!(await w.ent(s)).phone.verified) await w.phone(s, `0109${String(1000000 + ++phoneNo)}`);
  return (await w.call('POST', '/api/invites', {}, s)).json.invite;
}

async function testInvites() {
  section('초대권');
  let w = await world({ config: { invite: INVITING, links: { publicBase: 'https://solvit.test/', androidApp: 'https://store.test/app' } } });
  const a = await w.student('홍길동');
  await buyAll(w, a, 'ta');
  ok((await w.call('POST', '/api/invites', {}, a)).code === 'phone_needed' && (await w.call('GET', '/api/invites', undefined, a)).json.tickets.left === 1, '휴대폰 인증을 해야 보낼 수 있고, 초대권은 줄지 않는다');
  await w.phone(a, '01044440000');
  let r = await Promise.all([1, 2, 3].map(() => w.call('POST', '/api/invites', {}, a)));
  ok(r.filter((x) => x.status === 200).length === 1 && r.filter((x) => x.code === 'no_tickets').length === 2, '초대권 한 장으로 동시에 눌러도 링크는 하나', r.map((x) => [x.status, x.code]));
  const inv = r.find((x) => x.status === 200).json.invite;
  ok(inv.url === `https://solvit.test/i/${inv.code}` && inv.status === 'sent' && /^[A-Z2-9]{8}$/.test(inv.code), '링크 모양', inv);
  let list = (await w.call('GET', '/api/invites', undefined, a)).json;
  ok(list.window.open && list.window.from === '2027-03-02' && list.window.to === '2027-03-23' && list.window.reason === null, '보낼 수 있는 기간: 개강일 ~ 시험 4주 전', list.window);
  r = await w.call('GET', `/api/invites/code/${inv.code.toLowerCase()}`);
  ok(r.status === 200 && r.json.valid && r.json.reason === null && r.json.from === '홍*동' && r.json.months === 1 && r.json.links.androidApp === 'https://store.test/app' && r.json.links.iosApp === '', '로그인 없이 코드 확인 (이름은 가린다, 앱 주소 포함)', r.json);
  const reason = async (code) => (await w.call('GET', `/api/invites/code/${code}`)).json.reason;
  ok(await reason('ZZZZZZZZ') === 'invalid', '없는 코드');
  // 취소 → 초대권 돌려받기
  r = await w.call('DELETE', `/api/invites/${inv.id}`, undefined, a);
  ok(r.json.tickets.left === 1 && await reason(inv.code) === 'canceled', '취소하면 초대권이 돌아온다');
  ok((await w.call('DELETE', `/api/invites/${inv.id}`, undefined, a)).status === 404, '두 번 취소해도 한 장만');
  const i1 = await link(w, a);
  // 가입에 쓰기
  const f = await w.student('이솔', i1.code);
  ok(f.grades[0] === '대학생' && await reason(i1.code) === null, '초대 코드로 가입할 수 있고 소모되지 않는다', f.grades);
  const redeem = (s, code, subjectId = 'calc2') => w.call('POST', '/api/invites/redeem', { code, subjectId }, s);
  ok((await redeem(f, i1.code)).code === 'phone_needed', '휴대폰 인증이 먼저');
  await w.phone(f, '010-1234-5678');
  ok((await redeem(f, i1.code, 'zzz')).code === 'bad_subject' && await reason(i1.code) === null, '과목이 틀리면 소모되지 않는다');
  await w.call('POST', '/api/coupon/use', {}, f);
  ok((await redeem(f, i1.code)).code === 'already_active', '쿠폰을 쓰는 중에는 막는다');
  // 같은 번호로 두 계정이 동시에
  const g1 = await w.student('박하나');
  const g2 = await w.student('박하나');
  await w.phone(g1, '01077778888');
  await w.phone(g2, '010 7777 8888');
  w.google.renew('ta');
  await w.push({ id: 'r1', kind: 'sub', ref: 'ta' });
  const i2 = await link(w, a);
  r = await Promise.all([redeem(g1, i1.code), redeem(g2, i2.code)]);
  ok(r.filter((x) => x.status === 200).length === 1 && r.filter((x) => x.code === 'used').length === 1, '한 번호로 동시에 두 번 쓸 수 없다', r.map((x) => [x.status, x.code]));
  const winner = r[0].status === 200 ? g1 : g2;
  const e = await w.ent(winner);
  ok(e.access.source === 'pass' && e.access.subjects[0] === 'calc2' && e.pass.endsAt === addMonths(w.clock.t, 1) && e.canUseInviteReason === 'used', '한 달, 과목 하나', e);
  list = (await w.call('GET', '/api/invites', undefined, a)).json;
  ok(list.invites.some((x) => x.status === 'using' && x.friend === '박*나') && !JSON.stringify(list).includes('박하나'), '친구 상태와 가린 이름', list.invites);
  // 자기 자신
  const a2 = await w.student('홍길동');
  await w.phone(a, '01055556666');
  await w.phone(a2, '01055556666');
  const left = r[0].status === 200 ? i2 : i1;
  ok((await redeem(a, left.code)).code === 'self' && (await redeem(a2, left.code)).code === 'self', '자기 자신(계정·번호)은 못 쓴다');
  // 구독했던 사람
  const p = await w.student();
  await w.phone(p, '01099990000');
  await buyAll(w, p, 'tp');
  const p2 = await w.student();
  await w.phone(p2, '01099990000');
  ok((await redeem(p, left.code)).code === 'subscribed' && (await redeem(p2, left.code)).code === 'subscribed', '구독했던 사람(계정·번호)은 못 쓴다');
  // 기간 (보낸 링크의 기한도 지금 설정을 따른다)
  await w.set({ invite: { examDate: '2027-04-06' } });
  ok(await reason(left.code) === 'expired', '시험 날짜를 앞당기면 보낸 링크의 기한도 당겨진다');
  await w.set({ invite: { semesterStart: '2027-03-15', examDate: '2027-04-20' } });
  ok(await reason(left.code) === 'before', '개강 전이면 before');
  await w.set({ invite: { semesterStart: null } });
  ok(await reason(left.code) === 'not_set', '날짜가 비면 not_set');
  await w.set({ invite: INVITING });
  await w.set({ freeForAll: { enabled: true } });
  ok(await reason(left.code) === 'free_for_all', '전체 무료면 free_for_all');
  await w.set({ freeForAll: { enabled: false } });
  await w.to('2027-03-23T23:59:00');
  ok(await reason(left.code) === null, '마지막 날 밤까지 쓸 수 있다');
  await w.to('2027-03-24T00:00:00');
  const late = await w.student();
  await w.phone(late, '01022223333');
  ok(await reason(left.code) === 'expired' && (await redeem(late, left.code)).code === 'expired', '기간이 지나면 못 쓴다');
  ok((await w.call('POST', '/api/invites', {}, a)).code === 'window_closed', '기간이 지나면 못 보낸다');
  // 무료 이용이 끝난 뒤
  await w.to('2027-04-10T12:00:00');
  const end = await w.ent(winner);
  ok(end.pass.status === 'ended' && end.access.source === 'none', '무료 이용이 끝나면 닫히고 결제되지 않는다', end);
  // 끄기
  await w.set({ invite: { enabled: false } });
  list = (await w.call('GET', '/api/invites', undefined, a)).json;
  ok(list.window.reason === 'off' && await reason(left.code) === 'off', '초대권을 끄면 off');
  // 찍어 보기
  const thief = { ip: '203.0.113.9' };
  let blocked = 0;
  for (let i = 0; i < 40; i++) if ((await w.call('GET', '/api/invites/code/QQQQQQQQ', undefined, thief)).status === 429) blocked++;
  ok(blocked === 10, '코드를 계속 찍어 보면 막는다', blocked);
  await w.close();

  w = await world();
  ok((await w.call('GET', '/api/invites', undefined, await w.student())).json.window.reason === 'not_set', '날짜를 안 정했으면 닫혀 있다');
  await w.close();
}

async function testRewards() {
  section('보상');
  const w = await world({ config: { invite: INVITING } });
  let phone = 10000000;
  /** a 가 초대한 친구가 무료 이용을 시작하고 결제까지 한다 */
  async function friendOf(a, ref, product = 'g.single') {
    const f = await w.student('친구');
    await w.phone(f, `010${++phone}`);
    const i = await link(w, a);
    const r = await w.call('POST', '/api/invites/redeem', { code: i.code, subjectId: 'calc2' }, f);
    if (r.status !== 200) throw new Error(r.text);
    if (ref) { w.clock.t += 1000; w.google.sub(ref, await w.tag(f), product); await w.buy(f, 'google', product, ref, 'calc2'); await w.settle(); }
    return f;
  }
  const rewards = async (s) => (await w.call('GET', '/api/invites', undefined, s)).json.rewards;
  const refund = async (ref) => { w.google.rows.get(ref).status = 'expired'; await w.push({ id: `v-${ref}`, kind: 'voided', productKind: 'sub', ref, orderId: `${ref}-0`, at: w.clock.t }); await w.settle(); };
  // 월 구독자 → 결제일 연장
  const a = await w.student();
  await buyAll(w, a, 'ta');
  for (let i = 0; i < 4; i++) w.google.renew('ta');
  w.clock.t = w.google.rows.get('ta').startAt;
  await w.push({ id: 'x', kind: 'sub', ref: 'ta' });
  let end0 = w.google.rows.get('ta').endsAt;
  await friendOf(a, 'f1');
  let r = await rewards(a);
  ok(r.length === 1 && r[0].kind === 'store_extend' && r[0].status === 'granted' && (await w.ent(a)).access.until === addMonths(end0, 1), '친구가 결제하면 스토어 결제일이 한 달 밀린다', r);
  w.google.renew('f1');
  await w.push({ id: 'y', kind: 'sub', ref: 'f1' });
  await w.settle();
  ok((await rewards(a)).length === 1 && w.google.extended.length === 1, '친구 한 명당 한 번');
  // 환불 → 되돌릴 수 없으니 빚
  w.google.rows.get('f1').payments.forEach((x) => { x.refundedAt = w.clock.t; });
  await refund('f1');
  r = await rewards(a);
  ok(r[0].status === 'revoked' && w.disk().debts[0].months === 1, '친구가 환불하면 취소하고, 이미 민 결제일은 빚으로 적는다', w.disk().debts);
  await friendOf(a, 'f2');
  ok(w.google.extended.length === 1 && w.disk().debts[0].months === 0, '다음 보상에서 뺀다', w.disk().debts);
  // 응답을 못 받은 연장: 두 번 밀지 않는다
  end0 = w.google.rows.get('ta').endsAt;
  w.google.extendMode = 'lost';
  await friendOf(a, 'f3');
  ok((await rewards(a))[0].status === 'pending', '결과를 모르면 기다린다');
  w.google.extendMode = 'ok';
  await w.to(w.clock.t + 3600000);
  ok((await rewards(a))[0].status === 'granted' && w.google.rows.get('ta').endsAt === addMonths(end0, 1), '다시 물어 확인하고 두 번 밀지 않는다', w.google.extended.length);
  // 거절 → 이용권
  w.google.extendMode = 'refused';
  await friendOf(a, 'f4');
  r = (await rewards(a))[0];
  ok(r.kind === 'credit' && r.status === 'granted' && (await w.ent(a)).credits.months === 1, '스토어가 거절하면 이용권으로 쌓는다', r);
  w.google.extendMode = 'ok';
  // 구독이 끝나면 이용권이 이어진다
  Object.assign(w.google.rows.get('ta'), { status: 'canceled', autoRenew: false });
  await w.push({ id: 'z', kind: 'sub', ref: 'ta' });
  await w.to(w.google.rows.get('ta').endsAt + 1000);
  let e = await w.ent(a);
  ok(e.access.source === 'credit' && e.access.all && e.access.until === addMonths(w.clock.t, 1) && e.credits.months === 0, '다른 권한이 끝나면 저절로 이어서 쓴다', e.access);
  await w.to(w.clock.t + 10 * DAY);
  await buyAll(w, a, 'ta2');
  e = await w.ent(a);
  ok(e.access.source === 'subscription' && w.disk().credits[0].status === 'waiting' && w.disk().credits[0].leftMs > 15 * DAY, '새로 구독하면 남은 이용권은 멈춰 간직한다', w.disk().credits);
  await w.close();

  // 한 학기권
  const x = await world({ config: { invite: INVITING } });
  const s = await x.student();
  x.google.once('p1', await x.tag(s), 'g.sem');
  await x.buy(s, 'google', 'g.sem', 'p1');
  const until = (await x.ent(s)).access.until;
  const f = await x.student('친구');
  await x.phone(f, '01012121212');
  await x.call('POST', '/api/invites/redeem', { code: (await link(x, s)).code, subjectId: 'calc2' }, f);
  x.clock.t += 1000;
  x.google.sub('t', await x.tag(f), 'g.all', { test: true });
  await x.buy(f, 'google', 'g.all', 't');
  ok((await x.call('GET', '/api/invites', undefined, s)).json.rewards.length === 0, '친구의 시험 결제에는 보상이 없다');
  x.google.sub('q', await x.tag(f), 'g.all');
  await x.buy(f, 'google', 'g.all', 'q');
  let rr = (await x.call('GET', '/api/invites', undefined, s)).json;
  ok(rr.rewards[0].kind === 'semester_extend' && (await x.ent(s)).access.until === addMonths(kst('2027-03-10T12:00:00'), 5) && rr.invites[0].status === 'paid', '한 학기권은 끝나는 날이 늘어난다', rr);
  x.google.rows.get('q').status = 'expired';
  await x.push({ id: 'v', kind: 'voided', productKind: 'sub', ref: 'q', orderId: 'q-0', at: x.clock.t });
  rr = (await x.call('GET', '/api/invites', undefined, s)).json;
  ok(rr.rewards[0].status === 'revoked' && (await x.ent(s)).access.until === until && rr.invites[0].status === 'refunded', '환불하면 늘어난 날이 도로 줄어든다', rr);
  // 내 결제가 환불되면 안 보낸 초대권을 거둔다
  ok(rr.tickets.left === 2, '남은 초대권 2장', rr.tickets);
  x.google.rows.get('p1').status = 'revoked';
  await x.push({ id: 'w', kind: 'voided', productKind: 'once', ref: 'p1', orderId: 'p1-0', at: x.clock.t });
  rr = (await x.call('GET', '/api/invites', undefined, s)).json;
  ok(rr.tickets.left === 0 && (await x.ent(s)).access.source === 'none', '환불된 결제의 초대권은 거두고 이용도 닫힌다', rr.tickets);
  await x.close();
}

async function testPhone() {
  section('휴대폰 인증');
  const w = await world();
  const s = await w.student();
  const ask = (u, phone, consent = true) => w.call('POST', '/api/phone/request', { phone, consent }, u);
  const say = (u, phone, code) => w.call('POST', '/api/phone/verify', { phone, code }, u);
  ok((await ask(s, '010-1234-5678', false)).code === 'consent_needed' && (await ask(s, '02-123-4567')).code === 'bad_phone', '동의와 번호 모양을 본다');
  let r = await Promise.all([ask(s, '010-1234-5678'), ask(s, '01012345678')]);
  ok(r.every((x) => x.status === 200 && x.json.ttlSec === 180) && w.sms.sent.length === 1, '두 번 눌러도 문자는 한 통', w.sms.sent.length);
  const code = w.sms.sent[0].text.match(/\d{6}/)[0];
  const wrong = code === '000000' ? '111111' : '000000';
  const codes = [];
  for (let i = 0; i < 5; i++) codes.push((await say(s, '01012345678', wrong)).code);
  ok(codes.join() === 'bad_code,bad_code,bad_code,bad_code,code_expired' && (await say(s, '01012345678', code)).code === 'code_expired', '5번 틀리면 맞는 번호도 못 쓴다', codes);
  w.clock.t += 60000;
  await ask(s, '01012345678');
  w.clock.t += 181000;
  ok((await say(s, '01012345678', w.sms.sent[1].text.match(/\d{6}/)[0])).code === 'code_expired', '3분이 지나면 못 쓴다');
  const o = await w.student();
  await ask(s, '01012345678');
  ok((await say(o, '01012345678', w.sms.sent[2].text.match(/\d{6}/)[0])).code === 'code_expired', '다른 계정이 받은 번호로는 안 된다');
  r = await say(s, '+82-10-1234-5678', w.sms.sent[2].text.match(/\d{6}/)[0]);
  ok(r.status === 200 && r.json.verified && (await w.ent(s)).phone.verified, '맞으면 인증된다', r.json);
  // 횟수 제한: 번호 · 계정 · IP
  let n = 0;
  for (let i = 0; i < 8; i++) { w.clock.t += 30000; if ((await ask(o, '01033334444')).status === 429) n++; }
  ok(n === 3, '한 시간에 다섯 번까지', n);
  ok((await ask(await w.student(), '01033334444')).status === 429, '번호로도 센다');
  const ip = nextIp();
  n = 0;
  for (let i = 0; i < 32; i++) { const u = await w.student(); u.ip = ip; if ((await ask(u, `0105${String(1000000 + i)}`)).status === 429) n++; }
  ok(n === 2, 'IP 로도 센다', n);
  w.clock.t += 2 * DAY;
  w.sms.fail = true;
  ok((await ask(s, '01012345678')).code === 'sms_failed', '문자를 못 보내면 알린다');
  await w.settle();
  await w.close();
  const all = fs.readdirSync(w.dir).filter((x) => x.endsWith('.json')).map((x) => fs.readFileSync(path.join(w.dir, x), 'utf8')).join('') + w.logs.join('\n');
  ok(!/12345678|33334444|1234-5678/.test(all), '전화번호는 디스크와 로그에 남지 않는다');
  ok(!w.sms.sent.some((m) => all.includes(`"${m.text.match(/\d{6}/)[0]}"`)), '인증번호도 남지 않는다');

  const off = await world({ noSms: true });
  const u = await off.student();
  r = await off.call('POST', '/api/phone/request', { phone: '01012345678', consent: true }, u);
  ok(r.status === 503 && r.code === 'sms_off' && (await off.ent(u)).phone.available === false, '문자 업체가 없으면 503 sms_off', r.json);
  await off.close();
}

async function testAdmin() {
  section('관리자 설정');
  const w = await world({ books: false });
  const s = await w.student();
  const g = (who, key) => w.call('GET', '/api/admin/billing/config', undefined, who, key ? { 'X-Admin-Key': key } : {});
  ok((await g(null, KEY)).status === 401 && (await g(w.teacher)).status === 401 && (await g(s, KEY)).status === 403 && (await g(w.teacher, 'nope')).status === 401, '선생님 로그인과 관리자 키가 둘 다 있어야 한다');
  let r = await g(w.teacher, KEY);
  ok(r.status === 200 && r.json.config.freeForAll.enabled === false && r.json.config.signupCoupon.enabled === true && r.json.config.signupCoupon.months === 1 && r.json.config.invite.ticketsPerSemesterPurchase === 3, '기본값', r.json.config);
  const at = r.json.updatedAt;
  r = await w.set({ signupCoupon: { months: 2 } }, at);
  ok(r.status === 200 && r.json.config.signupCoupon.months === 2 && r.json.config.signupCoupon.enabled === true && r.json.updatedAt > at, '바꿀 부분만 보낸다 (updatedAt 은 맨 바깥)', r.json);
  r = await w.set({ signupCoupon: { months: 5 } }, at);
  ok(r.status === 409 && r.code === 'conflict' && r.json.config.signupCoupon.months === 2 && r.json.updatedAt > at, '그사이 바뀌었으면 409 와 지금 설정', r.json);
  ok((await w.set({ signupCoupon: { months: 3 } })).json.config.signupCoupon.months === 3, 'updatedAt 을 안 보내면 그냥 저장');
  const field = async (patch) => { const x = await w.set(patch); return x.status === 400 ? x.json.field : x.status; };
  ok(await field({ invite: { passMonths: 0 } }) === 'invite.passMonths', '잘못된 칸을 점 경로로 알려 준다');
  ok(await field({ signupCoupon: { from: '2027-02-30' } }) === 'signupCoupon.from' && await field({ nope: 1 }) === 'nope' && await field({ links: { androidApp: 'http://a.test' } }) === 'links.androidApp', '없는 날짜 · 모르는 칸 · https 아닌 주소');
  ok(await field({ signupCoupon: { from: '2027-03-10', to: '2027-03-01' } }) === 'signupCoupon.to' && await field({ __proto__: null, constructor: {} }) === 'constructor', '앞뒤가 안 맞는 날짜');
  await w.set({ invite: { passMonths: 2, examDate: 'bad' } });
  ok((await g(w.teacher, KEY)).json.config.invite.passMonths === 1, '한 칸이라도 틀리면 아무것도 바꾸지 않는다');
  const log = w.ledger('config').pop();
  ok(log.by === w.teacher.id && log.changes[0].field === 'signupCoupon.months' && log.changes[0].from === 2 && log.changes[0].to === 3, '누가 언제 무엇을 바꿨는지 남는다', log);
  r = await w.call('GET', '/api/admin/billing/status', undefined, w.teacher, { 'X-Admin-Key': KEY });
  ok(r.status === 200 && r.json.google.ready && Array.isArray(r.json.apple.missing) && r.json.sms.ready, '준비 상태', r.json);
  ok((await w.call('OPTIONS', '/api/admin/billing/config')).headers.get('access-control-allow-methods').includes('PUT'), '다른 주소에서 PUT 도 된다');
  ok((await w.call('GET', '/api/admin/billing/metrics?month=2027-13', undefined, w.teacher, { 'X-Admin-Key': KEY })).status === 400, '없는 달은 400');
  await w.close();
}

async function testMetrics() {
  section('숫자');
  const w = await world({ at: '2027-03-03T12:00:00', config: { invite: INVITING } });
  const [a, b, c, d] = await Promise.all([1, 2, 3, 4].map(() => w.student()));
  await buyAll(w, a, 'a');
  w.google.sub('b', await w.tag(b), 'g.single');
  await w.buy(b, 'google', 'g.single', 'b', 'calc2');
  await w.call('POST', '/api/coupon/use', {}, c);
  await w.call('POST', '/api/coupon/use', {}, d);
  const f = await w.student();
  await w.phone(f, '01000001111');
  await w.call('POST', '/api/invites/redeem', { code: (await link(w, a)).code, subjectId: 'phys' }, f);
  w.clock.t += 1000;
  w.google.once('p', await w.tag(d), 'g.sem');
  await w.buy(d, 'google', 'g.sem', 'p');
  let m = await w.metrics('2027-03');
  ok(JSON.stringify(m.subscribers) === '{"single_monthly":1,"all_monthly":1,"all_semester":1,"total":3}', '요금제별 구독자', m.subscribers);
  ok(m.coupons.issued === 5 && m.coupons.used === 2 && m.coupons.paid === 1 && m.coupons.useRate === 0.4 && m.coupons.paidRate === 0.5, '쿠폰: 받은 5 · 쓴 2 · 결제 1', m.coupons);
  ok(m.invites.sent === 1 && m.invites.used === 1 && m.invites.rate === 1 && m.passes.users === 1 && m.passes.paid === 0 && m.passes.rate === 0, '초대권 · 무료 이용', [m.invites, m.passes]);
  ok(m.churn.activeAtStart === 0 && m.churn.rate === null, '나눌 수가 0이면 null', m.churn);
  // 4월: b 는 해지, a 는 전 과목→한 과목으로 바꿈
  await w.to('2027-04-02T12:00:00');
  w.google.renew('a');
  await w.push({ id: '1', kind: 'sub', ref: 'a' });
  Object.assign(w.google.rows.get('b'), { status: 'canceled', autoRenew: false });
  await w.push({ id: '2', kind: 'sub', ref: 'b' });
  await w.to('2027-04-10T12:00:00');
  w.google.sub('a2', await w.tag(a), 'g.single', { linkedRef: 'a' });
  await w.buy(a, 'google', 'g.single', 'a2', 'calc2');
  // 쿠폰을 3월에 받고 4월에 쓴 사람은 3월 묶음에 들어간다
  await w.call('POST', '/api/coupon/use', {}, f);
  await w.to('2027-05-02T12:00:00');
  m = await w.metrics('2027-04');
  ok(m.churn.activeAtStart === 2 && m.churn.ended === 1 && m.churn.rate === 0.5, '해지율: 요금제를 바꾼 사람은 끊긴 것이 아니다', m.churn);
  ok(m.churn.byPlan.single_monthly.rate === 1 && m.churn.byPlan.all_monthly.rate === 0, '요금제별 해지율', m.churn.byPlan);
  ok(m.coupons.issued === 0 && m.coupons.useRate === null, '4월에 받은 쿠폰은 없다', m.coupons);
  ok(m.months.length === 6 && m.months[5].month === '2027-04' && m.months[4].couponUseRate !== undefined && m.months[4].couponPaidRate !== undefined, '여섯 달 흐름에 쿠폰 비율도 있다', m.months);
  const rates = m.months.flatMap((x) => [x.churn, x.inviteRate, x.paidRate, x.couponUseRate, x.couponPaidRate]);
  ok(rates.every((x) => x === null || (x >= 0 && x <= 1)), '비율은 모두 0~1 또는 null', rates);
  // 원장만으로 다시 계산해도 같다
  const { computeMetrics } = require('../billing/metrics');
  ok(JSON.stringify(computeMetrics(w.rows(), '2027-04', m.now)) === JSON.stringify(m), '숫자는 원장에서 나온다');
  await w.close();
}

async function testInvitePage() {
  section('초대 링크 화면');
  const pub = newDir();
  let w = await world({ books: false, publicDir: pub });
  let r = await w.call('GET', '/i/ABCDEFGH');
  ok(r.status === 404 && r.headers.get('referrer-policy') === 'no-referrer', '화면 파일이 없으면 안내');
  fs.mkdirSync(path.join(pub, 'invite'));
  fs.writeFileSync(path.join(pub, 'invite', 'index.html'), '<!doctype html><script src="/invite/invite.js"></script>');
  r = await w.call('GET', '/i/ABCDEFGH');
  const csp = r.headers.get('content-security-policy');
  ok(r.status === 200 && r.text.includes('invite.js') && r.headers.get('x-content-type-options') === 'nosniff' && r.headers.get('x-frame-options') === 'DENY', '화면을 보낸다');
  ok(csp.includes("default-src 'self'") && csp.includes('data:') && csp.includes("frame-ancestors 'none'"), '머리말이 자기 스크립트와 아이콘은 막지 않는다', csp);
  ok((await w.call('GET', '/i/a/b')).status === 404 && (await w.call('HEAD', '/i/ABCDEFGH')).text === '', '다른 주소와 HEAD');
  await w.close();
}

function testClientIp() {
  section('접속자 주소');
  const at = (remote, cf, mode) => { process.env.TRUST_PROXY = mode; const ip = clientIp({ socket: { remoteAddress: remote }, headers: cf ? { 'cf-connecting-ip': cf } : {} }); process.env.TRUST_PROXY = 'cloudflare'; return ip; };
  ok(at('127.0.0.1', '203.0.113.7', 'cloudflare') === '203.0.113.7' && at('::1', '2001:db8::1', 'cloudflare') === '2001:db8:0:0::/64' && at('::ffff:127.0.0.1', '203.0.113.7', 'cloudflare') === '203.0.113.7', '터널 뒤에서는 머리말을 쓴다');
  ok(at('198.51.100.2', '203.0.113.7', 'cloudflare') === '198.51.100.2', '밖에서 직접 온 머리말은 믿지 않는다');
  ok(at('127.0.0.1', '203.0.113.7', '') === '127.0.0.1' && at('127.0.0.1', 'evil', 'cloudflare') === '127.0.0.1' && at('127.0.0.1', '', 'cloudflare') === '127.0.0.1', '설정이 없거나 주소가 아니면 접속 주소 그대로');
  const ts = (remote, xff, cf) => { process.env.TRUST_PROXY = 'tailscale'; const ip = clientIp({ socket: { remoteAddress: remote }, headers: { 'x-forwarded-for': xff, ...(cf ? { 'cf-connecting-ip': cf } : {}) } }); process.env.TRUST_PROXY = 'cloudflare'; return ip; };
  ok(ts('127.0.0.1', '203.0.113.7') === '203.0.113.7' && ts('127.0.0.1', '1.1.1.1, 203.0.113.7') === '203.0.113.7', 'Tailscale 통로 뒤에서는 그 머리말을 쓴다');
  ok(ts('198.51.100.2', '203.0.113.7') === '198.51.100.2' && ts('127.0.0.1', '203.0.113.7', '9.9.9.9') === '203.0.113.7', '직접 온 것과 다른 통로의 머리말은 믿지 않는다');
  const v6 = (x) => at('127.0.0.1', x, 'cloudflare');
  ok(v6('2001:db8:1:2::1') === v6('2001:db8:1:2:ffff:1:2:3') && v6('2001:db8:1:2::1') === v6('2001:0DB8:0001:0002:0:0:0:9') && v6('2001:db8:1:2::1') !== v6('2001:db8:1:3::1'), 'IPv6 는 /64 로 묶는다', [v6('2001:db8:1:2::1'), v6('2001:db8:1:3::1')]);
  ok(v6('::ffff:203.0.113.7') === '203.0.113.7' && v6('::ffff:cb00:7107') === '203.0.113.7' && at('::ffff:198.51.100.2', '', '') === '198.51.100.2', 'IPv6 로 적은 IPv4 는 IPv4 로 센다', [v6('::ffff:203.0.113.7'), at('::ffff:198.51.100.2', '', '')]);
}

// ───────────────────────── 검토에서 나온 것 ─────────────────────────
const sleep = (ms) => new Promise((r) => { setTimeout(r, ms); });
const appleJws = (ref) => JSON.stringify({ kind: 'sub', env: 'Production', ref });

async function testPendingSwap() {
  section('대기 중인 구독 바꾸기');
  const w = await world();
  const s = await w.student();
  await buyAll(w, s, 'old');
  w.google.sub('new', await w.tag(s), 'g.single', { status: 'pending', linkedRef: 'old', payments: [], lastPaymentId: '' });
  ok((await w.buy(s, 'google', 'g.single', 'new', 'calc2')).code === 'pending', '새 구독은 아직 대기 중');
  let e = await w.ent(s);
  ok(e.access.all && e.subscription.plan === 'all_monthly' && e.subscription.status === 'active', '대기 중에는 앞 구독이 그대로 열려 있다', e.subscription);
  Object.assign(w.google.rows.get('new'), { status: 'expired' }); // 대기하다 취소됨
  await w.push({ id: 'c1', kind: 'sub', ref: 'new' });
  w.google.renew('old');
  await w.push({ id: 'c2', kind: 'sub', ref: 'old' });
  e = await w.ent(s);
  ok(e.access.all && e.subscription.endsAt === w.google.rows.get('old').endsAt, '대기하다 취소되면 앞 구독이 이어진다', e.subscription);
  // 다시 바꿔서 이번에는 시작됨
  w.google.sub('new2', await w.tag(s), 'g.single', { status: 'pending', linkedRef: 'old', payments: [], lastPaymentId: '' });
  await w.buy(s, 'google', 'g.single', 'new2', 'calc2');
  Object.assign(w.google.rows.get('new2'), { status: 'active', payments: [{ id: 'new2-0', at: w.clock.t, paid: true }], lastPaymentId: 'new2-0' });
  await w.push({ id: 'c3', kind: 'sub', ref: 'new2' });
  e = await w.ent(s);
  ok(!e.access.all && e.access.subjects.join() === 'calc2' && e.subscription.plan === 'single_monthly', '실제로 시작되면 그때 바뀐다', e.subscription);
  await w.close();
}

async function testTakeover() {
  section('애플: 끝난 뒤 다른 계정이 다시 구독');
  const w = await world({ config: { invite: INVITING } });
  const [a, b, c] = await Promise.all([1, 2, 3].map(() => w.student()));
  const [ta, tb] = [await w.tag(a), await w.tag(b)];
  const buy = (s) => w.buy(s, 'apple', 'a.all', appleJws('2000'));
  w.apple.sub('2000', ta, 'a.all', { needsAck: false });
  await buy(a);
  // 살아 있는 동안: 다른 계정에서 상품을 바꿔도 옮기지 않는다
  w.clock.t += 5 * DAY;
  // 살아 있는 동안 다른 계정의 표시로 상품을 바꾼 구독은, 이어서 갱신돼도 원래 주인 것이다
  const d = await w.student();
  w.apple.sub('2100', await w.tag(d), 'a.all', { needsAck: false });
  await w.buy(d, 'apple', 'a.all', appleJws('2100'));
  const note = (id, ref) => w.call('POST', '/api/billing/apple/notifications', { signedPayload: JSON.stringify({ id, ...JSON.parse(appleJws(ref)) }) });
  w.clock.t += DAY;
  w.apple.again('2100', tb, w.clock.t, 'a.single');
  await note('s1', '2100');
  const t0 = w.clock.t;
  w.clock.t = w.apple.rows.get('2100').endsAt + 1000;
  w.apple.renew('2100');
  await note('s2', '2100');
  ok((await w.ent(d)).access.source === 'subscription' && (await w.ent(b)).access.source === 'none', '끊기지 않은 갱신은 표시가 바뀌었어도 옮기지 않는다');
  w.clock.t = t0;
  const row = w.apple.rows.get('2000');
  const before = structuredClone(row);
  w.apple.again('2000', tb, w.clock.t, 'a.single');
  ok((await buy(b)).code === 'other_account' && (await w.ent(a)).access.source === 'subscription' && (await w.ent(b)).access.source === 'none', '살아 있는 동안에는 옮기지 않는다');
  w.apple.rows.set('2000', Object.assign(before, { payments: row.payments.slice(0, 1) })); // 되돌려 놓고
  await w.push({ id: 'z0', kind: 'none' });
  const end = before.endsAt;
  Object.assign(before, { status: 'expired', autoRenew: false });
  await w.to(end + 5 * DAY);
  ok((await w.ent(a)).access.source === 'none', '앞 계정의 구독이 끝났다');
  w.apple.again('2000', tb);
  ok((await buy(c)).code === 'other_account', '표시가 다른 제3의 계정은 못 가져간다');
  const r = await buy(b);
  ok(r.status === 200 && r.json.access.source === 'subscription' && r.json.access.until === before.endsAt, '끝난 뒤 새로 결제한 계정이 주인이 된다', r.json);
  ok((await w.ent(a)).access.source === 'none' && (await buy(a)).code === 'other_account', '앞 계정에는 열리지 않는다');
  const inv = async (s) => (await w.call('GET', '/api/invites', undefined, s)).json.tickets;
  const paid = w.ledger('payment');
  ok((await inv(a)).total >= 1 && (await inv(b)).total === 1 && paid.some((x) => x.uid === a.id && x.payId === 'apple:2000-0') && paid.filter((x) => x.uid === b.id).length === 1, '옛 결제와 초대권은 옛 주인에게 남는다', [await inv(a), await inv(b), paid]);
  w.apple.renew('2000');
  await w.call('POST', '/api/billing/apple/notifications', { signedPayload: JSON.stringify({ id: 'n1', ...JSON.parse(appleJws('2000')) }) });
  ok((await w.ent(b)).access.until === before.endsAt && (await inv(b)).total === 2 && (await w.ent(a)).access.source === 'none', '그 뒤 갱신은 새 주인 것');
  // 옛 결제가 늦게 환불돼도 새 주인은 그대로
  before.payments[0].refundedAt = w.clock.t;
  const had = (await inv(a)).total;
  await w.call('POST', '/api/billing/apple/notifications', { signedPayload: JSON.stringify({ id: 'n2', ...JSON.parse(appleJws('2000')) }) });
  ok((await inv(a)).total === had - 1 && (await inv(b)).total === 2 && (await w.ent(b)).access.source === 'subscription', '옛 결제의 환불은 옛 주인에게만 닿는다', [had, await inv(a), await inv(b)]);
  await w.restart();
  ok((await w.ent(b)).access.source === 'subscription' && (await w.metrics('2027-04')).subscribers.total === 2, '다시 켜도 같고, 주인이 바뀐 구독은 한 사람으로 센다 (다른 구독자 한 명 더)', (await w.metrics('2027-04')).subscribers);
  await w.close();
}

async function testSelfInvite() {
  section('자기 초대');
  const w = await world({ config: { invite: { ...INVITING, ticketsPerMonthlyPayment: 5 } } });
  const a = await w.student();
  await buyAll(w, a, 'ta');
  const rewards = async () => (await w.call('GET', '/api/invites', undefined, a)).json.rewards;
  const friend = async (n) => {
    const f = await w.student('친구');
    await w.phone(f, `0106000000${n}`);
    const r = await w.call('POST', '/api/invites/redeem', { code: (await link(w, a)).code, subjectId: 'calc2' }, f);
    if (r.status !== 200) throw new Error(r.text);
    w.clock.t += 1000;
    return f;
  };
  const pay = async (f, ref) => { w.google.sub(ref, await w.tag(f), 'g.single'); await w.buy(f, 'google', 'g.single', ref, 'calc2'); await w.settle(); };
  const f1 = await friend(1);
  await pay(f1, 'p1');
  ok((await rewards())[0].status === 'granted', '다른 사람이면 보상한다');
  await w.phone(a, '01060000001');
  ok((await rewards())[0].status === 'revoked', '나중에 같은 번호로 밝혀지면 보상을 취소한다', await rewards());
  const f2 = await friend(2);
  await w.phone(f2, '01060000001');
  await pay(f2, 'p2');
  ok((await rewards()).length === 1, '결제하기 전에 같은 번호가 됐으면 보상이 없다', await rewards());
  await w.close();
}

async function testKeyGuess() {
  section('관리자 키 찍어 맞히기');
  const mk = () => createContentApi({ store: {}, adminKey: '482913', log: () => {} });
  const api = mk();
  const ask = (x, ip, key, teacher) => { try { x.checkKey({ socket: { remoteAddress: '127.0.0.1' }, headers: { 'cf-connecting-ip': ip, 'x-admin-key': key, teacher } }, new URL('http://x/')); return 200; } catch (e) { return e.status; } };
  if (api.setTeacherOf) api.setTeacherOf((req) => req.headers.teacher || null);
  ok(ask(api, '192.0.2.1', '482913') === 200, '맞는 키');
  let open = 0;
  for (let i = 0; i < 300; i++) if (ask(api, `10.9.${i >> 8}.${i & 255}`, `${100000 + i}`) === 401) open++;
  ok(open <= 50, '주소를 바꿔 가며 찍어도 모두 합쳐 막는다', open);
  ok(ask(api, '10.200.0.1', '482913') === 429, '막힌 동안 처음 보는 주소는 맞는 키도 기다려야 한다');
  ok(ask(api, '192.0.2.1', '482913') === 200 && ask(api, '10.200.0.2', '482913', 'teacher1') === 200, '키를 쓴 적이 있는 주소와 로그인한 선생님은 잠기지 않는다');
  open = 0;
  for (let i = 0; i < 40; i++) if (ask(api, `10.8.0.${i}`, 'bad', 'teacher2') === 401) open++;
  ok(open === 10 && ask(api, '10.200.0.3', '482913', 'teacher1') === 200, '로그인한 요청은 계정마다 따로 센다', open);
  const six = mk();
  open = 0;
  for (let i = 0; i < 30; i++) if (ask(six, `2001:db8:1:2::${i.toString(16)}`, 'bad') === 401) open++;
  ok(open === 10, 'IPv6 끝자리를 바꿔도 한 사람', open);
}

async function testProxyWarning() {
  section('터널 설정을 빠뜨림');
  const w = await world({ books: false });
  const status = async () => (await w.call('GET', '/api/admin/billing/status', undefined, w.teacher, { 'X-Admin-Key': KEY })).json;
  ok(JSON.stringify((await status()).warnings) === '[]', '설정이 맞으면 알릴 것이 없다', (await status()).warnings);
  process.env.TRUST_PROXY = '';
  await w.call('GET', '/api/billing/plans');
  await w.call('GET', '/api/billing/plans');
  const got = await status();
  process.env.TRUST_PROXY = 'cloudflare';
  ok(got.warnings && got.warnings.some((x) => x.includes('TRUST_PROXY')) && w.logs.filter((x) => x.includes('TRUST_PROXY')).length === 1, '머리말이 오는데 설정이 없으면 준비 상태와 로그(한 번)로 알린다', [got, w.logs]);
  await w.close();
}

async function testFiles() {
  section('원장 파일과 상태 파일');
  let w = await world({ config: { invite: INVITING } });
  const dir = w.dir;
  const s = await w.student();
  await buyAll(w, s, 't1');
  await w.call('POST', '/api/billing/subject', { subjectId: 'calc2' }, s);
  const f = path.join(dir, 'billing.json');
  const L = path.join(dir, 'billing-ledger.jsonl');
  const seqs = () => w.rows().map((x) => x.seq);
  const whole = () => seqs().every((x, i) => x === i + 1);
  ok(whole() && w.disk().seq === seqs().length && w.disk().ledger.length < seqs().length, '원장은 따로 쌓이고 상태 파일에는 방금 것만 있다', [seqs().length, w.disk().ledger.length]);
  const bytes = fs.readFileSync(L);
  await w.student();
  ok(fs.readFileSync(L).subarray(0, bytes.length).equals(bytes), '원장은 뒤에 붙이기만 한다');

  // 바뀐 것이 없으면 쓰지 않는다
  let writes = 0;
  const real = fs.promises.rename;
  await w.push({ id: 'q0', kind: 'sub', ref: 't1' });
  await w.set({ signupCoupon: { months: 1 } });
  fs.promises.rename = (a, b) => { if (String(b) === f) writes++; return real(a, b); };
  for (let i = 0; i < 3; i++) { await w.ent(s); await w.push({ id: `q${i + 1}`, kind: 'sub', ref: 't1' }); await w.set({ signupCoupon: { months: 1 } }); }
  await w.to(w.clock.t + 2 * DAY);
  ok(writes === 0, '바뀐 것이 없으면 상태 파일을 다시 쓰지 않는다 (알림·정기 확인·같은 설정)', writes);
  fs.promises.rename = real;

  // 도중에 꺼짐: 상태는 저장됐는데 원장에 못 붙였거나 반만 붙음
  w.teacher2 = await w.student();
  await w.close();
  let raw = fs.readFileSync(L, 'utf8');
  const count = raw.trim().split('\n').length;
  const cut = (n, tail) => fs.writeFileSync(L, `${raw.trim().split('\n').slice(0, -n).join('\n')}\n${tail}`);
  cut(1, '{"seq":');
  w = await world({ dir, books: false });
  ok(seqs().slice(0, count).every((x, i) => x === i + 1) && whole(), '반만 적힌 줄은 버리고 상태 파일에 남은 것으로 채운다', seqs().slice(-5));
  await w.close();

  // 상태 파일이 깨져 앞의 것으로 되살림: 원장이 앞서 있다
  raw = fs.readFileSync(L, 'utf8');
  const users = JSON.parse(fs.readFileSync(f, 'utf8'));
  fs.writeFileSync(f, '{"x"');
  w = await world({ dir, books: false, at: '2027-03-12T12:00:00' });
  const back = w.ledger('rollback');
  ok(fs.readFileSync(L, 'utf8').startsWith(raw) && back.length === 1 && back[0].to === users.seq && whole(), '되살리면 원장은 지우지 않고, 상태에 없는 구간을 적어 둔다', [back, users.seq]);
  const { computeMetrics } = require('../billing/metrics');
  const m1 = computeMetrics([{ seq: 1, t: 5, type: 'coupon_issued', uid: 'u', couponId: 'c1' }, { seq: 2, t: 6, type: 'coupon_issued', uid: 'v', couponId: 'c2' }, { seq: 3, t: 7, type: 'rollback', from: 2, to: 2 }, { seq: 4, t: 8, type: 'coupon_issued', uid: 'v', couponId: 'c3' }], '1970-01', 10);
  ok(m1.coupons.issued === 2, '되살리며 빠진 구간은 숫자에서 세지 않는다', m1.coupons);
  ok((await w.call('GET', '/api/admin/billing/status', undefined, w.teacher, { 'X-Admin-Key': KEY })).json.warnings.some((x) => x.includes('.bak')), '되살린 것을 준비 상태에서 알린다');
  await w.close();

  // 원장을 잃음: 이용은 계속되고 빠진 구간을 적는다
  const seq = JSON.parse(fs.readFileSync(f, 'utf8')).seq;
  fs.rmSync(L);
  w = await world({ dir, books: false });
  const gap = w.ledger('gap');
  ok(gap.length === 1 && gap[0].from === 1 && gap[0].to <= seq && (await w.ent(w.teacher)).access.all, '원장이 없어져도 켜지고 빠진 구간을 적는다', gap);
  await w.close();

  section('결제 기록을 잃음');
  for (const x of ['billing.json', 'billing.json.bak']) fs.rmSync(path.join(dir, x), { force: true });
  let e = null;
  try { await world({ dir, books: false }); } catch (x) { e = x; }
  ok(e && e.code === 'STORE_UNREADABLE' && !fs.existsSync(f), '비밀값과 원장은 있는데 상태 파일이 없으면 멈춘다', e && e.message);
  // 비밀값만 잃음: 휴대폰 기록과 어긋나므로 새로 만들지 않는다
  const other = newDir();
  w = await world({ dir: other, books: false });
  await w.phone(await w.student(), '01012344321');
  await w.close();
  fs.rmSync(path.join(other, 'billing-keys', 'server-secret.txt'));
  w = await world({ dir: other, books: false, noSms: true, noStores: true });
  const st = (await w.call('GET', '/api/admin/billing/status', undefined, w.teacher, { 'X-Admin-Key': KEY })).json;
  ok(!fs.existsSync(path.join(other, 'billing-keys', 'server-secret.txt')) && st.sms.missing.some((x) => x.includes('server-secret')), '비밀값만 없어졌으면 새로 만들지 않고 알린다', st);
  await w.close();
}

async function testPartialDebt() {
  section('일부 쓴 보상의 환불');
  const w = await world({ at: '2027-03-03T12:00:00', config: { invite: { ...INVITING, ticketsPerMonthlyPayment: 5 } } });
  const a = await w.student();
  await buyAll(w, a, 'ta');
  const friends = [];
  for (let i = 0; i < 3; i++) {
    const f = await w.student('친구');
    await w.phone(f, `0107000000${i}`);
    await w.call('POST', '/api/invites/redeem', { code: (await link(w, a)).code, subjectId: 'calc2' }, f);
    friends.push(f);
  }
  const pay = async (i) => { w.google.sub(`f${i}`, await w.tag(friends[i]), 'g.single'); await w.buy(friends[i], 'google', 'g.single', `f${i}`, 'calc2'); await w.settle(); };
  const refund = async (i) => { w.google.rows.get(`f${i}`).status = 'expired'; await w.push({ id: `rf${i}`, kind: 'voided', productKind: 'sub', ref: `f${i}`, orderId: `f${i}-0`, at: w.clock.t }); await w.settle(); };
  Object.assign(w.google.rows.get('ta'), { status: 'canceled', autoRenew: false });
  await w.push({ id: 'can', kind: 'sub', ref: 'ta' });
  await w.to('2027-04-05T12:00:00');
  await pay(0);
  let e = await w.ent(a);
  ok(e.access.source === 'credit' && e.access.until === addMonths(w.clock.t, 1), '구독이 없으면 이용권으로 받아 바로 쓴다', e.access);
  await w.to('2027-04-15T12:00:00');
  await refund(0);
  ok((await w.ent(a)).access.source === 'none', '환불되면 남은 이용권은 거둔다');
  await w.to('2027-04-16T12:00:00');
  await pay(1);
  e = await w.ent(a);
  ok(e.access.until === addMonths(w.clock.t, 1) - 10 * DAY, '이미 쓴 열흘은 다음 보상에서 뺀다', new Date(e.access.until).toISOString());
  await w.to('2027-04-18T12:00:00');
  await refund(1);
  await pay(2);
  e = await w.ent(a);
  ok(e.access.until === addMonths(w.clock.t, 1) - 12 * DAY, '그것마저 환불되면 갚은 것까지 다시 빚이 된다', new Date(e.access.until).toISOString());
  await w.close();
}

async function testLateOrder() {
  section('늦게 확인된 옛 주문 · 끝난 결제의 확인 표시');
  const w = await world();
  const s = await w.student();
  w.google.sub('t1', await w.tag(s), 'g.single');
  await w.buy(s, 'google', 'g.single', 't1', 'calc2');
  await w.call('POST', '/api/billing/subject', { subjectId: 'phys' }, s);
  const row = w.google.rows.get('t1');
  row.payments.unshift({ id: 'older', at: row.startAt - 30 * DAY, paid: true });
  await w.push({ id: 'l1', kind: 'sub', ref: 't1' });
  let e = await w.ent(s);
  ok(e.access.subjects.join() === 'calc2' && e.subscription.nextSubjectId === 'phys', '옛 주문이 늦게 확인돼도 과목이 미리 바뀌지 않는다', e.subscription);
  w.google.renew('t1');
  await w.push({ id: 'l2', kind: 'sub', ref: 't1' });
  e = await w.ent(s);
  ok(e.access.subjects.join() === 'phys' && !e.subscription.nextSubjectId, '진짜 갱신에는 바뀐다', e.subscription);

  const u = await w.student();
  w.google.ackDown = true;
  w.google.sub('t2', await w.tag(u), 'g.all');
  await w.buy(u, 'google', 'g.all', 't2');
  await w.to(w.clock.t + 11 * 60000);
  w.google.ackDown = false;
  await w.to(w.clock.t + 11 * 60000);
  ok(w.google.acked.includes('t2'), '살아 있는 결제는 다시 확인 표시를 한다');
  w.google.ackDown = true;
  w.google.sub('t3', await w.tag(u), 'g.all');
  await w.buy(u, 'google', 'g.all', 't3');
  Object.assign(w.google.rows.get('t3'), { status: 'expired', endsAt: w.clock.t });
  w.google.rows.get('t3').payments[0].refundedAt = w.clock.t;
  await w.push({ id: 'l3', kind: 'sub', ref: 't3' });
  const calls = w.google.calls;
  for (let i = 0; i < 12; i++) await w.to(w.clock.t + 11 * 60000);
  ok(w.google.calls - calls <= 1, '환불된 결제는 확인 표시 때문에 계속 묻지 않는다', w.google.calls - calls);
  await w.close();
}

async function testStoreAway() {
  section('스토어가 답하지 않음');
  let w = await world();
  const s = await w.student();
  await buyAll(w, s, 't1');
  const end = w.google.rows.get('t1').endsAt;
  await w.to(end - 1000);
  w.google.down = true;
  await w.to(end + 2 * DAY + 23 * 3600000);
  ok((await w.ent(s)).access.all, '확인이 안 되면 자동 갱신 구독자를 사흘까지는 닫지 않는다');
  await w.to(end + 3 * DAY);
  ok(!(await w.ent(s)).access.all, '사흘이 지나면 닫는다');
  await w.close();

  w = await world({ config: { signupCoupon: { from: '2027-04-01' }, invite: { ...INVITING, ticketsPerMonthlyPayment: 5 } } });
  const [a, b, c] = await Promise.all([1, 2, 3].map(() => w.student()));
  await buyAll(w, a, 'g1');
  w.apple.sub('a1', await w.tag(b), 'a.all', { needsAck: false });
  await w.buy(b, 'apple', 'a.all', appleJws('a1'));
  Object.assign(w.apple.rows.get('a1'), { status: 'canceled', autoRenew: false });
  let free;
  w.google.hang = new Promise((r) => { free = r; });
  w.clock.t = kst('2027-03-31T12:00:00');
  w.billing.tick();
  await sleep(200);
  w.clock.t = kst('2027-04-01T00:01:00');
  w.billing.tick();
  await sleep(200);
  const coupons = w.ledger('coupon_issued').map((x) => x.uid);
  ok(coupons.includes(c.id), '한 스토어가 멈춰 있어도 쿠폰은 제때 준다', coupons);
  ok((await w.ent(b)).subscription.status === 'canceled', '다른 스토어의 확인도 밀리지 않는다', (await w.ent(b)).subscription);
  w.google.hang = null;
  free();
  await w.settle();
  await w.close();

  w = await world();
  const d = await w.student();
  const slowUsers = await Promise.all(Array.from({ length: 6 }, () => w.student()));
  for (const [i, u] of slowUsers.entries()) await buyAll(w, u, `s${i}`);
  await w.call('POST', '/api/coupon/use', {}, d);
  w.google.hang = new Promise((r) => { free = r; });
  await w.set({ signupCoupon: { enabled: false } });
  w.clock.t = kst('2027-04-09T09:00:00');
  w.billing.tick();
  await sleep(100);
  w.google.hang = null;
  free();
  await w.settle();
  ok((await w.ent(slowUsers[5])).access.all, '밀린 확인은 풀리면 이어진다');
  await w.close();
}

async function testInviteCaps() {
  section('초대 코드 가입 수 · 초대장 만들기 횟수');
  const w = await world({ books: false, config: { invite: { ...INVITING, ticketsPerMonthlyPayment: 5 } } });
  const a = await w.student();
  await buyAll(w, a, 'ta');
  const inv = await link(w, a);
  let n = 0;
  const join = () => w.call('POST', '/api/auth/signup', { role: 'student', loginId: `many${++n}`, password: 'pass-word-1', name: '학생', studentCode: inv.code.toLowerCase(), grades: ['대학생'] });
  const r = await Promise.all([1, 2, 3, 4, 5].map(join));
  ok(r.filter((x) => x.status === 200).length === 3 && r.filter((x) => x.status === 403 && x.json.error === '이미 여러 번 쓰인 초대장이에요').length === 2, '초대 코드 하나로 셋까지만 가입한다 (동시에 와도)', r.map((x) => [x.status, x.json.error]));
  const chk = await w.call('POST', '/api/auth/signup-code', { code: inv.code });
  ok(chk.status === 403 && chk.code === 'invite_full' && (await w.call('POST', '/api/auth/signup-code', { code: 'T-UNIV' })).status === 200, '코드 확인 화면에서도 알려 주고, 추천코드는 그대로다', chk.json);
  ok((await w.call('GET', `/api/invites/code/${inv.code}`)).json.valid === true, '무료 이용에는 아직 쓸 수 있다');
  await w.call('DELETE', `/api/invites/${inv.id}`, undefined, a);
  for (let i = 0; i < 4; i++) await link(w, a);
  const again = await link(w, a); // 취소한 초대권으로 다시 만든 링크도 섞여 있다
  const codes = (await w.call('GET', '/api/invites', undefined, a)).json.invites.map((x) => x.code);
  const full = (await Promise.all(codes.map((code) => w.call('POST', '/api/auth/signup-code', { code })))).filter((x) => x.code === 'invite_full').length;
  ok(again && codes.length === 5 && full === 1, '취소하고 다시 만들어도 가입 수는 이어서 센다', [codes.length, full]);
  await w.call('DELETE', `/api/invites/${again.id}`, undefined, a);
  w.clock.t += DAY + 1000;
  let made = 0;
  let last;
  for (let i = 0; i < 60; i++) {
    last = await w.call('POST', '/api/invites', {}, a);
    if (last.status !== 200) break;
    made++;
    const x = await w.call('DELETE', `/api/invites/${last.json.invite.id}`, undefined, a);
    if (x.status !== 200) { last = x; break; }
  }
  ok(last.status === 429 && last.code === 'too_many' && made >= 5 && made <= 20, '초대장을 끝없이 만들고 취소할 수 없다', [made, last.json]);
  w.clock.t += DAY + 1000;
  ok((await w.call('POST', '/api/invites', {}, a)).status === 200, '시간이 지나면 다시 된다');
  await w.close();
}

// ───────────────────────── 스토어 연결부 ─────────────────────────
async function testGoogleAdapter() {
  section('구글 연결부 (가짜 fetch)');
  const { privateKey, publicKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
  const pem = privateKey.export({ type: 'pkcs8', format: 'pem' });
  const calls = [];
  const replies = {};
  const fetchImpl = async (url, opts) => {
    calls.push({ url, method: opts.method, body: opts.body, auth: opts.headers && opts.headers.Authorization });
    const hit = Object.keys(replies).sort((x, y) => y.length - x.length).find((k) => url.includes(k));
    const [status, json] = hit ? (typeof replies[hit] === 'function' ? replies[hit](url) : replies[hit]) : [404, {}];
    return { status, text: async () => JSON.stringify(json) };
  };
  const t0 = Date.parse('2027-03-10T00:00:00Z');
  const g = createGoogleStore({ clientEmail: 'svc@test', privateKey: pem, packageName: 'com.test.app', push: { audience: 'aud', email: 'push@test' }, fetchImpl, now: () => t0 });
  replies['oauth2.googleapis.com/token'] = [200, { access_token: 'at', expires_in: 3600 }];
  const base = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/com.test.app';
  const subBody = {
    subscriptionState: 'SUBSCRIPTION_STATE_ACTIVE', startTime: '2027-02-10T00:00:00Z', etag: 'E', acknowledgementState: 'ACKNOWLEDGEMENT_STATE_PENDING', linkedPurchaseToken: 'old',
    externalAccountIdentifiers: { obfuscatedExternalAccountId: 'TAG' },
    lineItems: [{ productId: 'g.all', expiryTime: '2027-04-10T00:00:00Z', latestSuccessfulOrderId: 'GPA.1..0', autoRenewingPlan: { autoRenewEnabled: true }, offerDetails: { basePlanId: 'monthly' } }],
  };
  replies['/purchases/subscriptionsv2/tokens/tok%2F1'] = [200, subBody];
  replies['/orders/GPA.1'] = [200, { state: 'PROCESSED', createTime: '2027-02-10T00:00:00Z', total: { units: '1' } }];
  replies['/orders/GPA.1..0'] = [200, { state: 'PROCESSED', createTime: '2027-03-10T00:00:00Z', total: { units: '0', nanos: 0 } }];
  let s = await g.fetchSubscription('tok/1', new Map());
  ok(calls.some((c) => c.url === `${base}/purchases/subscriptionsv2/tokens/tok%2F1` && c.auth === 'Bearer at'), '구독 주소', calls.map((c) => c.url));
  ok(s.status === 'active' && s.basePlanId === 'monthly' && s.linkedRef === 'old' && s.accountTag === 'TAG' && s.needsAck && !s.test && s.endsAt === Date.parse('2027-04-10T00:00:00Z'), '구독 내용', s);
  ok(s.payments.length === 2 && s.payments[0].id === 'GPA.1' && s.payments[0].paid === true && s.payments[1].paid === false, '놓친 갱신을 되찾고 0원 주문은 결제로 세지 않는다', s.payments);
  replies['/orders/GPA.1..0'] = [200, { state: 'REFUNDED', orderHistory: { refundEvent: { eventTime: '2027-03-11T00:00:00Z' } } }];
  subBody.lineItems[0].autoRenewingPlan = {};
  subBody.testPurchase = {};
  s = await g.fetchSubscription('tok/1', new Map([['GPA.1', { paid: true }]]));
  ok(s.status === 'canceled' && s.test && s.payments.length === 1 && s.payments[0].refundedAt === Date.parse('2027-03-11T00:00:00Z'), '자동 갱신을 끄면 해지, 환불된 주문, 시험 결제', s);
  replies['/orders/GPA.1..0'] = [403, {}];
  s = await g.fetchSubscription('tok/1', new Map([['GPA.1', { paid: true }]]));
  ok(s.payments[0].paid === null, '주문을 볼 권한이 없으면 냈다고 치지 않는다');
  replies['/purchases/productsv2/tokens/p1'] = [200, { orderId: 'GPA.9', purchaseCompletionTime: '2027-03-09T00:00:00Z', purchaseStateContext: { purchaseState: 'PURCHASED' }, acknowledgementState: 'ACKNOWLEDGEMENT_STATE_PENDING', productLineItem: [{ productId: 'g.sem', productOfferDetails: { consumptionState: 'CONSUMPTION_STATE_YET_TO_BE_CONSUMED' } }] }];
  replies['/orders/GPA.9'] = [200, { state: 'PROCESSED', total: { units: '3' } }];
  s = await g.fetchProduct('p1', new Map());
  ok(s.status === 'paid' && s.productId === 'g.sem' && s.payments[0].paid && s.payments[0].at === Date.parse('2027-03-09T00:00:00Z') && !s.consumed, '한 번 결제', s);
  replies[':acknowledge'] = [200, {}];
  replies[':consume'] = [200, {}];
  replies[':defer'] = [200, { itemExpiryTimeDetails: [{ expiryTime: '2027-05-10T00:00:00Z' }] }];
  await g.acknowledge('sub', 'g.all', 't');
  await g.acknowledge('once', 'g.sem', 't');
  await g.consume('g.sem', 't');
  const end = await g.extend('t', { etag: 'E', ms: 30 * DAY });
  const posts = calls.filter((c) => c.method === 'POST' && c.url.startsWith(base)).map((c) => c.url.slice(base.length));
  ok(posts.join() === '/purchases/subscriptions/g.all/tokens/t:acknowledge,/purchases/products/g.sem/tokens/t:acknowledge,/purchases/products/g.sem/tokens/t:consume,/purchases/subscriptionsv2/tokens/t:defer', '확인 · 마감 · 미루기 주소', posts);
  ok(calls.find((c) => c.url.includes(':defer')).body === '{"deferralContext":{"etag":"E","deferDuration":"2592000s"}}' && end === Date.parse('2027-05-10T00:00:00Z'), '미루기 본문');
  replies['/purchases/voidedpurchases'] = (url) => [200, url.includes('token=n2') ? { voidedPurchases: [{ orderId: 'B', voidedTimeMillis: '2' }] } : { voidedPurchases: [{ orderId: 'A', voidedTimeMillis: '1' }], tokenPagination: { nextPageToken: 'n2' } }];
  ok((await g.listVoided(0)).map((x) => x.orderId).join() === 'A,B' && calls.some((c) => c.url.includes('voidedpurchases?type=1')), '환불 목록 (여러 쪽)');
  const err = async (st) => { replies['/tokens/bad'] = [st, {}]; try { await g.fetchSubscription('bad'); return 'ok'; } catch (e) { return `${e.kind}|${/bad/.test(e.message)}`; } };
  ok(await err(404) === 'not_found|false' && await err(410) === 'not_found|false' && await err(400) === 'refused|false' && await err(403) === 'unavailable|false' && await err(500) === 'unavailable|false', '오류 구분, 오류 글에 토큰을 넣지 않는다');
  // 실시간 알림 서명
  replies['oauth2/v3/certs'] = [200, { keys: [{ ...publicKey.export({ format: 'jwk' }), kid: 'k1', alg: 'RS256' }] }];
  const jwt = (claims, key = privateKey) => {
    const h = `${Buffer.from('{"alg":"RS256","kid":"k1"}').toString('base64url')}.${Buffer.from(JSON.stringify({ iss: 'https://accounts.google.com', aud: 'aud', email: 'push@test', email_verified: true, iat: t0 / 1000, exp: t0 / 1000 + 3600, ...claims })).toString('base64url')}`;
    return `Bearer ${h}.${crypto.sign('RSA-SHA256', Buffer.from(h), key).toString('base64url')}`;
  };
  const pushOk = async (h) => { try { await g.verifyPush(h); return true; } catch (_) { return false; } };
  const stranger = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey;
  ok(await pushOk(jwt({})), '구글이 서명한 알림은 받는다');
  ok(!(await pushOk(jwt({ aud: 'x' }))) && !(await pushOk(jwt({ email: 'x@test' }))) && !(await pushOk(jwt({ exp: 1 }))) && !(await pushOk(jwt({}, stranger))) && !(await pushOk('')), '다른 곳·다른 계정·지난 것·가짜 서명은 거절');
  const msg = (n) => ({ message: { messageId: '7', data: Buffer.from(JSON.stringify({ packageName: 'com.test.app', eventTimeMillis: '5', ...n })).toString('base64') } });
  const v = g.parsePush(msg({ voidedPurchaseNotification: { purchaseToken: 'T', orderId: 'O', productType: 2, refundType: 1 } }));
  ok(v.kind === 'voided' && v.productKind === 'once' && v.orderId === 'O' && !v.partial && g.parsePush(msg({ subscriptionNotification: { purchaseToken: 'T' } })).kind === 'sub', '알림 내용', v);
  let other = false;
  try { g.parsePush(msg({ packageName: 'x' })); } catch (_) { other = true; }
  ok(other, '다른 앱의 알림은 거절');
}

// 시험용 인증서를 만드는 작은 DER 도구
const der = (tag, ...parts) => {
  const body = Buffer.concat(parts);
  const len = body.length < 128 ? Buffer.from([body.length]) : body.length < 256 ? Buffer.from([0x81, body.length]) : Buffer.from([0x82, body.length >> 8, body.length & 255]);
  return Buffer.concat([Buffer.from([tag]), len, body]);
};
const oid = (s) => {
  const [a, b, ...rest] = s.split('.').map(Number);
  const out = [a * 40 + b];
  for (let v of rest) { const x = [v & 127]; while ((v = Math.floor(v / 128))) x.unshift((v & 127) | 128); out.push(...x); }
  return der(6, Buffer.from(out));
};
const nameOf = (cn) => der(0x30, der(0x31, der(0x30, oid('2.5.4.3'), der(0x0c, Buffer.from(cn)))));
const utc = (t) => der(0x17, Buffer.from(new Date(t).toISOString().replace(/\.\d+Z/, 'Z').replace(/[-:T]/g, '').slice(2)));
function makeCert({ cn, issuer, key, signer, ca, oids = [], from, to }) {
  const alg = der(0x30, oid('1.2.840.10045.4.3.2'));
  const exts = [der(0x30, oid('2.5.29.19'), der(1, Buffer.from([255])), der(4, der(0x30, ...(ca ? [der(1, Buffer.from([255]))] : [])))), ...oids.map((o) => der(0x30, oid(o), der(4, der(5))))];
  const tbs = der(0x30, der(0xa0, der(2, Buffer.from([2]))), der(2, Buffer.from([1 + (dirNo++ % 100)])), alg, nameOf(issuer), der(0x30, utc(from), utc(to)), nameOf(cn), key.publicKey.export({ type: 'spki', format: 'der' }), der(0xa3, der(0x30, ...exts)));
  return der(0x30, tbs, alg, der(3, Buffer.from([0]), crypto.sign('sha256', tbs, signer.privateKey)));
}

async function testAppleAdapter() {
  section('애플 연결부 (시험 인증서 · 가짜 fetch)');
  const t0 = Date.parse('2027-03-10T00:00:00Z');
  const ec = () => crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const [rootK, midK, leafK, apiK] = [ec(), ec(), ec(), ec()];
  const span = { from: t0 - 300 * DAY, to: t0 + 300 * DAY };
  const LEAF = '1.2.840.113635.100.6.11.1';
  const MID = '1.2.840.113635.100.6.2.1';
  const root = makeCert({ cn: 'R', issuer: 'R', key: rootK, signer: rootK, ca: true, ...span });
  const mid = makeCert({ cn: 'M', issuer: 'R', key: midK, signer: rootK, ca: true, oids: [MID], ...span });
  const leaf = makeCert({ cn: 'L', issuer: 'M', key: leafK, signer: midK, oids: [LEAF], ...span });
  const rootSha256 = crypto.createHash('sha256').update(root).digest('hex').toUpperCase();
  const jws = (body, { chain = [leaf, mid, root], key = leafK, alg = 'ES256' } = {}) => {
    const h = `${Buffer.from(JSON.stringify({ alg, x5c: chain.map((c) => c.toString('base64')) })).toString('base64url')}.${Buffer.from(JSON.stringify({ signedDate: t0, ...body })).toString('base64url')}`;
    return `${h}.${crypto.sign('sha256', Buffer.from(h), { key: key.privateKey, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
  };
  const verify = createAppleVerifier({ rootSha256, now: () => t0 });
  const bad = (x, v = verify) => { try { v(x); return false; } catch (e) { return e.kind === 'invalid'; } };
  ok(verify(jws({ a: 1 })).a === 1, '바른 사슬과 서명은 통과');
  ok(bad(jws({ a: 1 }), createAppleVerifier({ now: () => t0 })), '애플 루트가 아니면 거절 (기본값은 진짜 애플 루트 지문)');
  const tampered = jws({ a: 1 }).split('.');
  tampered[1] = Buffer.from(JSON.stringify({ signedDate: t0, a: 2 })).toString('base64url');
  ok(bad(tampered.join('.')) && bad(jws({}, { key: ec() })) && bad(jws({}, { alg: 'none' })), '고친 내용 · 다른 키 · alg none 거절');
  const plainLeaf = makeCert({ cn: 'L', issuer: 'M', key: leafK, signer: midK, ...span });
  const strayLeaf = makeCert({ cn: 'L', issuer: 'M', key: leafK, signer: ec(), oids: [LEAF], ...span });
  const plainMid = makeCert({ cn: 'M', issuer: 'R', key: midK, signer: rootK, ca: true, ...span });
  const oldLeaf = makeCert({ cn: 'L', issuer: 'M', key: leafK, signer: midK, oids: [LEAF], from: t0 - 300 * DAY, to: t0 - DAY });
  ok(bad(jws({}, { chain: [plainLeaf, mid, root] })) && bad(jws({}, { chain: [strayLeaf, mid, root] })) && bad(jws({}, { chain: [leaf, plainMid, root] })) && bad(jws({}, { chain: [oldLeaf, mid, root] })) && bad(jws({}, { chain: [leaf, mid] })), '쓰임새 표시 · 발급자 · 기간 · 사슬 길이를 본다');
  ok(bad(jws({ signedDate: t0 + DAY })), '앞날에 서명한 것은 거절');

  const calls = [];
  const replies = {};
  const fetchImpl = async (url, opts) => {
    calls.push({ url, method: opts.method, body: opts.body, auth: opts.headers.Authorization });
    const hit = Object.keys(replies).find((k) => url.includes(k));
    return { status: hit ? 200 : 404, text: async () => JSON.stringify(hit ? replies[hit] : {}) };
  };
  const a = createAppleStore({ privateKey: apiK.privateKey.export({ type: 'pkcs8', format: 'pem' }), keyId: 'KID', issuerId: 'ISS', bundleId: 'com.test.app', appAppleId: '42', verify, fetchImpl, now: () => t0 });
  const tx = (more = {}) => jws({ bundleId: 'com.test.app', environment: 'Production', transactionId: '2', originalTransactionId: '1', productId: 'a.all', type: 'Auto-Renewable Subscription', inAppOwnershipType: 'PURCHASED', purchaseDate: t0 - DAY, originalPurchaseDate: t0 - 31 * DAY, expiresDate: t0 + 30 * DAY, price: 1000, appAccountToken: 'TAG', ...more });
  const d = a.decode(tx());
  ok(d.kind === 'sub' && d.ref === '1' && d.env === 'Production', '앱이 준 거래에서 어느 구독인지 읽는다', d);
  const refuse = (x) => { try { a.decode(x); return false; } catch (_) { return true; } };
  ok(refuse(tx({ bundleId: 'x' })) && refuse(tx({ inAppOwnershipType: 'FAMILY_SHARED' })) && refuse(tx({ type: 'Consumable' })), '다른 앱 · 가족 공유 · 다른 종류는 거절');
  replies['/inApps/v1/subscriptions/1'] = { data: [{ lastTransactions: [{ originalTransactionId: '1', status: 1, signedTransactionInfo: tx(), signedRenewalInfo: jws({ environment: 'Production', autoRenewStatus: 1, autoRenewProductId: 'a.single', renewalDate: t0 + 60 * DAY }) }] }] };
  replies['/inApps/v2/history/1'] = { hasMore: false, signedTransactions: [tx(), tx({ transactionId: '1', purchaseDate: t0 - 31 * DAY, revocationDate: t0 - 5 * DAY })] };
  const s = await a.fetchSubscription('1', new Map(), 'Production');
  ok(s.status === 'active' && s.endsAt === t0 + 60 * DAY && s.next.productId === 'a.single' && s.payments.length === 2 && s.payments[1].refundedAt === t0 - 5 * DAY && s.payments[0].refundedAt === null && !s.test, '구독 상태 · 밀린 갱신일 · 결제 내역 · 환불', s);
  ok(calls[0].url === 'https://api.storekit.apple.com/inApps/v1/subscriptions/1' && calls[1].url.startsWith('https://api.storekit.apple.com/inApps/v2/history/1?'), '주소', calls.map((c) => c.url));
  const [h, p, sig] = calls[0].auth.replace('Bearer ', '').split('.');
  const claims = JSON.parse(Buffer.from(p, 'base64url'));
  ok(claims.aud === 'appstoreconnect-v1' && claims.bid === 'com.test.app' && claims.exp - claims.iat <= 3600 && crypto.verify('sha256', Buffer.from(`${h}.${p}`), { key: apiK.publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(sig, 'base64url')), '요청 서명', claims);
  replies['/inApps/v1/transactions/9'] = { signedTransactionInfo: tx({ transactionId: '9', originalTransactionId: '9', type: 'Non-Renewing Subscription', productId: 'a.sem', environment: 'Sandbox' }) };
  const o = await a.fetchProduct('9', new Map(), 'Sandbox');
  ok(o.kind === 'once' && o.test && calls.some((c) => c.url === 'https://api.storekit-sandbox.apple.com/inApps/v1/transactions/9'), '비갱신 구독 · 시험 환경은 시험 주소로 묻고 표시한다', o);
  replies['/subscriptions/extend/1'] = { success: true, effectiveDate: t0 + 61 * DAY };
  const end = await a.extend('1', { ms: 31 * DAY, requestId: 'rw1', env: 'Production' });
  const put = calls.find((c) => c.method === 'PUT');
  ok(end === t0 + 61 * DAY && put.body === '{"extendByDays":31,"extendReasonCode":1,"requestIdentifier":"rw1"}', '갱신일 연장', put);
  const n = a.openNotification(jws({ notificationUUID: 'U', data: { bundleId: 'com.test.app', environment: 'Production', appAppleId: 42, signedTransactionInfo: tx() } }));
  ok(n.id === 'U' && n.kind === 'sub' && n.ref === '1', '서버 알림 V2', n);
  let no = false;
  try { a.openNotification(jws({ notificationUUID: 'U', data: { bundleId: 'com.test.app', environment: 'Production', appAppleId: 7, signedTransactionInfo: tx() } })); } catch (_) { no = true; }
  ok(no, '다른 앱의 알림은 거절');
}

// ───────────────────────── 실제 서버 ─────────────────────────
async function testRealServer() {
  section('실제 서버 (server.js)');
  const src = fs.readFileSync(path.join(SERVER_DIR, 'server.js'), 'utf8');
  const callLine = src.split('\n').filter((l) => l.includes('createBillingApi('));
  ok(callLine.length === 1 && !/stores|sms|now|publicDir/.test(callLine[0]), 'server.js 는 가짜 스토어·문자·시계를 넘기지 않는다', callLine);
  const all = ['billing.js', ...fs.readdirSync(path.join(SERVER_DIR, 'billing')).map((f) => `billing/${f}`)].map((f) => fs.readFileSync(path.join(SERVER_DIR, f), 'utf8')).join('\n');
  ok([...all.matchAll(/process\.env\.(\w+)/g)].every((m) => m[1] === 'TZ_OFFSET_MIN'), '요금제 코드는 시간대 말고는 환경변수를 읽지 않는다');

  const dir = newDir();
  const port = await new Promise((resolve) => { const s = net.createServer(); s.listen(0, '127.0.0.1', () => { const { port: p } = s.address(); s.close(() => resolve(p)); }); });
  const base = `http://127.0.0.1:${port}`;
  let out = '';
  const child = spawn(process.execPath, [path.join(SERVER_DIR, 'server.js')], {
    env: { ...process.env, PORT: String(port), HOST: '127.0.0.1', DATA_DIR: dir, CONTENT_DIR: path.join(dir, 'content'), ADMIN_KEY: KEY, SEED_ACCOUNTS: '', NODE_ENV: 'test', FAKE_STORE: '1', BILLING_TEST: '1', SMS_TEST: '1' },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  child.stdout.on('data', (d) => { out += d; });
  child.stderr.on('data', (d) => { out += d; });
  try {
    for (let i = 0; i < 100; i++) { try { if ((await fetch(`${base}/healthz`)).ok) break; } catch (_) { /* 아직 */ } await new Promise((r) => { setTimeout(r, 100); }); }
    const call = async (method, p, body, token, headers = {}) => {
      const r = await fetch(base + p, { method, redirect: 'manual', headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers }, body: body === undefined ? undefined : Buffer.isBuffer(body) ? body : JSON.stringify(body) });
      const text = await r.text();
      let json = null;
      try { json = JSON.parse(text); } catch (_) { /* 글 */ }
      return { status: r.status, json, text, headers: r.headers };
    };
    const T = (await call('POST', '/api/auth/signup', { role: 'teacher', loginId: 'teach1', password: 'pass-word-1', name: '우네', teacherCode: TC })).json.token;
    const S = (await call('POST', '/api/auth/signup', { role: 'student', loginId: 'stud1', password: 'pass-word-1', name: '학생', studentCode: 'T-UNIV', grades: ['대학생'] })).json.token;
    await call('PUT', '/api/admin/billing/config', { products: PRODUCTS }, T, { 'X-Admin-Key': KEY });
    let r = await call('GET', '/api/billing/plans', undefined, S);
    ok(r.json.open === false && r.json.closedReason === 'not_ready' && r.json.plans.length === 0, '키가 없으면 결제가 닫혀 있다 (이상한 환경변수를 줘도)', r.json);
    r = await call('POST', '/api/billing/purchase', { store: 'google', productId: 'g.all', token: 'x' }, S);
    ok(r.status === 503 && r.json.code === 'not_ready', '결제를 보내도 not_ready', r.json);
    r = await call('POST', '/api/phone/request', { phone: '01012345678', consent: true }, S);
    ok(r.status === 503 && r.json.code === 'sms_off', '문자도 닫혀 있다', r.json);
    ok((await call('POST', '/api/billing/google/rtdn', {})).status === 503 && (await call('POST', '/api/billing/apple/notifications', {})).status === 503, '알림도 닫혀 있다');
    r = await call('GET', '/api/admin/billing/status', undefined, T, { 'X-Admin-Key': KEY });
    const secret = fs.readFileSync(path.join(dir, 'billing-keys', 'server-secret.txt'), 'utf8').trim();
    ok(r.json.google.ready === false && r.json.google.missing.length > 0 && r.json.sms.ready === false && !r.text.includes(secret) && !out.includes(secret), '무엇이 빠졌는지 알려 주고 비밀값은 보이지 않는다', r.json);
    r = await call('GET', '/admin/business');
    ok(r.status === 301 && r.headers.get('location') === '/admin/business/', '/admin/business → /admin/business/');
    ok((await call('GET', '/i/ABCDEFGH')).headers.get('referrer-policy') === 'no-referrer', '/i/<코드> 가 연결돼 있다');
    r = await call('POST', '/api/coupon/use', {}, S);
    ok(r.status === 200 && r.json.access.source === 'coupon', '쿠폰은 스토어 없이도 된다', r.json);

    // 실시간 공유로 교재 내용이 새지 않는가
    const student = new WebSocket(`ws://127.0.0.1:${port}/ws?role=student`);
    await new Promise((x) => { student.on('open', x); });
    student.send(JSON.stringify({ type: 'hello', token: S }));
    student.send(JSON.stringify({ type: 'page', problemId: 'p', title: 't', stem: '비밀본문' }));
    const spy = (first) => new Promise((resolve) => {
      const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?role=teacher`);
      let got = '';
      ws.on('message', (d) => { got += d; });
      ws.on('open', () => { if (first) ws.send(JSON.stringify(first)); });
      ws.on('close', (code) => resolve({ code, got }));
      setTimeout(() => { ws.terminate(); resolve({ code: 0, got }); }, 700);
    });
    const [none, guess, stud, teach] = await Promise.all([spy(null), spy({ type: 'snapshot_request' }), spy({ type: 'auth', token: S }), spy({ type: 'auth', token: T })]);
    ok(none.got === '' && guess.got === '' && guess.code === 4401 && stud.got === '' && stud.code === 4401, '로그인하지 않았거나 학생이면 실시간 화면을 볼 수 없다', [none, guess, stud]);
    ok(teach.got.includes('비밀본문'), '선생님으로 로그인하면 보인다', teach.got.slice(0, 200));
    student.close();
    ok(!out.includes('01012345678'), '서버 로그에 전화번호가 없다');
  } finally {
    child.kill('SIGTERM');
    await new Promise((r) => { child.on('exit', r); setTimeout(r, 3000); });
  }
}

(async () => {
  const only = process.argv[2];
  const tests = { testClientIp, testCoupon, testBooks, testPurchase, testSubjects, testFree, testInvites, testRewards, testPhone, testAdmin, testMetrics, testInvitePage, testPendingSwap, testTakeover, testSelfInvite, testKeyGuess, testProxyWarning, testFiles, testPartialDebt, testLateOrder, testStoreAway, testInviteCaps, testGoogleAdapter, testAppleAdapter, testRealServer };
  for (const [name, fn] of Object.entries(tests)) {
    if (only && !name.toLowerCase().includes(only.toLowerCase())) continue;
    try { await fn(); } catch (e) { ok(false, `${name} 이 끝까지 돌지 못함`, e.stack); }
  }
  fs.rmSync(tmpRoot, { recursive: true, force: true });
  console.log(`\n${failed === 0 ? '✔ 모두 통과' : '✘ 실패 있음'} — 성공 ${passed}, 실패 ${failed}\n`);
  process.exit(failed === 0 ? 0 : 1);
})();
