'use strict';
/**
 * 관리자 숫자 — 원장(추가만 하는 기록)에서만 계산한다. 시험 결제는 모두 뺀다. 비율은 0~1.
 *
 *  쓰는 기록: sub(이용권 상태가 바뀔 때마다 한 줄), payment, refund, refund_undone, invite_sent, invite_canceled, pass_started,
 *            coupon_issued, coupon_used
 *  sub 의 eff 는 실제로 바뀐 때다. 서버가 꺼져 있어 늦게 안 갱신도 원래 때로 계산된다.
 *  초대권·쿠폰 비율은 "그달에 보낸(받은) 것" 가운데 지금까지 쓰인 것이다. 그래야 1을 넘지 않는다.
 */

const { monthRange, addMonthName } = require('./dates');

const MONTHLY = ['single_monthly', 'all_monthly'];
const ALL = [...MONTHLY, 'all_semester'];
const rate = (a, b) => (b > 0 ? Math.round((a / b) * 10000) / 10000 : null);

function readLedger(ledger) {
  const subs = new Map(); // 결제 key → [sub 기록]
  const pays = new Map(); // payId → { uid, at, refunded }
  const invites = new Map(); // id → { at, canceled, used }
  const coupons = new Map(); // id → { uid, at, usedAt }
  const passes = [];
  const undone = ledger.filter((e) => e.type === 'rollback'); // 상태를 되살리며 빠진 구간은 일어나지 않은 일이다
  for (const e of ledger) {
    if (e.test || undone.some((r) => r.from <= e.seq && e.seq <= r.to)) continue;
    if (e.type === 'sub') { if (!subs.has(e.key)) subs.set(e.key, []); subs.get(e.key).push(e); }
    else if (e.type === 'payment') pays.set(e.payId, { uid: e.uid, at: e.at, refunded: false });
    else if (e.type === 'refund' && pays.has(e.payId)) pays.get(e.payId).refunded = true;
    else if (e.type === 'refund_undone' && pays.has(e.payId)) pays.get(e.payId).refunded = false;
    else if (e.type === 'invite_sent') invites.set(e.inviteId, { at: e.t, canceled: false, used: false });
    else if (e.type === 'invite_canceled' && invites.has(e.inviteId)) invites.get(e.inviteId).canceled = true;
    else if (e.type === 'pass_started') {
      passes.push({ uid: e.uid, at: e.t });
      if (invites.has(e.inviteId)) invites.get(e.inviteId).used = true;
    } else if (e.type === 'coupon_issued') coupons.set(e.couponId, { uid: e.uid, at: e.t, usedAt: 0 });
    else if (e.type === 'coupon_used' && coupons.has(e.couponId)) coupons.get(e.couponId).usedAt = e.t;
  }
  for (const list of subs.values()) list.sort((a, b) => a.eff - b.eff || a.seq - b.seq);
  const paysOf = new Map(); // uid → [돌려받지 않은 결제의 때]
  for (const p of pays.values()) if (!p.refunded) { if (!paysOf.has(p.uid)) paysOf.set(p.uid, []); paysOf.get(p.uid).push(p.at); }
  return { subs, invites: [...invites.values()], coupons: [...coupons.values()], passes, paidSince: (uid, at) => (paysOf.get(uid) || []).some((t) => t >= at) };
}

/** 그 순간 이용 중인 사람: 요금제 → Set(uid) */
function activeAt(book, at) {
  const out = Object.fromEntries(ALL.map((p) => [p, new Set()]));
  for (const list of book.subs.values()) {
    let last = null;
    for (const e of list) { if (e.eff > at) break; last = e; }
    if (last && last.live && last.from <= at && at < last.endsAt && out[last.plan]) out[last.plan].add(last.uid);
  }
  return out;
}
const union = (sets) => new Set(sets.flatMap((s) => [...s]));

function monthNumbers(book, month, now) {
  const [start, next] = monthRange(month);
  const atStart = activeAt(book, Math.min(start, now));
  const atEnd = activeAt(book, Math.min(next, now));
  const stay = union(ALL.map((p) => atEnd[p])); // 다른 요금제로 옮긴 사람은 끊긴 사람이 아니다
  const churnOf = (set) => { const ended = [...set].filter((u) => !stay.has(u)).length; return { activeAtStart: set.size, ended, rate: rate(ended, set.size) }; };
  const inMonth = (t) => t >= start && t < next;
  const sent = book.invites.filter((x) => inMonth(x.at) && !x.canceled);
  const used = sent.filter((x) => x.used).length;
  const passes = book.passes.filter((x) => inMonth(x.at));
  const passPaid = passes.filter((x) => book.paidSince(x.uid, x.at)).length;
  const coupons = book.coupons.filter((x) => inMonth(x.at));
  const couponUsed = coupons.filter((x) => x.usedAt);
  const couponPaid = couponUsed.filter((x) => book.paidSince(x.uid, x.usedAt)).length;
  return {
    subscribers: Object.assign(Object.fromEntries(ALL.map((p) => [p, atEnd[p].size])), { total: stay.size }),
    churn: Object.assign(churnOf(union(MONTHLY.map((p) => atStart[p]))), { byPlan: Object.fromEntries(MONTHLY.map((p) => [p, churnOf(atStart[p])])) }),
    invites: { sent: sent.length, used, rate: rate(used, sent.length) },
    coupons: { issued: coupons.length, used: couponUsed.length, paid: couponPaid, useRate: rate(couponUsed.length, coupons.length), paidRate: rate(couponPaid, couponUsed.length) },
    passes: { users: passes.length, paid: passPaid, rate: rate(passPaid, passes.length) },
  };
}

/** 고른 달의 숫자와, 그달까지 여섯 달의 흐름 */
function computeMetrics(ledger, month, now) {
  const book = readLedger(ledger);
  const months = [];
  for (let i = 5; i >= 0; i--) {
    const m = addMonthName(month, -i);
    const x = monthNumbers(book, m, now);
    months.push({ month: m, total: x.subscribers.total, churn: x.churn.rate, inviteRate: x.invites.rate, paidRate: x.passes.rate, couponUseRate: x.coupons.useRate, couponPaidRate: x.coupons.paidRate });
  }
  return Object.assign({ month, now }, monthNumbers(book, month, now), { months });
}

module.exports = { computeMetrics };
