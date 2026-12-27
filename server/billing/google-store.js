'use strict';
/**
 * 구글 플레이 확인 — Google Play Developer API v3 (2026-12 discovery 문서로 확인한 주소와 필드)
 *
 *   구독       GET  …/purchases/subscriptionsv2/tokens/{token}
 *   한 번 결제  GET  …/purchases/productsv2/tokens/{token}
 *   확인       POST …/purchases/subscriptions/{id}/tokens/{token}:acknowledge , …/purchases/products/{id}/tokens/{token}:acknowledge
 *   다시 살 수 있게  POST …/purchases/products/{id}/tokens/{token}:consume
 *   결제일 미루기    POST …/purchases/subscriptionsv2/tokens/{token}:defer   (etag 필수, 하루~1년)
 *   주문       GET  …/orders/{orderId}          실제로 낸 돈과 환불. 0원 주문(무료 체험, 해지 후 같은 기간에 다시 구독)을 결제로 세지 않으려고 본다
 *   환불 목록    GET  …/purchases/voidedpurchases?type=1
 *
 * 구독 갱신의 주문 번호는 처음 주문 번호 뒤에 ..0, ..1 이 붙는다. 서버가 꺼져 있어 놓친 갱신은 그 번호로 되찾는다.
 */

const crypto = require('crypto');
const { StoreError, requestJson, b64u } = require('./store-error');

const API = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications';
const TOKEN_URL = 'https://oauth2.googleapis.com/token';
const CERTS_URL = 'https://www.googleapis.com/oauth2/v3/certs';
const SCOPE = 'https://www.googleapis.com/auth/androidpublisher';
const MAX_BACKFILL = 24; // 한 번에 되찾는 놓친 갱신 수

const STATES = {
  SUBSCRIPTION_STATE_ACTIVE: 'active',
  SUBSCRIPTION_STATE_IN_GRACE_PERIOD: 'grace',
  SUBSCRIPTION_STATE_CANCELED: 'canceled',
  SUBSCRIPTION_STATE_ON_HOLD: 'hold',
  SUBSCRIPTION_STATE_PAUSED: 'paused',
  SUBSCRIPTION_STATE_EXPIRED: 'expired',
  SUBSCRIPTION_STATE_PENDING: 'pending',
  SUBSCRIPTION_STATE_PENDING_PURCHASE_CANCELED: 'expired',
};

const time = (v) => { const t = Date.parse(v); return Number.isFinite(t) ? t : 0; };
const seg = encodeURIComponent;
const moneyOf = (m) => (m ? Number(m.units || 0) + Number(m.nanos || 0) / 1e9 : 0);

/** 구독 주문 번호 → 이 결제까지의 모든 주문 번호 */
function orderChain(orderId) {
  const m = /^(.+)\.\.(\d+)$/.exec(orderId);
  if (!m) return [orderId];
  const n = Number(m[2]);
  const out = [];
  if (n < MAX_BACKFILL) out.push(m[1]);
  for (let i = Math.max(0, n - MAX_BACKFILL + 1); i <= n; i++) out.push(`${m[1]}..${i}`);
  return out;
}

function createGoogleStore({ clientEmail, privateKey, packageName, push, fetchImpl = globalThis.fetch, now = Date.now }) {
  const app = `${API}/${seg(packageName)}`;
  let access = null; // { token, until }
  let asking = null;

  async function askToken() {
    const iat = Math.floor(now() / 1000);
    const head = `${b64u({ alg: 'RS256', typ: 'JWT' })}.${b64u({ iss: clientEmail, scope: SCOPE, aud: TOKEN_URL, iat, exp: iat + 3600 })}`;
    const assertion = `${head}.${crypto.sign('RSA-SHA256', Buffer.from(head), privateKey).toString('base64url')}`;
    const { status, json } = await requestJson(fetchImpl, TOKEN_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }).toString(),
    }, '구글 로그인');
    if (status !== 200 || !json || !json.access_token) throw new StoreError('unavailable', '구글 로그인', status);
    access = { token: json.access_token, until: now() + (Number(json.expires_in) || 3600) * 1000 - 60000 };
    return access.token;
  }
  function token() {
    if (access && now() < access.until) return Promise.resolve(access.token);
    if (!asking) asking = askToken().finally(() => { asking = null; });
    return asking;
  }

  async function call(method, path, body, what) {
    const { status, json } = await requestJson(fetchImpl, app + path, {
      method,
      headers: Object.assign({ Authorization: `Bearer ${await token()}` }, body ? { 'Content-Type': 'application/json' } : {}),
      body: body ? JSON.stringify(body) : undefined,
    }, what);
    if (status >= 200 && status < 300) return json || {};
    if (status === 401) access = null;
    if (status === 404 || status === 410) throw new StoreError('not_found', what, status);
    // 401·403(권한 설정)·408·409·412(그사이 상태가 바뀜)·429·5xx 는 이 결제가 잘못됐다는 뜻이 아니다
    if (status === 400 || status === 422) throw new StoreError('refused', what, status);
    throw new StoreError('unavailable', what, status);
  }

  /** 주문 한 건 → 결제 기록. 주문을 볼 권한이 없거나 연결이 안 되면 paid=null (나중에 다시 본다) */
  async function order(id, fallbackAt) {
    let o;
    try { o = await call('GET', `/orders/${seg(id)}`, null, '구글 주문'); } catch (e) {
      if (!(e instanceof StoreError)) throw e;
      return { id, at: fallbackAt, paid: null };
    }
    const h = o.orderHistory || {};
    const refunded = o.state === 'REFUNDED';
    const out = { id, at: time(h.processedEvent && h.processedEvent.eventTime) || time(o.createTime) || fallbackAt };
    if (refunded) { out.paid = true; out.refundedAt = time(h.refundEvent && h.refundEvent.eventTime) || time(o.lastEventTime) || now(); }
    else if (o.state === 'PENDING' || !o.state || o.state === 'STATE_UNSPECIFIED') out.paid = null;
    else out.paid = o.state !== 'CANCELED' && moneyOf(o.total) > 0;
    return out;
  }

  /** @param {Map<string, {paid: boolean|null}>} known 이미 적어 둔 결제 */
  async function orders(ids, known, fallbackAt) {
    const out = [];
    for (const id of ids) {
      const k = known && known.get(id);
      if (k && k.paid !== null) continue;
      const last = id === ids[ids.length - 1];
      const row = await order(id, fallbackAt);
      if (row.paid === null && !last && !k) continue; // 번호로 짐작한 옛 주문인데 확인이 안 되면 적지 않는다
      out.push(row);
    }
    return out;
  }

  async function fetchSubscription(ref, known) {
    const s = await call('GET', `/purchases/subscriptionsv2/tokens/${seg(ref)}`, null, '구글 구독');
    const items = Array.isArray(s.lineItems) ? s.lineItems : [];
    // 다음 결제일에 바뀌는 상품은 아직 산 것이 아니다 (latestSuccessfulOrderId 가 없다)
    const owned = items.filter((x) => x.latestSuccessfulOrderId);
    const item = (owned.length ? owned : items).slice().sort((a, b) => time(b.expiryTime) - time(a.expiryTime))[0];
    if (!item) throw new StoreError('invalid', '구글 구독 내용');
    let state = STATES[s.subscriptionState];
    if (!state) throw new StoreError('invalid', '구글 구독 상태');
    const autoRenew = !!(item.autoRenewingPlan && item.autoRenewingPlan.autoRenewEnabled);
    if (state === 'active' && !autoRenew) state = 'canceled';
    const ids = s.externalAccountIdentifiers || {};
    const out = s.outOfAppPurchaseContext || {};
    const outIds = out.expiredExternalAccountIdentifiers || {};
    const startAt = time(s.startTime) || now();
    const next = item.deferredItemReplacement && item.deferredItemReplacement.productId;
    const nextItem = next ? items.find((x) => x.productId === next && x !== item) : null;
    return {
      store: 'google', kind: 'sub', ref, env: 'production',
      productId: item.productId || '',
      basePlanId: (item.offerDetails && item.offerDetails.basePlanId) || '',
      next: next ? { productId: next, basePlanId: (nextItem && nextItem.offerDetails && nextItem.offerDetails.basePlanId) || '' } : null,
      status: state, autoRenew, startAt, endsAt: time(item.expiryTime),
      accountTag: ids.obfuscatedExternalAccountId || outIds.obfuscatedExternalAccountId || '',
      linkedRef: s.linkedPurchaseToken || '',
      expiredRef: out.expiredPurchaseToken || '',
      test: !!s.testPurchase,
      needsAck: s.acknowledgementState === 'ACKNOWLEDGEMENT_STATE_PENDING' && state !== 'pending',
      etag: s.etag || '',
      payments: item.latestSuccessfulOrderId && state !== 'pending' ? await orders(orderChain(item.latestSuccessfulOrderId), known, now()) : [],
      lastPaymentId: item.latestSuccessfulOrderId || '',
    };
  }

  async function fetchProduct(ref, known) {
    const p = await call('GET', `/purchases/productsv2/tokens/${seg(ref)}`, null, '구글 결제');
    const item = (Array.isArray(p.productLineItem) ? p.productLineItem : [])[0];
    const state = p.purchaseStateContext && p.purchaseStateContext.purchaseState;
    if (!item || !state) throw new StoreError('invalid', '구글 결제 내용');
    const offer = item.productOfferDetails || {};
    const at = time(p.purchaseCompletionTime) || now();
    const id = p.orderId || `token-${crypto.createHash('sha256').update(ref).digest('hex').slice(0, 24)}`;
    let payments = [];
    if (state === 'PURCHASED') {
      payments = p.orderId ? await orders([id], known, at) : [{ id, at, paid: false }]; // 주문 번호가 없으면 돈을 낸 결제가 아니다
      for (const x of payments) x.at = at;
    } else if (state === 'CANCELLED') {
      payments = [{ id, at, paid: known && known.get(id) ? known.get(id).paid : false, refundedAt: now() }];
    }
    return {
      store: 'google', kind: 'once', ref, env: 'production',
      productId: item.productId || '', basePlanId: '', next: null,
      status: state === 'PURCHASED' ? 'paid' : state === 'PENDING' ? 'pending' : 'revoked',
      autoRenew: false, startAt: at, endsAt: 0,
      accountTag: p.obfuscatedExternalAccountId || '', linkedRef: '', expiredRef: '',
      test: !!p.testPurchaseContext,
      needsAck: state === 'PURCHASED' && p.acknowledgementState === 'ACKNOWLEDGEMENT_STATE_PENDING',
      consumed: offer.consumptionState === 'CONSUMPTION_STATE_CONSUMED',
      etag: '', payments, lastPaymentId: id,
    };
  }

  async function acknowledge(kind, productId, ref) {
    await call('POST', `/purchases/${kind === 'sub' ? 'subscriptions' : 'products'}/${seg(productId)}/tokens/${seg(ref)}:acknowledge`, {}, '구글 결제 확인');
  }
  async function consume(productId, ref) {
    await call('POST', `/purchases/products/${seg(productId)}/tokens/${seg(ref)}:consume`, null, '구글 상품 마감');
  }

  /** 결제일을 ms 만큼 미룬다 → 새로 끝나는 시각 */
  async function extend(ref, { etag, ms }) {
    const sec = Math.round(ms / 1000);
    if (sec < 86400 || sec > 365 * 86400) throw new StoreError('refused', '미룰 수 있는 기간이 아님');
    const r = await call('POST', `/purchases/subscriptionsv2/tokens/${seg(ref)}:defer`, { deferralContext: { etag, deferDuration: `${sec}s` } }, '구글 결제일 미루기');
    const ends = (Array.isArray(r.itemExpiryTimeDetails) ? r.itemExpiryTimeDetails : []).map((x) => time(x.expiryTime)).filter(Boolean);
    return ends.length ? Math.max(...ends) : 0;
  }

  /** since 뒤에 환불·취소된 결제 → [{ orderId, at }] */
  async function listVoided(since) {
    const out = [];
    let page = '';
    for (let i = 0; i < 50; i++) {
      const q = new URLSearchParams({ type: '1', startTime: String(Math.max(since, now() - 29 * 86400000)) });
      if (page) q.set('token', page);
      const r = await call('GET', `/purchases/voidedpurchases?${q}`, null, '구글 환불 목록');
      for (const v of Array.isArray(r.voidedPurchases) ? r.voidedPurchases : []) {
        if (v.orderId) out.push({ orderId: v.orderId, at: Number(v.voidedTimeMillis) || now() });
      }
      page = (r.tokenPagination && r.tokenPagination.nextPageToken) || '';
      if (!page) return out;
    }
    return out;
  }

  // ── 실시간 알림 (Pub/Sub push): Authorization 의 구글 서명 토큰을 확인한 것만 받는다 ──
  let certs = { keys: new Map(), at: 0 };
  async function certOf(kid) {
    if (!certs.keys.has(kid) || now() - certs.at > 6 * 3600000) {
      if (now() - certs.at < 60000 && certs.at) return certs.keys.get(kid) || null; // 모르는 kid 로 계속 부르게 만들 수 없게
      const { status, json } = await requestJson(fetchImpl, CERTS_URL, { method: 'GET' }, '구글 공개 키');
      if (status !== 200 || !json || !Array.isArray(json.keys)) throw new StoreError('unavailable', '구글 공개 키', status);
      certs = { keys: new Map(json.keys.filter((k) => k.kty === 'RSA').map((k) => [k.kid, crypto.createPublicKey({ key: k, format: 'jwk' })])), at: now() };
    }
    return certs.keys.get(kid) || null;
  }
  async function verifyPush(authorization) {
    if (!push) throw new StoreError('unavailable', '실시간 알림 설정이 없음');
    const m = /^Bearer\s+([\w-]+)\.([\w-]+)\.([\w-]+)$/i.exec(String(authorization || ''));
    if (!m) throw new StoreError('invalid', '알림 서명 없음');
    let head;
    let claims;
    try {
      head = JSON.parse(Buffer.from(m[1], 'base64url').toString('utf8'));
      claims = JSON.parse(Buffer.from(m[2], 'base64url').toString('utf8'));
    } catch (_) { throw new StoreError('invalid', '알림 서명'); }
    const key = head && head.alg === 'RS256' && typeof head.kid === 'string' ? await certOf(head.kid) : null;
    if (!key || !crypto.verify('RSA-SHA256', Buffer.from(`${m[1]}.${m[2]}`), key, Buffer.from(m[3], 'base64url'))) throw new StoreError('invalid', '알림 서명');
    const sec = now() / 1000;
    const ok = claims && ['https://accounts.google.com', 'accounts.google.com'].includes(claims.iss)
      && claims.aud === push.audience && claims.email === push.email && claims.email_verified === true
      && Number(claims.exp) > sec - 60 && Number(claims.iat) < sec + 300;
    if (!ok) throw new StoreError('invalid', '알림을 보낸 곳');
  }

  /** Pub/Sub 본문 → { id, kind: 'sub'|'once'|'voided'|'none', ref, orderId } */
  function parsePush(body) {
    const msg = body && body.message;
    let n;
    try { n = JSON.parse(Buffer.from(String(msg.data), 'base64').toString('utf8')); } catch (_) { throw new StoreError('invalid', '알림 내용'); }
    if (!n || n.packageName !== packageName) throw new StoreError('invalid', '다른 앱의 알림');
    const id = String(msg.messageId || msg.message_id || '');
    if (n.subscriptionNotification) return { id, kind: 'sub', ref: String(n.subscriptionNotification.purchaseToken || '') };
    if (n.oneTimeProductNotification) return { id, kind: 'once', ref: String(n.oneTimeProductNotification.purchaseToken || '') };
    if (n.voidedPurchaseNotification) {
      const v = n.voidedPurchaseNotification;
      return { id, kind: 'voided', productKind: v.productType === 2 ? 'once' : 'sub', ref: String(v.purchaseToken || ''), orderId: String(v.orderId || ''), partial: v.refundType === 2, at: Number(n.eventTimeMillis) || now() };
    }
    return { id, kind: 'none', ref: '' };
  }

  return { fetchSubscription, fetchProduct, acknowledge, consume, extend, listVoided, verifyPush, parsePush };
}

module.exports = { createGoogleStore, orderChain };
