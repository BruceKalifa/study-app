'use strict';
/**
 * 스토어와 맞추기 — 결제 확인, 확인 표시(acknowledge), 알림 처리, 보상 연장, 정해진 때의 재확인.
 *
 * 알림은 "이 결제를 다시 보라"는 신호로만 쓴다. 늘 스토어의 지금 상태를 물어 반영하므로 알림이 겹치거나 순서가 뒤바뀌어도 같다.
 * 같은 결제에 대한 일은 한 줄로 세운다: 먼저 물은 답이 나중에 도착해 새 상태를 덮지 못하게.
 */

const { HttpError } = require('../http-util');
const { StoreError } = require('./store-error');
const { DAY_MS, addMonths } = require('./dates');

const MIN = 60000;
const HOUR = 60 * MIN;
const SWEEP_WIDTH = 4; // 한 스토어에 한꺼번에 묻는 수
const MAX_TRIES = 6; // 보상 연장을 스토어에 부탁하는 횟수

/** save: 디스크에 있으면 true. touch: 급하지 않은 변경, 다음 저장 때 함께 쓴다 */
function createSync({ core, data, stores, save, touch, now, log }) {
  const locks = new Map();
  function withLock(key, fn) {
    const run = (locks.get(key) || Promise.resolve()).then(fn, fn);
    const tail = run.catch(() => {});
    locks.set(key, tail);
    tail.then(() => { if (locks.get(key) === tail) locks.delete(key); });
    return run;
  }
  const say = (what, e) => log(`${what}: ${e instanceof StoreError || e instanceof HttpError ? e.message : (e && e.stack) || e}`);

  /** 다음에 언제 다시 볼까 (0 = 그만 본다) */
  function schedule(p) {
    const t = now();
    let next = 0;
    if (data.heirs[p.key]) { p.nextCheckAt = 0; return; }
    if (p.status === 'pending') next = t < p.createdAt + 10 * DAY_MS ? t + HOUR : 0;
    else if (p.kind === 'once') {
      const s = core.semesterPeriods(p.uid).find((x) => x.p === p);
      if (s && t < s.endsAt) next = Math.min(t + DAY_MS, s.endsAt);
      else if (s && p.store === 'google' && !p.consumed) next = t; // 끝난 학기권은 다시 살 수 있게 마감한다
    } else if (['hold', 'paused'].includes(p.status)) next = t + 12 * HOUR;
    else if (core.subscriptionEnd(p, t)) next = t < p.endsAt ? Math.min(t + DAY_MS, p.endsAt + MIN) : t + 15 * MIN;
    else if (!p.replacedBy && t < p.endsAt + 7 * DAY_MS) next = t + DAY_MS; // 뒤늦은 결제 복구
    const unsure = p.payments.some((x) => x.paid === null);
    if (unsure) next = Math.min(next || Infinity, t + (t < p.createdAt + DAY_MS ? 30 * MIN : DAY_MS));
    if (core.wantsAck(p)) next = Math.min(next || Infinity, t + 10 * MIN);
    p.nextCheckAt = next;
  }

  /** 다시 확인한 때 말고 실제로 바뀐 것이 있을 때만 파일에 쓴다 */
  const stamp = (p) => JSON.stringify([data.seq, p, Object.keys(data.replaced).length], (k, v) => (['checkedAt', 'nextCheckAt', 'fails'].includes(k) ? undefined : v));
  const keep = (before, p) => { if (stamp(p) !== before) return save(); touch(); return true; };

  /** 스토어에 물어 반영한다 (줄을 선 상태에서 부른다). 주인을 모르는 결제면 null */
  async function pull({ store, kind, ref, env }, ctx) {
    const adapter = stores[store];
    if (!adapter) throw new HttpError(503, '아직 결제를 준비하고 있어요', 'not_ready');
    const known = new Map(((core.purchaseOf(store, ref) || {}).payments || []).map((x) => [x.payId.slice(store.length + 1), { paid: x.paid }]));
    const snap = kind === 'sub' ? await adapter.fetchSubscription(ref, known, env) : await adapter.fetchProduct(ref, known, env);
    const before = stamp(core.purchaseOf(store, ref));
    const p = core.applySnapshot(snap, ctx);
    if (!p) { log(`주인을 알 수 없는 ${store} 결제 알림`); return null; }
    schedule(p);
    const saved = await keep(before, p);
    if (saved && core.wantsAck(p)) {
      // 권한이 디스크에 남은 뒤에 확인 표시를 한다. 사흘 안에 못 하면 구글이 스스로 환불한다
      try {
        await adapter.acknowledge(p.kind, p.productId, p.ref);
        p.needsAck = false;
        schedule(p);
        await save();
      } catch (e) { say('결제 확인 표시 실패 (다시 시도합니다)', e); }
    }
    kick();
    return { p, snap, saved };
  }
  const refresh = (target, ctx) => withLock(core.keyOf(target.store, target.ref), () => pull(target, ctx));

  /** 정해진 때의 재확인 */
  function recheck(p) {
    return withLock(core.keyOf(p.store, p.ref), async () => {
      if (data.heirs[p.key]) p.nextCheckAt = 0;
      if (!p.nextCheckAt || p.nextCheckAt > now()) return; // 줄을 선 사이에 확인됐다
      const before = stamp(p);
      try {
        if (p.kind === 'once' && p.store === 'google' && !p.consumed && p.status === 'paid') {
          const s = core.semesterPeriods(p.uid).find((x) => x.p === p);
          if (s && s.endsAt <= now()) {
            await stores.google.consume(p.productId, p.ref);
            p.consumed = true;
            schedule(p);
            await save();
            return;
          }
        }
        await pull(p, { via: '정기 확인' });
      } catch (e) {
        p.fails = (p.fails || 0) + 1;
        p.nextCheckAt = now() + Math.min(6 * HOUR, 5 * MIN * 2 ** Math.min(p.fails, 10));
        if (e instanceof StoreError && e.kind === 'not_found') {
          // 구글은 끝난 지 60일이 지나면 토큰을 지운다. 끝난 결제는 그만 본다
          if (p.endsAt <= now() && p.kind === 'sub') p.nextCheckAt = 0;
        } else say('결제 다시 확인 실패', e);
        await keep(before, p);
      }
    });
  }

  // ── 보상: 결제일 연장 ──
  /** 응답을 못 받은 지난 부탁이 실제로 됐는가 */
  function wasExtended(p, ext) {
    if (p.lastPaymentId === ext.pay) return p.endsAt > ext.base + 12 * HOUR;
    const last = Math.max(...p.payments.map((x) => x.at));
    return last >= ext.want - 2 * DAY_MS; // 그사이 갱신됐다면, 미룬 날에 갱신됐는지 원래 날에 갱신됐는지로 안다
  }
  function extend(r) {
    const p = data.purchases[r.target];
    return withLock(core.keyOf(p.store, p.ref), async () => {
      if (r.status !== 'pending' && !r.ext) return;
      if (data.heirs[p.key]) { core.finishExtension(r, false, 0, '구독이 끝남'); await save(); return; }
      const later = () => { r.nextAt = now() + Math.min(6 * HOUR, 5 * MIN * 2 ** r.attempts); };
      let got;
      try { got = await pull(p, { via: '보상 연장' }); } catch (e) { say('보상 연장 전 확인 실패', e); later(); await save(); return; }
      if (r.ext && wasExtended(p, r.ext)) core.finishExtension(r, true, p.endsAt);
      else if (r.status !== 'pending') core.finishExtension(r, false, 0, '연장되지 않음');
      else if (!core.canExtend(p)) core.finishExtension(r, false, 0, '결제일을 미룰 수 없는 구독');
      else if (r.attempts >= MAX_TRIES) core.finishExtension(r, false, 0, '스토어가 연장하지 못함');
      else {
        const want = addMonths(p.endsAt, r.placed) - (r.cutMs || 0);
        r.ext = { base: p.endsAt, want, pay: p.lastPaymentId };
        r.attempts++;
        later();
        // 부탁하기 전에 적어 둔다: 도중에 꺼져도 두 번 미루지 않게. 적지 못했으면 이번에는 부탁하지 않는다
        if (!await save()) { r.ext = null; r.attempts--; return; }
        try {
          const end = await stores[p.store].extend(p.ref, { etag: got.snap.etag, ms: want - p.endsAt, requestId: r.id, env: p.env });
          core.finishExtension(r, true, end || want);
        } catch (e) {
          if (e instanceof StoreError && ['refused', 'not_found'].includes(e.kind)) core.finishExtension(r, false, 0, '스토어가 연장을 거절함');
          else say('보상 연장 실패 (다시 시도합니다)', e);
        }
      }
      schedule(p);
      await save();
    });
  }

  const kicks = new Map(); // store → { run, again }
  /** 밀린 연장을 바로 처리한다 (요청을 기다리게 하지 않는다). 스토어마다 따로 돌아 하나가 느려도 다른 쪽은 이어진다 */
  function kick() {
    return Promise.all(Object.keys(stores).map((store) => {
      const k = kicks.get(store) || {};
      kicks.set(store, k);
      k.again = true;
      k.run = k.run || (async () => {
        while (k.again) {
          k.again = false;
          for (const r of data.rewards.filter((x) => x.kind === 'store_extend' && (x.status === 'pending' || x.ext) && x.nextAt <= now())) {
            if (data.purchases[r.target].store === store) await extend(r);
          }
        }
      })().catch((e) => say('보상 연장', e)).finally(() => { k.run = null; });
      return k.run;
    }));
  }

  async function sweepVoided() {
    if (!stores.google || now() - data.voidedAt < 6 * HOUR) return;
    const from = now();
    const rows = await stores.google.listVoided(data.voidedAt ? data.voidedAt - DAY_MS : 0);
    for (const v of rows) await refunded('google', v.orderId, v.at);
    data.voidedAt = from;
    touch();
  }
  async function refunded(store, orderId, at) {
    const p = core.markRefunded(`${store}:${orderId}`, at);
    if (!p) return false;
    p.nextCheckAt = now();
    await save();
    kick();
    return true;
  }

  /** 한 스토어의 때가 된 확인: 놓친 환불, 때가 된 결제. 앞의 것이 아직 돌고 있으면 새로 시작하지 않는다 */
  const sweeps = new Map(); // store → 도는 중인 확인
  function sweep(store) {
    if (!sweeps.has(store)) {
      sweeps.set(store, (async () => {
        if (store === 'google') try { await sweepVoided(); } catch (e) { say('환불 목록 확인 실패', e); }
        const due = Object.values(data.purchases).filter((p) => p.store === store && p.nextCheckAt && p.nextCheckAt <= now());
        await Promise.all(Array.from({ length: SWEEP_WIDTH }, async () => { while (due.length) await recheck(due.shift()); }));
      })().catch((e) => say('정기 확인', e)).finally(() => { sweeps.delete(store); }));
    }
    return sweeps.get(store);
  }
  /** 정해진 때마다. 우리 서버만으로 되는 일(쿠폰 주기, 이용권 시작·끝)은 스토어를 기다리지 않고 먼저 끝낸다 */
  async function tick() {
    const changed = [core.issueCoupons(), core.settleAllCredits()].some(Boolean);
    for (const [id, t] of Object.entries(data.seen)) if (now() - t > 30 * DAY_MS) delete data.seen[id];
    if (changed) await save();
    await Promise.all([...Object.keys(stores).map(sweep), kick()]);
  }

  // ── 스토어 알림 ──
  /** 알림 하나를 처리한다. 다시 받아야 하면 오류를 던진다(스토어가 나중에 또 보낸다) */
  async function notified(store, note) {
    const seenId = note.id ? `${store}:${note.id}` : '';
    if (note.kind === 'none' || !note.ref || (seenId && data.seen[seenId])) return;
    let saved = true;
    try {
      const target = { store, kind: note.kind === 'voided' ? note.productKind : note.kind, ref: note.ref, env: note.env };
      if (note.kind === 'voided' && !note.partial && note.orderId) {
        if (!core.findPayment(`${store}:${note.orderId}`)) await refresh(target, { via: '스토어 알림' });
        await refunded(store, note.orderId, note.at);
      }
      const got = await refresh(target, { via: '스토어 알림' });
      saved = !got || got.saved;
    } catch (e) {
      const final = (e instanceof StoreError && e.kind !== 'unavailable') || (e instanceof HttpError && e.status < 500);
      say('스토어 알림 처리', e);
      if (!final) throw new HttpError(503, '잠시 뒤에 다시 보내 주세요', 'store_unavailable');
    }
    if (!saved) throw new HttpError(503, '잠시 뒤에 다시 보내 주세요', 'save_failed');
    // 같은 알림을 또 처리해도 결과가 같으므로 이것만으로는 파일을 쓰지 않는다
    if (seenId) { data.seen[seenId] = now(); touch(); }
  }

  /** 하던 일이 모두 끝날 때까지 (시험·종료용) */
  async function idle() {
    const busy = () => [...[...kicks.values()].map((k) => k.run), ...sweeps.values(), ...locks.values()].filter(Boolean);
    while (busy().length) await Promise.all(busy());
  }

  return { refresh, tick, kick, notified, idle };
}

module.exports = { createSync };
