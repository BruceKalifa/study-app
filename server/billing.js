'use strict';
/**
 * 요금제 · 가입 쿠폰 · 친구 초대권 · 관리자 설정 API (약속: docs/billing-api.md, 준비 방법: docs/billing-setup.md)
 *
 *   규칙과 상태  billing/core.js      스토어와 맞추기  billing/sync.js
 *   구글 · 애플  billing/google-store.js · billing/apple-store.js      문자 업체  billing/sms.js
 *
 * 키(DATA_DIR/billing-keys/)가 없는 스토어는 닫혀 있다(not_ready).
 * stores · sms · now · publicDir 는 시험 코드가 직접 넘길 때만 쓴다. 설정이나 환경변수로는 바꿀 수 없다 (server.js 는 넘기지 않는다).
 * 저장: DATA_DIR/billing.json (지금 상태), billing-ledger.jsonl (추가만 하는 원장)
 */

const fs = require('fs');
const path = require('path');
const { JsonStore, unreadable, refuseWhileStuck, stuckNames } = require('./json-store');
const { CORS, HttpError, sendJson, sendError, readJson, pathParts, clientIp, noteProxy, proxyWarning } = require('./http-util');
const { createCore, emptyData } = require('./billing/core');
const { createSync } = require('./billing/sync');
const { createPhone } = require('./billing/phone');
const { createGoogleStore } = require('./billing/google-store');
const { createAppleStore } = require('./billing/apple-store');
const { openLedger } = require('./billing/ledger');
const { loadSecret, hasSecret, loadGoogle, loadApple } = require('./billing/keys');
const { loadSms } = require('./billing/sms');
const { computeMetrics } = require('./billing/metrics');
const { StoreError } = require('./billing/store-error');
const { MONTH_RE, monthOf } = require('./billing/dates');

const TICK_MS = 60000;
const MAX_TOKEN = 100 * 1024;
const INVITE_HEADERS = {
  'Content-Type': 'text/html; charset=utf-8',
  'Cache-Control': 'no-cache',
  'Referrer-Policy': 'no-referrer', // 주소에 초대 코드가 있으니 앱 받는 곳으로 넘어갈 때 알리지 않는다
  'X-Content-Type-Options': 'nosniff',
  'X-Frame-Options': 'DENY',
  'X-Robots-Tag': 'noindex, nofollow',
  'Content-Security-Policy': "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
};

/** 정해진 시간 안에 max 번까지만. hit 은 센 뒤 넘었는지, over 는 보기만 */
function limiter(max, spanMs, now) {
  const rows = new Map();
  const recent = (key) => (rows.get(key) || []).filter((t) => now() - t < spanMs);
  return {
    over: (key) => recent(key).length >= max,
    add(key) {
      rows.set(key, [...recent(key), now()]);
      if (rows.size > 5000) for (const k of [...rows.keys()]) if (!recent(k).length) rows.delete(k);
    },
  };
}

function createBillingApi({ dataDir, accounts, checkKey, subjects, log, stores, sms, now = Date.now, publicDir = path.join(__dirname, 'public') }) {
  log = log || ((m) => console.warn(m));
  const keyDir = path.join(dataDir, 'billing-keys');
  const ledger = openLedger({ file: path.join(dataDir, 'billing-ledger.jsonl'), log });
  const store = new JsonStore({
    file: path.join(dataDir, 'billing.json'), empty: emptyData, log,
    mark: () => store.data.seq, written: (seq) => ledger.append(store.data.ledger, seq),
  }).load();
  const data = store.data;
  if (store.fresh) {
    if (hasSecret(keyDir) || ledger.exists()) {
      throw unreadable(`${store.file} 이(가) 없는데 요금제를 쓰던 흔적(server-secret.txt 또는 billing-ledger.jsonl)은 있습니다. 결제·쿠폰 기록을 잃은 채 새로 시작하지 않으려고 멈췄습니다. 백업에서 되살리세요. 일부러 새로 시작하는 방법은 docs/billing-setup.md 에 있습니다.`);
    }
    store.touch();
    store.saveSync(); // 다음에 켤 때 "없어졌다"와 "처음이다"를 가릴 수 있게 비밀값보다 먼저 만든다
  }
  if (ledger.reconcile(data, now())) store.touch();
  if (store.recovered) for (const p of Object.values(data.purchases)) if (!data.heirs[p.key]) p.nextCheckAt = now(); // 빠졌을 수 있는 결제를 스토어에 다시 묻는다
  const { secret, persisted } = loadSecret(keyDir, log, Object.keys(data.phones).length > 0 || Object.keys(data.tags).length > 0);
  const keys = { google: loadGoogle(keyDir), apple: loadApple(keyDir), sms: loadSms(keyDir) };
  // 비밀값을 남기지 못하면 다시 켰을 때 결제 주인과 휴대폰 기록을 잃으므로 열지 않는다
  if (!stores) {
    stores = {};
    if (persisted && keys.google.ready) stores.google = createGoogleStore(keys.google.config);
    if (persisted && keys.apple.ready) stores.apple = createAppleStore(keys.apple.config);
  }
  const sender = sms || (persisted ? keys.sms.sender : null);

  const core = createCore({ data, accounts, subjects, secret, now, phoneAvailable: !!sender, storeReady: (s) => !!stores[s], ledgered: ledger.last });
  /** 디스크에 있으면 true. 막혔으면 false: 메모리에는 반영됐고 저장될 때까지 뒤에서 이어 간다 (json-store.js) */
  const save = () => store.save();
  const sync = createSync({ core, data, stores, save, touch: () => store.touch(), now, log });
  const phone = createPhone({ secret, sender, now, log });
  accounts.setBillingHooks({
    inviteFor: core.inviteFor,
    onStudentSignup: async (u) => { if (core.issueCoupon(u)) await save(); },
  });

  const codeMiss = limiter(30, 10 * 60000, now); // 초대 코드 찍어 보기
  const buys = limiter(60, 3600000, now); // 한 계정이 스토어 확인을 부르는 횟수
  const sends = [limiter(20, 3600000, now), limiter(40, 86400000, now)]; // 한 계정이 초대장을 만들고 취소하는 횟수
  function counted(u, run) {
    if (sends.some((x) => x.over(u.id))) throw new HttpError(429, '초대장을 너무 자주 만들거나 취소했어요. 잠시 뒤에 다시 시도해 주세요', 'too_many');
    const out = run();
    for (const x of sends) x.add(u.id);
    return out;
  }

  /** 지금 권한. 때가 된 쿠폰과 쌓인 이용권을 먼저 맞춘다 */
  async function entitlement(u) {
    if (u.role === 'student' && [core.issueCoupon(u), core.settleCredits(u.id)].some(Boolean)) await save();
    return core.entitlement(u);
  }

  async function purchase(req, u) {
    const b = await readJson(req, MAX_TOKEN + 4096);
    const token = typeof b.token === 'string' ? b.token.trim() : '';
    if (!['google', 'apple'].includes(b.store) || !token || token.length > MAX_TOKEN) throw new HttpError(400, '결제 내용을 읽지 못했어요', 'invalid_purchase');
    if (!stores[b.store]) throw new HttpError(503, '아직 결제를 준비하고 있어요', 'not_ready');
    if (buys.over(u.id)) throw new HttpError(429, '요청이 너무 많아요. 잠시 뒤에 다시 시도해 주세요', 'too_many');
    buys.add(u.id);
    let got;
    try {
      let target;
      if (b.store === 'apple') target = stores.apple.decode(token);
      else {
        const kind = core.googleKind(typeof b.productId === 'string' ? b.productId : '');
        if (!kind) throw new HttpError(400, '솔빗에서 팔지 않는 상품이에요', 'unknown_product');
        target = { kind, ref: token };
      }
      got = await sync.refresh(Object.assign(target, { store: b.store }), { uid: u.id, subjectId: typeof b.subjectId === 'string' ? b.subjectId.trim() : '', via: '앱' });
    } catch (e) {
      if (!(e instanceof StoreError)) throw e;
      log(`결제 확인 실패: ${e.message}`);
      if (e.kind === 'unavailable') throw new HttpError(503, '스토어에서 결제를 확인하지 못했어요. 돈이 나갔다면 잠시 뒤 저절로 다시 확인해요', 'store_unavailable');
      throw new HttpError(400, '스토어에서 이 결제를 찾지 못했어요', 'invalid_purchase');
    }
    if (got.p.status === 'pending') throw new HttpError(409, '아직 결제가 끝나지 않았어요. 결제가 끝나면 바로 열려요', 'pending');
    return entitlement(u);
  }

  async function notification(req, name) {
    const adapter = stores[name];
    if (!adapter) throw new HttpError(503, '아직 결제를 준비하고 있어요', 'not_ready');
    try {
      let note;
      if (name === 'google') {
        await adapter.verifyPush(req.headers.authorization); // 구글이 보낸 것인지 먼저 본다
        note = adapter.parsePush(await readJson(req, 64 * 1024));
      } else note = adapter.openNotification((await readJson(req, 512 * 1024)).signedPayload);
      await sync.notified(name, note);
    } catch (e) {
      if (!(e instanceof StoreError)) throw e;
      log(`스토어 알림 거절: ${e.message}`);
      throw e.kind === 'unavailable' ? new HttpError(503, '잠시 뒤에 다시 보내 주세요', 'store_unavailable') : new HttpError(403, '받을 수 없는 알림이에요', 'invalid_notification');
    }
    return { ok: true };
  }

  function lookupInvite(req, code) {
    const ip = clientIp(req);
    if (codeMiss.over(ip)) throw new HttpError(429, '여러 번 틀렸어요. 잠시 뒤에 다시 시도해 주세요', 'too_many');
    const info = core.inviteInfo(code);
    if (info.reason === 'invalid') codeMiss.add(ip);
    return info;
  }

  /** 운영자가 고쳐야 할 것 */
  function warnings() {
    const out = [proxyWarning()];
    if (stuckNames().length) out.push(`파일에 저장하지 못하고 있습니다 (${stuckNames().join(', ')}). 디스크 공간과 권한을 확인하세요. 새 변경은 받지 않고 있습니다.`);
    if (store.recovered) out.push('결제 기록이 깨져 직전 정상본(billing.json.bak)으로 되살렸습니다. 마지막 변경이 빠졌을 수 있습니다.');
    return out.filter(Boolean);
  }

  // ── 관리자: 선생님 로그인과 관리자 키 둘 다 ──
  async function admin(req, res, url, what) {
    const u = accounts.auth(req);
    accounts.need(u, 'teacher');
    checkKey(req, url);
    if (what === 'config' && req.method === 'GET') return core.configView();
    if (what === 'config' && req.method === 'PUT') {
      const { updatedAt, ...patch } = await readJson(req, 64 * 1024);
      if (updatedAt !== undefined && updatedAt !== data.configUpdatedAt) {
        sendJson(res, 409, Object.assign({ error: '그사이 다른 곳에서 설정이 바뀌었어요. 바뀐 내용을 확인해 주세요', code: 'conflict' }, core.configView()));
        return null;
      }
      if (core.setConfig(u.id, patch)) await save();
      return core.configView();
    }
    if (what === 'metrics' && req.method === 'GET') {
      const month = url.searchParams.get('month') || monthOf(now());
      if (!MONTH_RE.test(month)) throw new HttpError(400, '달은 2027-03 처럼 적어 주세요', 'bad_month', 'month');
      return computeMetrics(await ledger.read(data.ledger), month, now());
    }
    if (what === 'status' && req.method === 'GET') {
      const lost = persisted ? [] : ['서버 비밀값 파일 (server-secret.txt)'];
      const row = (ready, missing) => ({ ready, missing: [...lost, ...missing] });
      return { google: row(!!stores.google, keys.google.missing), apple: row(!!stores.apple, keys.apple.missing), sms: row(!!sender, keys.sms.missing), warnings: warnings() };
    }
    return undefined;
  }

  async function route(req, res, url) {
    const [, a, b, c, d] = pathParts(url.pathname); // 'api' 다음부터
    const at = `${req.method} ${[a, b, c].filter(Boolean).join('/')}`;
    const student = () => { const u = accounts.auth(req); accounts.need(u, 'student'); return u; };
    if (d) return undefined;
    if (a === 'admin') return admin(req, res, url, c);
    switch (at) {
      case 'GET entitlement': return entitlement(accounts.auth(req));
      case 'GET billing/plans': {
        const u = accounts.auth(req);
        if (persisted && core.issueTag(u.id)) await save();
        return core.plansView(u);
      }
      case 'POST billing/purchase': return purchase(req, student());
      case 'POST billing/subject': {
        const u = student();
        core.chooseSubject(u, await readJson(req, 4096));
        await save();
        return entitlement(u);
      }
      case 'POST coupon/use': {
        const u = student();
        core.useCoupon(u);
        await save();
        return entitlement(u);
      }
      case 'POST phone/request': {
        const u = student();
        return phone.request(u.id, clientIp(req), await readJson(req, 4096));
      }
      case 'POST phone/verify': {
        const u = student();
        core.addPhone(u.id, phone.verify(u.id, await readJson(req, 4096)));
        await save();
        return { verified: true };
      }
      case 'GET invites': return core.invitesView(student().id);
      case 'POST invites': {
        const u = student();
        const out = counted(u, () => core.createInvite(u));
        await save();
        return out;
      }
      case 'POST invites/redeem': {
        const u = student();
        const body = await readJson(req, 4096);
        lookupInvite(req, body.code);
        core.redeem(u, body);
        await save();
        return entitlement(u);
      }
      default:
    }
    if (a === 'billing' && req.method === 'POST' && b === 'google' && c === 'rtdn') return notification(req, 'google');
    if (a === 'billing' && req.method === 'POST' && b === 'apple' && c === 'notifications') return notification(req, 'apple');
    if (a === 'invites' && req.method === 'GET' && b === 'code' && c) return lookupInvite(req, c);
    if (a === 'invites' && req.method === 'DELETE' && b && !c) {
      const u = student();
      const out = counted(u, () => core.cancelInvite(u, b));
      await save();
      return out;
    }
    return undefined;
  }

  /** 친구가 받은 링크 화면. 코드는 화면이 주소에서 읽어 API 로 확인한다 */
  function invitePage(req, res) {
    fs.readFile(path.join(publicDir, 'invite', 'index.html'), (err, body) => {
      const page = err ? Buffer.from('<!doctype html><meta charset="utf-8"><title>솔빗</title><p>초대 화면을 준비하고 있어요. 솔빗 앱에서 초대 코드를 직접 넣어 주세요.</p>') : body;
      res.writeHead(err ? 404 : 200, Object.assign({}, INVITE_HEADERS, { 'Content-Length': page.length }));
      res.end(req.method === 'HEAD' ? undefined : page);
    });
  }

  /** @returns {boolean} 처리했으면 true */
  function handle(req, res, url) {
    const p = url.pathname;
    noteProxy(req, log);
    if (/^\/i\/[^/]+\/?$/.test(p) && (req.method === 'GET' || req.method === 'HEAD')) { invitePage(req, res); return true; }
    if (!/^\/api\/(entitlement|billing|coupon|phone|invites|admin\/billing)(\/|$)/.test(p)) return false;
    if (req.method === 'OPTIONS') { res.writeHead(204, CORS).end(); return true; }
    Promise.resolve().then(() => { const stuck = refuseWhileStuck(req); if (stuck) throw stuck; return route(req, res, url); }).then((out) => {
      if (out === undefined) throw new HttpError(404, '없는 주소이거나 지원하지 않는 방식입니다');
      if (out) sendJson(res, 200, out);
    }).catch((e) => sendError(res, e, log));
    return true;
  }

  const tick = () => Promise.all([sync.tick(), core.dropLeft() ? save() : null, data.seq > ledger.last() ? save() : null]).catch((e) => log(`요금제 정기 확인: ${(e && e.stack) || e}`));
  const timer = setInterval(tick, TICK_MS);
  timer.unref();
  setImmediate(tick); // 이미 가입한 학생에게도 쿠폰을 주고, 꺼져 있던 사이의 일을 맞춘다

  /** 계정을 지울 때 부른다. 결제 기록은 법이 정한 기간 동안 남겨야 해서 지우지 않는다 */
  async function removeUser(userId) {
    core.forget(userId);
    if (!await save()) throw new Error('billing.json 을 저장하지 못했습니다');
  }

  return { handle, removeUser, covers: core.covers, tick, idle: sync.idle, close: () => clearInterval(timer), saveSync: () => store.saveSync() };
}

module.exports = { createBillingApi };
