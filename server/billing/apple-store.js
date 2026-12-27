'use strict';
/**
 * 애플 확인 — App Store Server API + 서명된 거래(JWS) 검증 (2026-12 애플 문서로 확인한 주소와 필드)
 *
 *   구독 상태   GET /inApps/v1/subscriptions/{transactionId}
 *   결제 내역   GET /inApps/v2/history/{transactionId}
 *   거래 하나   GET /inApps/v1/transactions/{transactionId}
 *   갱신일 연장  PUT /inApps/v1/subscriptions/extend/{originalTransactionId}   (1~90일, 한 사람당 1년에 두 번)
 *
 * 앱이나 알림이 준 JWS 는 "어느 거래인가"를 아는 데만 쓰고, 상태는 늘 애플 서버에 다시 묻는다.
 */

const crypto = require('crypto');
const { StoreError, requestJson, b64u } = require('./store-error');

const HOSTS = { Production: 'https://api.storekit.apple.com', Sandbox: 'https://api.storekit-sandbox.apple.com' };
/** Apple Root CA - G3 의 SHA-256 지문. apple.com/certificateauthority 의 원본 파일과 애플의 신뢰 인증서 목록에서 확인 (2026-12-27) */
const APPLE_ROOT_SHA256 = '63343ABFB89A6A03EBB57E9B3F5FA7BE7C4F5C756F3017B3A8C488C3653E9179';
const OID_LEAF = '1.2.840.113635.100.6.11.1'; // 앱스토어 영수증 서명용 인증서
const OID_INTERMEDIATE = '1.2.840.113635.100.6.2.1'; // 애플 개발자 관계 중간 인증서
const STATUS = { 1: 'active', 2: 'expired', 3: 'hold', 4: 'grace', 5: 'revoked' };
const DAY = 86400000;

// ── 인증서 확장 OID 읽기 (node 에는 없어서 DER 를 직접 따라간다) ──
function der(buf, at) {
  const tag = buf[at];
  let len = buf[at + 1];
  let head = 2;
  if (len & 0x80) {
    const n = len & 0x7f;
    if (n === 0 || n > 4) throw new Error('DER');
    len = buf.readUIntBE(at + 2, n);
    head += n;
  }
  const start = at + head;
  const end = start + len;
  if (!(end <= buf.length)) throw new Error('DER');
  return { tag, start, end };
}
function children(buf, node) {
  const out = [];
  for (let at = node.start; at < node.end;) { const c = der(buf, at); out.push(c); at = c.end; }
  return out;
}
function oidText(b) {
  const out = [Math.min(2, Math.floor(b[0] / 40))];
  out.push(b[0] - out[0] * 40);
  let v = 0;
  for (const x of b.subarray(1)) { v = v * 128 + (x & 0x7f); if (!(x & 0x80)) { out.push(v); v = 0; } }
  return out.join('.');
}
function extensionOids(raw) {
  const tbs = children(raw, der(raw, 0))[0];
  const box = children(raw, tbs).find((c) => c.tag === 0xa3);
  if (!box) return [];
  return children(raw, children(raw, box)[0]).map((ext) => {
    const id = children(raw, ext)[0];
    return id.tag === 0x06 ? oidText(raw.subarray(id.start, id.end)) : '';
  });
}

/** 서명된 거래·알림의 인증서 사슬과 서명을 확인하고 내용을 돌려준다. rootSha256 은 시험에서만 바꾼다. */
function createAppleVerifier({ rootSha256 = APPLE_ROOT_SHA256, now = Date.now } = {}) {
  const bad = (why) => new StoreError('invalid', `애플 서명 (${why})`);
  return function verify(jws) {
    const parts = typeof jws === 'string' && jws.length < 200000 ? jws.split('.') : [];
    if (parts.length !== 3 || parts.some((p) => !/^[\w-]+$/.test(p))) throw bad('모양');
    let head;
    let body;
    let chain;
    try {
      head = JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8'));
      body = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
    } catch (_) { throw bad('내용'); }
    if (!head || head.alg !== 'ES256' || !Array.isArray(head.x5c) || head.x5c.length !== 3 || !body || typeof body !== 'object') throw bad('머리말');
    try { chain = head.x5c.map((c) => new crypto.X509Certificate(Buffer.from(String(c), 'base64'))); } catch (_) { throw bad('인증서'); }
    const [leaf, mid, root] = chain;
    if (root.fingerprint256.replace(/:/g, '') !== rootSha256) throw bad('루트 인증서');
    if (!root.verify(root.publicKey) || !mid.checkIssued(root) || !mid.verify(root.publicKey) || !leaf.checkIssued(mid) || !leaf.verify(mid.publicKey)) throw bad('인증서 사슬');
    if (!mid.ca || leaf.ca) throw bad('인증서 종류');
    let leafOids;
    let midOids;
    try { leafOids = extensionOids(leaf.raw); midOids = extensionOids(mid.raw); } catch (_) { throw bad('인증서 내용'); }
    if (!leafOids.includes(OID_LEAF) || !midOids.includes(OID_INTERMEDIATE)) throw bad('인증서 쓰임새');
    const signedAt = Number(body.signedDate);
    if (!Number.isFinite(signedAt) || signedAt > now() + 5 * 60000) throw bad('서명한 때');
    // 오래전에 산 거래를 복원할 수도 있어서 "서명한 때"에 인증서가 살아 있었는지를 본다 (애플 공식 라이브러리와 같은 방식)
    for (const c of chain) if (signedAt < Date.parse(c.validFrom) || signedAt > Date.parse(c.validTo)) throw bad('인증서 기간');
    let ok = false;
    try { ok = crypto.verify('sha256', Buffer.from(`${parts[0]}.${parts[1]}`), { key: leaf.publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(parts[2], 'base64url')); } catch (_) { /* false */ }
    if (!ok) throw bad('서명');
    return body;
  };
}

function createAppleStore({ privateKey, keyId, issuerId, bundleId, appAppleId, verify, fetchImpl = globalThis.fetch, now = Date.now }) {
  verify = verify || createAppleVerifier({ now });

  function jwt() {
    const iat = Math.floor(now() / 1000);
    const head = `${b64u({ alg: 'ES256', kid: keyId, typ: 'JWT' })}.${b64u({ iss: issuerId, iat, exp: iat + 1200, aud: 'appstoreconnect-v1', bid: bundleId })}`;
    return `${head}.${crypto.sign('sha256', Buffer.from(head), { key: privateKey, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
  }
  async function call(env, method, path, body, what) {
    const host = HOSTS[env];
    if (!host) throw new StoreError('invalid', '애플 환경');
    const { status, json } = await requestJson(fetchImpl, host + path, {
      method,
      headers: Object.assign({ Authorization: `Bearer ${jwt()}` }, body ? { 'Content-Type': 'application/json' } : {}),
      body: body ? JSON.stringify(body) : undefined,
    }, what);
    if (status === 200) return json || {};
    if (status === 404) throw new StoreError('not_found', what, status);
    if (status === 400 || status === 403) throw new StoreError('refused', what, status);
    throw new StoreError('unavailable', what, status);
  }

  /** 서명·번들·환경을 확인한 거래 내용 */
  function openTransaction(jws, env) {
    const t = verify(jws);
    if (t.bundleId !== bundleId) throw new StoreError('invalid', '다른 앱의 거래');
    if (!HOSTS[t.environment] || (env && t.environment !== env)) throw new StoreError('invalid', '애플 환경');
    if (!t.transactionId || !t.originalTransactionId || !t.productId) throw new StoreError('invalid', '거래 내용');
    return t;
  }
  function openRenewal(jws, env) {
    const r = verify(jws);
    if (r.environment !== env) throw new StoreError('invalid', '애플 환경');
    return r;
  }

  const KINDS = { 'Auto-Renewable Subscription': 'sub', 'Non-Renewing Subscription': 'once' };
  /** 앱이 보낸 JWS → 어느 거래인지 */
  function decode(jws) {
    const t = openTransaction(jws);
    const kind = KINDS[t.type];
    if (!kind) throw new StoreError('invalid', '거래 종류');
    if (t.inAppOwnershipType && t.inAppOwnershipType !== 'PURCHASED') throw new StoreError('invalid', '직접 산 거래가 아님');
    return { kind, env: t.environment, ref: String(kind === 'sub' ? t.originalTransactionId : t.transactionId) };
  }

  function paymentOf(t) {
    const refunded = Number(t.revocationDate) || 0;
    return {
      id: String(t.transactionId),
      at: Number(t.purchaseDate) || now(),
      paid: t.price === undefined ? t.offerDiscountType !== 'FREE_TRIAL' : Number(t.price) > 0,
      // 더 비싼 상품으로 바꾸면 앞 거래의 남은 돈이 돌아오는데, 그것은 환불이 아니다
      refundedAt: refunded && !t.isUpgraded ? refunded : null,
      productId: t.productId,
      // 어느 솔빗 계정이 산 거래이고 언제까지인가 (끝난 뒤 다른 계정이 다시 사도 구독 번호가 같을 수 있다)
      tag: String(t.appAccountToken || ''),
      until: Number(t.expiresDate) || 0,
    };
  }

  async function fetchSubscription(ref, known, env) {
    const s = await call(env, 'GET', `/inApps/v1/subscriptions/${encodeURIComponent(ref)}`, null, '애플 구독');
    let row = null;
    for (const g of Array.isArray(s.data) ? s.data : []) {
      for (const x of Array.isArray(g.lastTransactions) ? g.lastTransactions : []) if (String(x.originalTransactionId) === ref) row = x;
    }
    if (!row) throw new StoreError('not_found', '애플 구독');
    const t = openTransaction(row.signedTransactionInfo, env);
    const r = openRenewal(row.signedRenewalInfo, env);
    let status = STATUS[row.status];
    if (!status || String(t.originalTransactionId) !== ref) throw new StoreError('invalid', '애플 구독 상태');
    const autoRenew = Number(r.autoRenewStatus) === 1;
    if (status === 'active' && !autoRenew) status = 'canceled';
    const payments = [paymentOf(t)];
    const q = new URLSearchParams({ productType: 'AUTO_RENEWABLE', sort: 'DESCENDING' });
    for (let i = 0; i < 20; i++) {
      const h = await call(env, 'GET', `/inApps/v2/history/${encodeURIComponent(ref)}?${q}`, null, '애플 결제 내역');
      for (const jws of Array.isArray(h.signedTransactions) ? h.signedTransactions : []) {
        const x = openTransaction(jws, env);
        if (String(x.originalTransactionId) !== ref || payments.some((p) => p.id === String(x.transactionId))) continue;
        payments.push(paymentOf(x));
      }
      if (!h.hasMore || !h.revision) break;
      q.set('revision', h.revision);
    }
    const expires = Number(t.expiresDate) || 0;
    // expiresDate 는 거래마다 고정이라, 결제일을 미루면 renewalDate 쪽이 더 늦다
    const renewal = status === 'active' || status === 'canceled' ? Number(r.renewalDate) || 0 : 0;
    return {
      store: 'apple', kind: 'sub', ref, env,
      productId: t.productId, basePlanId: '',
      next: autoRenew && r.autoRenewProductId && r.autoRenewProductId !== t.productId ? { productId: r.autoRenewProductId, basePlanId: '' } : null,
      status, autoRenew, startAt: Number(t.originalPurchaseDate) || Number(t.purchaseDate) || now(),
      endsAt: status === 'grace' ? Math.max(expires, Number(r.gracePeriodExpiresDate) || 0) : Math.max(expires, renewal),
      accountTag: String(t.appAccountToken || ''), linkedRef: '', expiredRef: '',
      test: env !== 'Production', needsAck: false, etag: '', payments, lastPaymentId: String(t.transactionId),
    };
  }

  async function fetchProduct(ref, known, env) {
    const r = await call(env, 'GET', `/inApps/v1/transactions/${encodeURIComponent(ref)}`, null, '애플 거래');
    const t = openTransaction(r.signedTransactionInfo, env);
    if (KINDS[t.type] !== 'once' || String(t.transactionId) !== ref) throw new StoreError('invalid', '거래 종류');
    const pay = paymentOf(t);
    return {
      store: 'apple', kind: 'once', ref, env, productId: t.productId, basePlanId: '', next: null,
      status: pay.refundedAt ? 'revoked' : 'paid', autoRenew: false, startAt: pay.at, endsAt: 0,
      accountTag: String(t.appAccountToken || ''), linkedRef: '', expiredRef: '',
      test: env !== 'Production', needsAck: false, consumed: true, etag: '', payments: [pay], lastPaymentId: pay.id,
    };
  }

  /** 갱신일을 미룬다 → 새 갱신일. 같은 requestId 로 다시 보내면 같은 요청이다 */
  async function extend(ref, { ms, requestId, env }) {
    const days = Math.round(ms / DAY);
    if (days < 1 || days > 90) throw new StoreError('refused', '미룰 수 있는 기간이 아님');
    const r = await call(env, 'PUT', `/inApps/v1/subscriptions/extend/${encodeURIComponent(ref)}`, { extendByDays: days, extendReasonCode: 1, requestIdentifier: requestId }, '애플 갱신일 연장');
    if (r.success !== true) throw new StoreError('refused', '애플 갱신일 연장');
    return Number(r.effectiveDate) || 0;
  }

  /** 서버 알림 V2 → { id, kind: 'sub'|'once'|'none', ref, env } */
  function openNotification(signedPayload) {
    const n = verify(signedPayload);
    const id = String(n.notificationUUID || '');
    const d = n.data;
    if (!d) return { id, kind: 'none', ref: '' };
    if (d.bundleId !== bundleId || !HOSTS[d.environment] || (d.environment === 'Production' && String(d.appAppleId) !== String(appAppleId))) throw new StoreError('invalid', '다른 앱의 알림');
    if (!d.signedTransactionInfo) return { id, kind: 'none', ref: '' };
    const t = openTransaction(d.signedTransactionInfo, d.environment);
    const kind = KINDS[t.type];
    if (!kind || (t.inAppOwnershipType && t.inAppOwnershipType !== 'PURCHASED')) return { id, kind: 'none', ref: '' };
    return { id, kind, env: t.environment, ref: String(kind === 'sub' ? t.originalTransactionId : t.transactionId) };
  }

  return { decode, fetchSubscription, fetchProduct, extend, openNotification };
}

module.exports = { createAppleStore, createAppleVerifier, extensionOids, APPLE_ROOT_SHA256 };
