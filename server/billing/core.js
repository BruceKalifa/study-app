'use strict';
/**
 * 요금제의 규칙 — 결제, 이용 권한, 쿠폰, 초대권, 무료 이용권, 보상 (약속: docs/billing-api.md)
 *
 * 지금 상태는 DATA_DIR/billing.json 한 파일이다. 새 원장 줄(왜 바뀌었는지 적는, 추가만 하는 기록)도 상태와 함께
 * 한 번에(원자적으로) 저장한 뒤 원장 파일로 옮긴다 (ledger.js). 둘이 어긋날 수 없게 하려는 것이다.
 *
 * 여기의 함수는 모두 기다림(await) 없이 확인과 변경을 한 번에 끝낸다. 그래서 요청이 동시에 와도
 * 초대권 한 장으로 링크 두 개가 나오거나 쿠폰이 두 번 쓰이지 않는다. 스토어 통신은 sync.js 가 맡는다.
 */

const crypto = require('crypto');
const { HttpError } = require('../http-util');
const { PLANS, PLAN_IDS, defaults, applyPatch, withDefaults } = require('./config');
const { DAY_MS, dayOf, endOfDay, addDays, addMonths } = require('./dates');

const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // 헷갈리는 0/O, 1/I 제외
const CODE_LEN = 8;
const CODE_RE = /^[A-Z0-9]{8}$/;
const LIVE = ['active', 'grace', 'canceled'];
/** 자동 갱신이 스토어에서 확인되지 않을 때(처리 지연·스토어 장애) 닫지 않고 기다리는 시간 */
const RENEW_WAIT_MS = 3 * DAY_MS;
/** 지운 계정이 쿠폰을 쓴 휴대폰 번호의 값을 남겨 두는 기간 (개인정보처리방침에 적은 1년) */
const LEFT_MS = 365 * DAY_MS;

const emptyData = () => ({
  version: 1, config: defaults(), configUpdatedAt: 0, knownProducts: {}, seq: 0,
  tags: {}, purchases: {}, payIndex: {}, replaced: {}, heirs: {},
  tickets: [], invites: [], passes: [], coupons: {}, rewards: [], credits: [], debts: [],
  phones: {}, userPhones: {}, seen: {}, voidedAt: 0, ledger: [],
});

const newId = (prefix) => `${prefix}_${Date.now().toString(36)}${crypto.randomBytes(6).toString('hex')}`;
const deny = (code, message, status = 409) => new HttpError(status, message, code);

/** 홍길동 → 홍*동, 이솔 → 이* */
function maskName(name) {
  const a = Array.from(String(name || '').trim());
  if (a.length < 2) return a.length ? '*' : '';
  return a.length === 2 ? `${a[0]}*` : a[0] + '*'.repeat(a.length - 2) + a[a.length - 1];
}

/** 배열이나 객체의 값들을 키(대개 uid)로 바로 찾는다. 줄이 늘면 add 로 함께 적는다 */
function indexBy(rows, keyOf) {
  const map = new Map();
  const add = (row) => { const k = keyOf(row); if (!k) return; if (map.has(k)) map.get(k).push(row); else map.set(k, [row]); };
  rows.forEach(add);
  return { add, of: (k) => map.get(k) || [], one: (k) => (map.get(k) || [])[0] || null };
}

/**
 * @param {{ data: any, accounts: any, subjects: () => {id: string, name: string}[], secret: string, now: () => number,
 *           phoneAvailable: boolean, storeReady: (store: string) => boolean, ledgered: () => number }} deps
 */
function createCore({ data, accounts, subjects, secret, now, phoneAvailable, storeReady, ledgered }) {
  data.config = withDefaults(data.config);
  const cfg = () => data.config;

  const by = {
    purchase: indexBy(Object.values(data.purchases), (x) => x.uid),
    ticket: indexBy(data.tickets, (x) => x.uid), ticketPay: indexBy(data.tickets, (x) => x.payId), ticketId: indexBy(data.tickets, (x) => x.id),
    sent: indexBy(data.invites, (x) => x.from), used: indexBy(data.invites, (x) => x.usedBy), code: indexBy(data.invites, (x) => x.code),
    pass: indexBy(data.passes, (x) => x.uid), passInvite: indexBy(data.passes, (x) => x.inviteId),
    credit: indexBy(data.credits, (x) => x.uid), reward: indexBy(data.rewards, (x) => x.uid), rewardInvite: indexBy(data.rewards, (x) => x.inviteId),
    debt: indexBy(data.debts, (x) => x.uid),
  };
  function put(list, row, ...indexes) {
    list.push(row);
    for (const i of indexes) i.add(row);
    return row;
  }

  function record(type, fields) {
    while (data.ledger.length && data.ledger[0].seq <= ledgered()) data.ledger.shift(); // 원장 파일에 붙인 것은 뺀다
    data.ledger.push(Object.assign({ seq: ++data.seq, t: now(), type }, fields));
  }

  // ── 계정 표시: 결제에 붙여 누구의 결제인지 확인한다. 애플은 UUID 모양만 받는다 ──
  function tagOf(uid) {
    const h = crypto.createHmac('sha256', secret).update(`tag:${uid}`).digest('hex');
    const variant = ((parseInt(h[16], 16) & 3) | 8).toString(16);
    return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-${variant}${h.slice(17, 20)}-${h.slice(20, 32)}`;
  }
  /** 알림이 앱보다 먼저 와도 주인을 찾을 수 있게 적어 둔다. 새로 적었으면 true */
  function issueTag(uid) {
    const tag = tagOf(uid);
    if (data.tags[tag] === uid) return false;
    data.tags[tag] = uid;
    return true;
  }

  // ── 과목 ──
  const subjectIds = () => new Set(subjects().map((s) => s.id));
  function needSubject(v) {
    const id = typeof v === 'string' ? v.trim() : '';
    if (!id || !subjectIds().has(id)) throw deny('bad_subject', '과목을 골라 주세요', 400);
    return id;
  }

  // ── 전체 무료 ──
  function freeState(t = now()) {
    const f = cfg().freeForAll;
    const until = f.until ? endOfDay(f.until) : null;
    return { active: f.enabled && (until === null || t <= until), until: f.enabled ? until : null };
  }

  // ───────────────────────── 이용 권한 ─────────────────────────
  const purchasesOf = (uid) => by.purchase.of(uid);
  const lastPayment = (p) => p.payments.reduce((a, b) => (!a || b.at > a.at ? b : a), null);
  const refundedNow = (p) => { const l = lastPayment(p); return !!(l && l.refundedAt); };

  /** 구독이 언제까지 열려 있는가 (닫혔으면 0) */
  function subscriptionEnd(p, t) {
    if (p.kind !== 'sub' || p.replacedBy || !LIVE.includes(p.status) || refundedNow(p)) return 0;
    if (t < p.endsAt) return p.endsAt;
    // 자동 갱신 중이면 확인될 때까지 닫지 않고 기다린다. 스토어가 끝났다고 답하면 상태가 바뀌어 바로 닫힌다
    return p.autoRenew && t < p.endsAt + RENEW_WAIT_MS ? p.endsAt : 0;
  }

  /** 이 학기권에 붙은 보상들 */
  const extensionsOf = (p) => by.reward.of(p.uid).filter((r) => r.kind === 'semester_extend' && r.status === 'granted' && r.target === p.key);
  /** 한 학기권의 기간들. 겹쳐 사면 뒤에 이어 붙고, 앞의 것을 환불하면 뒤의 것이 제자리로 온다 */
  function semesterPeriods(uid) {
    const list = purchasesOf(uid).filter((p) => p.kind === 'once' && p.status === 'paid' && p.payments.length && !refundedNow(p))
      .sort((a, b) => lastPayment(a).at - lastPayment(b).at || (a.key < b.key ? -1 : 1));
    let cursor = 0;
    return list.map((p) => {
      const from = Math.max(lastPayment(p).at, cursor);
      const more = extensionsOf(p);
      cursor = addMonths(from, p.months + more.reduce((n, r) => n + r.placed, 0)) - more.reduce((n, r) => n + (r.cutMs || 0), 0);
      return { p, from, endsAt: cursor };
    });
  }

  /** 지금 열려 있는 권한들 (전체 무료는 빼고) */
  function openRights(uid, t) {
    const out = [];
    for (const p of purchasesOf(uid)) {
      const end = subscriptionEnd(p, t);
      if (end) out.push({ source: 'subscription', all: PLANS[p.plan].allSubjects, subjectId: p.subjectId || '', until: end, renews: p.autoRenew });
    }
    const semesters = semesterPeriods(uid);
    if (semesters.some((s) => s.from <= t && t < s.endsAt)) {
      out.push({ source: 'semester', all: true, until: semesters[semesters.length - 1].endsAt, renews: false });
    }
    const c = data.coupons[uid];
    if (c && c.startedAt && t < c.endsAt) out.push({ source: 'coupon', all: true, until: c.endsAt, renews: false });
    for (const x of by.pass.of(uid)) if (t < x.endsAt) out.push({ source: 'pass', all: false, subjectId: x.subjectId, until: x.endsAt, renews: false });
    const running = by.credit.of(uid).find((x) => x.status === 'running' && t < x.endsAt);
    if (running) out.push({ source: 'credit', all: true, until: running.endsAt, renews: false });
    return out;
  }
  /** 쿠폰·초대 이용권을 지금 쓰면 겹쳐서 버리게 되는가. 쌓인 이용권(credit)은 다른 권한이 생기면 스스로 멈추므로 빼고 본다 */
  const inUse = (uid, t) => openRights(uid, t).some((r) => r.source !== 'credit');

  /**
   * 보상으로 쌓인 이용권: 다른 권한이 모두 끝나면 저절로 시작하고, 다른 권한이 생기면 남은 시간을 간직한 채 멈춘다.
   * @returns {boolean} 바뀐 것이 있으면 true
   */
  function settleCredits(uid) {
    let changed = false;
    const mine = by.credit.of(uid).filter((x) => ['waiting', 'running'].includes(x.status));
    while (mine.length) {
      const t = now();
      const running = mine.find((x) => x.status === 'running');
      const busy = freeState(t).active || inUse(uid, t);
      if (running && running.endsAt <= t) {
        running.status = 'done';
        record('credit_done', { uid, creditId: running.id });
      } else if (running && busy) {
        running.leftMs = running.endsAt - t;
        running.usedMs = usedOf(running, t);
        running.status = 'waiting';
        record('credit_paused', { uid, creditId: running.id, leftMs: running.leftMs, why: '다른 권한이 생김' });
      } else if (!running && !busy) {
        // 결제가 밀린 구독은 아직 끝난 것이 아니다. 고치면 다시 이어지므로 이용권을 먼저 쓰지 않는다
        if (purchasesOf(uid).some((p) => p.kind === 'sub' && !p.replacedBy && ['hold', 'paused'].includes(p.status) && !refundedNow(p))) break;
        const next = mine.find((x) => x.status === 'waiting' && x.leftMs !== null) || mine.find((x) => x.status === 'waiting');
        if (!next) break;
        next.status = 'running';
        next.startedAt = t;
        next.endsAt = next.leftMs !== null ? t + next.leftMs : addMonths(t, next.months) - (next.cutMs || 0);
        next.leftMs = null;
        record('credit_started', { uid, creditId: next.id, endsAt: next.endsAt });
      } else break;
      changed = true;
    }
    return changed;
  }
  /** 이 이용권을 지금까지 쓴 시간 */
  const usedOf = (c, t) => (c.usedMs || 0) + (c.status === 'running' ? Math.max(0, Math.min(t, c.endsAt) - c.startedAt) : 0);
  function settleAllCredits() {
    const uids = new Set(data.credits.filter((x) => ['waiting', 'running'].includes(x.status)).map((x) => x.uid));
    return [...uids].filter((uid) => settleCredits(uid)).length > 0;
  }

  function accessOf(u) {
    const t = now();
    const grace = cfg().offlineGraceDays * DAY_MS;
    if (u.role !== 'student') return { all: true, subjects: [], until: null, offlineUntil: t + grace, source: 'free' };
    const free = freeState(t);
    if (free.active) return { all: true, subjects: [], until: free.until, offlineUntil: free.until === null ? t + grace : Math.min(t + grace, free.until), source: 'free' };
    const rights = openRights(u.id, t);
    if (!rights.length) return { all: false, subjects: [], until: null, offlineUntil: 0, source: 'none' };
    const whole = rights.filter((r) => r.all);
    const used = whole.length ? whole : rights;
    const until = Math.max(...used.map((r) => r.until));
    return {
      all: whole.length > 0,
      subjects: whole.length ? [] : [...new Set(rights.map((r) => r.subjectId).filter(Boolean))],
      until,
      // 저절로 갱신되는 구독은 인터넷이 없는 동안 갱신됐을 수 있어 끝나는 날을 넘겨서도 잠깐 열어 둔다
      offlineUntil: used.some((r) => r.renews) ? t + grace : Math.min(t + grace, until),
      source: used[0].source,
    };
  }
  /** 이 과목들이 모두 열려 있는가. 과목을 모르는 교재는 전 과목 이용자만 본다 */
  function covers(u, ids) {
    const a = accessOf(u);
    return a.all || (ids.length > 0 && ids.every((id) => a.subjects.includes(id)));
  }

  function subscriptionView(uid) {
    const t = now();
    const semesters = semesterPeriods(uid);
    const rows = purchasesOf(uid).filter((p) => p.status !== 'pending' && !p.replacedBy).map((p) => {
      if (p.kind === 'sub') return { p, open: subscriptionEnd(p, t) > 0, endsAt: p.endsAt };
      const s = semesters.find((x) => x.p === p);
      // 이어 산 학기권은 하나로 보여 준다
      return { p, open: !!s && t < s.endsAt, endsAt: s ? semesters[semesters.length - 1].endsAt : p.endedAt || p.startAt };
    });
    if (!rows.length) return null;
    const rank = (r) => (r.open ? 2 + (PLANS[r.p.plan].allSubjects ? 1 : 0) : 0);
    const { p, open, endsAt } = rows.sort((a, b) => rank(b) - rank(a) || b.endsAt - a.endsAt)[0];
    const single = !PLANS[p.plan].allSubjects;
    return {
      plan: p.plan, status: !open ? 'expired' : p.kind === 'once' ? 'active' : p.status, autoRenew: open && !!p.autoRenew, endsAt, store: p.store,
      subjectId: single ? p.subjectId || null : null, nextSubjectId: p.nextSubjectId || null, needsSubject: open && single && !p.subjectId,
    };
  }

  // ───────────────────────── 휴대폰 ─────────────────────────
  const phonesOf = (uid) => data.userPhones[uid] || [];
  function addPhone(uid, hash) {
    const mine = (data.userPhones[uid] ||= []);
    if (!mine.includes(hash)) mine.push(hash);
    const people = (data.phones[hash] ||= []);
    if (!people.includes(uid)) people.push(uid);
    record('phone_verified', { uid });
    // 초대한 사람과 결제한 친구가 같은 번호로 밝혀지면 보상을 거둔다
    for (const id of samePerson(uid)) for (const inv of [...by.sent.of(id), ...by.used.of(id)]) if (inv.usedBy) reconcileReward(inv);
  }
  /** 같은 번호를 인증한 적이 있는 모든 계정 (자기 자신 포함) — 한 사람으로 본다 */
  const samePerson = (uid) => [...new Set([uid, ...phonesOf(uid).flatMap((h) => data.phones[h] || [])])];

  function sameHuman(a, b) { const mine = samePerson(a); return samePerson(b).some((id) => mine.includes(id)); }

  // ───────────────────────── 가입 쿠폰 ─────────────────────────
  /** 줄 때가 됐으면 한 장 준다 (계정당 평생 한 장, 개월 수는 받은 때 값). 새로 줬으면 true */
  function issueCoupon(u) {
    const c = cfg().signupCoupon;
    const today = dayOf(now());
    if (u.role !== 'student' || data.coupons[u.id] || !c.enabled || (c.from && today < c.from) || (c.to && today > c.to)) return false;
    const id = newId('cp');
    data.coupons[u.id] = { id, months: c.months, issuedAt: now(), startedAt: 0, endsAt: 0 };
    record('coupon_issued', { uid: u.id, couponId: id, months: c.months });
    return true;
  }
  const issueCoupons = () => accounts.allStudents().filter((u) => issueCoupon(u)).length > 0;
  const couponLate = () => { const { useBy } = cfg().signupCoupon; return !!useBy && dayOf(now()) > useBy; };

  function couponView(uid) {
    const row = data.coupons[uid];
    if (!row) return null;
    const base = { id: row.id, months: row.months, startedAt: row.startedAt || null, endsAt: row.endsAt || null, needsPhone: false };
    if (row.startedAt) return Object.assign(base, { status: now() < row.endsAt ? 'active' : 'ended', useBy: null });
    const { useBy, requirePhone } = cfg().signupCoupon;
    const late = couponLate();
    return Object.assign(base, { status: late ? 'expired' : 'available', useBy, needsPhone: !late && requirePhone && !phonesOf(uid).length });
  }

  function useCoupon(u) {
    const t = now();
    if (freeState(t).active) throw deny('free_for_all', '지금은 모두 무료예요. 쿠폰은 나중에 쓰세요');
    issueCoupon(u);
    const row = data.coupons[u.id];
    if (!row) throw deny('none', '쓸 수 있는 쿠폰이 없어요');
    if (row.startedAt) throw deny('used', '이미 쓴 쿠폰이에요');
    if (couponLate()) throw deny('expired', '쿠폰을 쓸 수 있는 기간이 끝났어요');
    if (cfg().signupCoupon.requirePhone) {
      if (!phonesOf(u.id).length) throw deny('phone_needed', '휴대폰 인증을 먼저 해 주세요', 403);
      if (samePerson(u.id).some((id) => data.coupons[id] && data.coupons[id].startedAt)) throw deny('used', '이 휴대폰 번호로 이미 쿠폰을 썼어요');
    }
    if (inUse(u.id, t)) throw deny('already_active', '지금 이용 중이에요. 이용 기간이 끝난 뒤에 쓰면 쿠폰을 아낄 수 있어요');
    row.startedAt = t;
    row.endsAt = addMonths(t, row.months);
    record('coupon_used', { uid: u.id, couponId: row.id, months: row.months, endsAt: row.endsAt });
    settleCredits(u.id);
  }

  // ───────────────────────── 지운 계정 ─────────────────────────
  /** 계정을 지웠다. 쿠폰이나 무료 이용을 쓴 휴대폰 번호의 값(되돌릴 수 없는 해시)만 다시 받지 못하게 LEFT_MS 동안 남긴다 */
  function forget(uid) {
    for (const inv of by.sent.of(uid)) {
      if (inv.usedBy || inv.canceledAt) continue;
      inv.canceledAt = now();
      const ticket = by.ticketId.one(inv.ticketId);
      ticket.status = 'void';
      ticket.why = 'left';
      record('invite_canceled', { uid, inviteId: inv.id, ticketId: inv.ticketId, ticket: 'void' });
    }
    if (!purchasesOf(uid).length) for (const [tag, id] of Object.entries(data.tags)) if (id === uid) delete data.tags[tag];
    const coupon = data.coupons[uid];
    if (phonesOf(uid).length && ((coupon && coupon.startedAt) || by.pass.of(uid).length)) (data.left ||= {})[uid] = now();
    else dropPerson(uid);
  }
  function dropPerson(uid) {
    for (const h of phonesOf(uid)) {
      const rest = (data.phones[h] || []).filter((id) => id !== uid);
      if (rest.length) data.phones[h] = rest; else delete data.phones[h];
    }
    delete data.userPhones[uid];
    delete data.coupons[uid];
    if (data.left) delete data.left[uid];
  }
  /** 남겨 둘 기간이 지난 것을 지운다. 지운 것이 있으면 true */
  function dropLeft() {
    const old = Object.entries(data.left || {}).filter(([, at]) => now() - at > LEFT_MS);
    for (const [uid] of old) dropPerson(uid);
    return old.length > 0;
  }

  // ───────────────────────── 초대권 ─────────────────────────
  function inviteWindow() {
    const c = cfg().invite;
    const to = c.examDate ? addDays(c.examDate, -7 * c.stopWeeksBefore) : null;
    const today = dayOf(now());
    let reason = null;
    if (!c.enabled) reason = 'off';
    else if (!c.semesterStart || !to) reason = 'not_set';
    else if (today < c.semesterStart) reason = 'before';
    else if (today > to) reason = 'after';
    return { open: reason === null, from: c.semesterStart, to, reason };
  }
  function ticketsOf(uid) {
    const mine = by.ticket.of(uid).filter((x) => x.status !== 'void');
    return { left: mine.filter((x) => x.status === 'free').length, total: mine.length };
  }

  /** 초대로 들어온 친구가 그 뒤에 실제로 낸 돈 (시험 결제·0원 제외) */
  const friendPayments = (inv) => purchasesOf(inv.usedBy).filter((p) => !p.test).flatMap((p) => p.payments)
    .filter((x) => x.paid === true && x.at >= inv.usedAt).sort((a, b) => a.at - b.at);

  function inviteView(inv) {
    const t = now();
    const friend = inv.usedBy ? accounts.userById(inv.usedBy) : null;
    const pass = inv.usedBy ? by.passInvite.one(inv.id) : null;
    const pays = inv.usedBy ? friendPayments(inv) : [];
    let status;
    if (!inv.usedBy) status = inviteWindow().reason === 'after' ? 'expired' : 'sent';
    else if (pays.length) status = pays.some((x) => !x.refundedAt) ? 'paid' : 'refunded';
    else status = pass && t < pass.endsAt ? 'using' : 'ended';
    return {
      id: inv.id, code: inv.code, url: cfg().links.publicBase ? `${cfg().links.publicBase}/i/${inv.code}` : '',
      status, sentAt: inv.at, friend: friend ? maskName(friend.name) : null, passEndsAt: pass ? pass.endsAt : null,
    };
  }
  function shareText() {
    const c = cfg().invite;
    return c.shareText || `솔빗을 ${c.passMonths === 1 ? '한 달' : `${c.passMonths}개월`} 동안 무료로 쓸 수 있는 초대장이에요. 보고 싶은 과목 하나를 골라 보세요.`;
  }
  function invitesView(uid) {
    return {
      window: inviteWindow(),
      tickets: ticketsOf(uid),
      invites: by.sent.of(uid).filter((x) => !x.canceledAt).sort((a, b) => b.at - a.at).map(inviteView),
      rewards: by.reward.of(uid).slice().sort((a, b) => b.at - a.at)
        .map((r) => ({ id: r.id, kind: r.kind, months: r.months, status: r.status, at: r.at })),
      shareText: shareText(),
    };
  }

  function createInvite(u) {
    if (freeState().active) throw deny('free_for_all', '지금은 모두 무료라 초대권이 없어도 돼요. 초대권은 아껴 두세요');
    const w = inviteWindow();
    if (!w.open) throw deny('window_closed', '지금은 초대권을 보낼 수 있는 기간이 아니에요');
    const ticket = by.ticket.of(u.id).find((x) => x.status === 'free');
    if (!ticket) throw deny('no_tickets', '남은 초대권이 없어요');
    // 보내는 사람의 번호를 알아야 자기 자신을 초대하는 것을 가릴 수 있다
    if (!phonesOf(u.id).length) throw deny('phone_needed', '휴대폰 인증을 먼저 해 주세요', 403);
    let code;
    do { code = Array.from(crypto.randomBytes(CODE_LEN), (b) => CODE_ALPHABET[b % 32]).join(''); } while (by.code.one(code));
    const c = cfg().invite;
    // 보낼 때 약속한 무료 기간과 보상은 나중에 설정이 바뀌어도 지킨다. 사용 기한만 지금 설정(보낼 수 있는 기간의 끝)을 따른다
    const inv = { id: newId('iv'), code, from: u.id, ticketId: ticket.id, at: now(), passMonths: c.passMonths, rewardMonths: c.rewardMonths, usedBy: null, usedAt: 0, canceledAt: 0 };
    ticket.status = 'sent';
    put(data.invites, inv, by.sent, by.code);
    record('invite_sent', { uid: u.id, inviteId: inv.id, ticketId: ticket.id });
    return { invite: inviteView(inv), tickets: ticketsOf(u.id) };
  }

  function cancelInvite(u, id) {
    const inv = by.sent.of(u.id).find((x) => x.id === id && !x.canceledAt);
    if (!inv) throw deny('invalid', '없는 초대장이에요', 404);
    if (inv.usedBy) throw deny('used', '친구가 이미 쓴 초대장이라 취소할 수 없어요');
    inv.canceledAt = now();
    const ticket = by.ticketId.one(inv.ticketId);
    const pay = findPayment(ticket.payId);
    // 그사이 환불된 결제의 초대권은 돌려주지 않는다
    if (pay && pay.refundedAt) { ticket.status = 'void'; ticket.why = 'refund'; } else ticket.status = 'free';
    record('invite_canceled', { uid: u.id, inviteId: inv.id, ticketId: inv.ticketId, ticket: ticket.status });
    return { ok: true, tickets: ticketsOf(u.id) };
  }

  function findInvite(v) {
    const code = typeof v === 'string' ? v.trim().toUpperCase().replace(/[\s-]/g, '') : '';
    return CODE_RE.test(code) ? by.code.one(code) : null;
  }
  /** 왜 못 쓰는 코드인가 (쓸 수 있으면 null) */
  function inviteProblem(inv) {
    if (!inv) return 'invalid';
    if (inv.canceledAt) return 'canceled';
    if (inv.usedBy) return 'used';
    const { reason } = inviteWindow();
    return reason === 'after' ? 'expired' : reason; // off · before · not_set · null
  }
  /** 가입에 쓸 수 있는 초대 코드면 { code, id }. 취소하고 다시 만든 링크도 같은 초대장으로 세도록 id 는 초대권의 것이다 */
  function inviteFor(v) { const inv = findInvite(v); return inviteProblem(inv) === null ? { code: inv.code, id: inv.ticketId } : null; }
  function inviteInfo(code) {
    const inv = findInvite(code);
    const reason = inviteProblem(inv) || (freeState().active ? 'free_for_all' : null);
    const from = inv ? accounts.userById(inv.from) : null;
    const { androidApp, iosApp } = cfg().links;
    return { valid: reason === null, reason, from: from ? maskName(from.name) : '', months: inv ? inv.passMonths : cfg().invite.passMonths, links: { androidApp, iosApp } };
  }

  /** 이 사람이 초대 무료 이용을 못 쓰는 까닭 (휴대폰 인증 여부는 따로) */
  function inviteBar(uid) {
    if (freeState().active) return 'free_for_all';
    const people = samePerson(uid);
    // 돈을 냈는지 아직 확인하지 못한 결제도 "구독했던 것"으로 본다. 시험 결제는 뺀다
    if (people.some((id) => purchasesOf(id).some((p) => !p.test && p.payments.some((x) => x.paid !== false)))) return 'subscribed';
    if (people.some((id) => by.pass.of(id).length)) return 'used';
    return null;
  }

  const SAY = {
    free_for_all: '지금은 모두 무료예요. 초대장은 나중에 쓰세요',
    subscribed: '구독한 적이 있으면 초대장을 쓸 수 없어요',
    used: '무료 이용은 한 사람당 한 번만 할 수 있어요',
  };
  function redeem(u, body) {
    const t = now();
    if (freeState(t).active) throw deny('free_for_all', SAY.free_for_all);
    const inv = findInvite(body.code);
    const why = inviteProblem(inv);
    if (why === 'invalid' || why === 'canceled') throw deny('invalid', '쓸 수 없는 초대 코드예요. 친구에게 다시 확인해 주세요', 404);
    if (why === 'used') throw deny('used', inv.usedBy === u.id ? '이미 쓴 초대장이에요' : '다른 사람이 이미 쓴 초대장이에요');
    if (why) throw deny('expired', '지금은 쓸 수 없는 초대장이에요');
    if (sameHuman(inv.from, u.id)) throw deny('self', '내가 보낸 초대장은 내가 쓸 수 없어요');
    const bar = inviteBar(u.id);
    if (bar) throw deny(bar, SAY[bar]);
    if (!phonesOf(u.id).length) throw deny('phone_needed', '휴대폰 인증을 먼저 해 주세요', 403);
    if (inUse(u.id, t)) throw deny('already_active', '지금 이용 중이에요. 이용 기간이 끝난 뒤에 쓰면 무료 기간을 아낄 수 있어요');
    const subjectId = needSubject(body.subjectId);
    inv.usedBy = u.id;
    inv.usedAt = t;
    by.used.add(inv);
    const pass = { id: newId('ps'), uid: u.id, inviteId: inv.id, subjectId, startedAt: t, endsAt: addMonths(t, inv.passMonths) };
    put(data.passes, pass, by.pass, by.passInvite);
    record('pass_started', { uid: u.id, inviteId: inv.id, passId: pass.id, subjectId, endsAt: pass.endsAt });
    settleCredits(u.id);
  }

  // ───────────────────────── 결제 ─────────────────────────
  function findPayment(payId) {
    const p = data.purchases[data.payIndex[payId]];
    return (p && p.payments.find((x) => x.payId === payId)) || null;
  }

  const productKey = (store, id, basePlan) => `${store}:${id}${basePlan ? `:${basePlan}` : ''}`;
  /** 스토어 상품 → 요금제. 설정에서 상품을 바꿔도 예전 상품으로 구독 중인 사람을 알아볼 수 있게 지난 상품도 기억한다 */
  function planOf(store, id, basePlan) {
    if (!id) return null;
    for (const plan of PLAN_IDS) {
      const p = cfg().products[plan];
      if (store === 'apple' ? p.appleProductId === id : p.googleProductId === id && (!p.googleBasePlanId || p.googleBasePlanId === (basePlan || ''))) return plan;
    }
    return data.knownProducts[productKey(store, id, basePlan)] || data.knownProducts[productKey(store, id)] || null;
  }
  /** 구글은 구독과 한 번 결제를 묻는 주소가 달라서 상품 id 만으로 종류를 먼저 안다 */
  function googleKind(id) {
    const plan = PLAN_IDS.find((x) => id && cfg().products[x].googleProductId === id)
      || Object.entries(data.knownProducts).filter(([k]) => k === `google:${id}` || k.startsWith(`google:${id}:`)).map(([, v]) => v)[0];
    return plan ? (PLANS[plan].autoRenew ? 'sub' : 'once') : null;
  }
  function rememberProducts() {
    for (const plan of PLAN_IDS) {
      const p = cfg().products[plan];
      if (p.googleProductId) data.knownProducts[productKey('google', p.googleProductId, p.googleBasePlanId)] = plan;
      if (p.appleProductId) data.knownProducts[productKey('apple', p.appleProductId)] = plan;
    }
  }

  /** 결제 하나를 가리키는 이름. 구글 토큰은 길고 비밀이라 해시로 */
  const keyOf = (store, ref) => (store === 'google' ? `google:${crypto.createHash('sha256').update(ref).digest('hex').slice(0, 40)}` : `apple:${ref}`);

  /** 이 결제의 지금 기록. 애플은 주인이 바뀌어도 번호가 같아서 이어받은 기록을 따라간다 */
  function keyNow(store, ref) {
    let key = keyOf(store, ref);
    while (data.heirs[key]) key = data.heirs[key];
    return key;
  }
  const purchaseOf = (store, ref) => data.purchases[keyNow(store, ref)] || null;

  function plansView(u) {
    const plans = [];
    for (const id of PLAN_IDS) {
      const p = cfg().products[id];
      const google = storeReady('google') ? p.googleProductId : '';
      const apple = storeReady('apple') ? p.appleProductId : '';
      if (!google && !apple) continue;
      plans.push({
        id, autoRenew: PLANS[id].autoRenew, allSubjects: PLANS[id].allSubjects, months: PLANS[id].months || cfg().semesterMonths,
        google: { productId: google, basePlanId: google ? p.googleBasePlanId : '' }, apple: { productId: apple },
      });
    }
    const closedReason = freeState().active ? 'free_for_all' : plans.length ? null : 'not_ready';
    return { open: closedReason === null, closedReason, accountTag: tagOf(u.id), plans };
  }

  /** 이 결제가 누구 것인가. 다른 사람 것이면 오류, 알 수 없으면 null */
  function ownerOf(snap, existing, uid) {
    const other = () => deny('other_account', '다른 계정에서 결제한 구독이에요. 결제할 때 쓴 계정으로 로그인해 주세요');
    const tag = snap.accountTag.toLowerCase();
    let owner = existing ? existing.uid : null;
    if (!owner && tag) {
      owner = data.tags[tag] || (uid && tag === tagOf(uid) ? uid : null);
      if (!owner) { if (uid) throw other(); return null; }
    }
    for (const ref of [snap.linkedRef, snap.expiredRef]) {
      const p = !owner && ref ? data.purchases[keyOf(snap.store, ref)] : null;
      if (p) owner = p.uid;
    }
    if (uid && owner && owner !== uid) throw other();
    return owner || uid || null; // 표시가 없는 결제(스토어에서 바로 산 경우)는 처음 가져온 계정의 것이 되고, 그 뒤로는 바뀌지 않는다
  }

  /**
   * 애플은 끝난 구독을 같은 Apple ID 로 다시 사면 같은 번호(originalTransactionId)를 이어 쓰기도 한다. 그때 솔빗 계정은 다를 수 있다.
   * 구독이 끊겼다가 새로 시작한 첫 거래에 다른 계정의 표시가 있으면 그 거래부터는 그 계정의 것이다.
   * 살아 있는 동안의 갱신·상품 바꾸기는 끊긴 것이 아니므로 주인이 바뀌지 않는다.
   * @returns {{ uid: string, from: number } | null}
   */
  function takeover(snap, p) {
    let first = null;
    let end = 0;
    for (const x of snap.payments.filter((y) => y.until).sort((a, b) => a.at - b.at)) {
      if (x.at > end) first = x;
      end = Math.max(end, x.refundedAt ? Math.min(x.until, x.refundedAt) : x.until);
    }
    if (!first || !first.tag || data.payIndex[`${snap.store}:${first.id}`]) return null; // 이미 아는 구간
    if (LIVE.includes(p.status) && !refundedNow(p) && first.at < p.endsAt) return null; // 미룬 결제일이나 유예 기간 안이었다
    const uid = data.tags[first.tag.toLowerCase()];
    return uid && uid !== p.uid ? { uid, from: first.at } : null;
  }
  /** 옛 기록은 옛 주인에게 끝난 것으로 두고, 새 거래부터 새 기록을 만든다 */
  function handOver(snap, p, { uid, from }) {
    const mine = snap.payments.filter((x) => x.at < from && (!x.tag || data.tags[x.tag.toLowerCase()] === p.uid));
    applySnapshot(Object.assign({}, snap, {
      payments: mine, status: 'expired', autoRenew: false, next: null, needsAck: false, productId: p.productId, basePlanId: p.basePlanId,
      endsAt: Math.min(from, Math.max(p.endsAt, ...mine.map((x) => x.until || 0))), lastPaymentId: p.lastPaymentId, accountTag: '',
    }), { via: '다른 계정이 새로 구독함' }, true);
    const base = keyOf(snap.store, snap.ref);
    let n = 2;
    while (data.purchases[`${base}~${n}`]) n++;
    data.heirs[p.key] = `${base}~${n}`;
    p.nextCheckAt = 0; // 이 번호로 물으면 이제 새 주인의 상태가 온다
    record('handover', { uid: p.uid, key: p.key, to: `${base}~${n}` });
    return uid;
  }

  /**
   * 스토어가 방금 알려 준 상태를 반영한다. 같은 것을 몇 번 반영해도 결과가 같다.
   * @returns 결제 기록, 주인을 모르면 null
   */
  function applySnapshot(snap, { uid = null, subjectId = '', via }, closing = false) {
    let key = keyNow(snap.store, snap.ref);
    let existing = data.purchases[key] || null;
    const heir = existing && !closing ? takeover(snap, existing) : null;
    const owner = ownerOf(snap, heir ? { uid: heir.uid } : existing, uid);
    if (!owner) return null;
    const plan = planOf(snap.store, snap.productId, snap.basePlanId) || (existing && existing.productId === snap.productId ? existing.plan : null);
    if (!plan || PLANS[plan].autoRenew !== (snap.kind === 'sub')) throw deny('unknown_product', '솔빗에서 팔지 않는 상품이에요', 400);
    const t = now();
    if (heir) {
      handOver(snap, existing, heir);
      key = keyNow(snap.store, snap.ref);
      existing = null;
    }
    const wasOpen = !!existing && subscriptionEnd(existing, t) > 0;
    const p = existing || {
      key, uid: owner, store: snap.store, ref: snap.ref, env: snap.env, kind: snap.kind, plan, productId: snap.productId, basePlanId: snap.basePlanId,
      test: false, status: 'pending', autoRenew: false, startAt: heir ? heir.from : snap.startAt, endsAt: 0, months: snap.kind === 'once' ? cfg().semesterMonths : null,
      subjectId: '', nextSubjectId: '', nextPlan: null, payments: [], createdAt: t, fails: 0,
    };
    p.test = p.test || !!snap.test;
    if (!existing) {
      data.purchases[key] = p;
      by.purchase.add(p);
      record('purchase', { uid: owner, key, plan, test: p.test, via });
    }

    // 바꾼 구독: 새 구독이 실제로 시작됐을 때 앞의 결제가 끝난다. 대기 중이거나 대기하다 취소됐으면 앞의 구독이 이어진다
    const oldKey = snap.linkedRef ? keyOf(snap.store, snap.linkedRef) : '';
    const begun = snap.status !== 'pending' && (snap.payments.length > 0 || p.payments.length > 0 || LIVE.includes(snap.status));
    const old = oldKey !== key ? data.purchases[oldKey] : null;
    if (oldKey && oldKey !== key && !begun && data.replaced[oldKey] === key) {
      delete data.replaced[oldKey];
      if (old && old.replacedBy === key) { delete old.replacedBy; logState(old, t, '바꾸려던 구독이 시작되지 않음'); }
    }
    if (oldKey && oldKey !== key && begun) {
      data.replaced[oldKey] = key;
      if (old && !old.replacedBy) {
        old.replacedBy = key;
        if (old.uid === owner) { p.subjectId ||= old.subjectId; p.nextSubjectId ||= old.nextSubjectId; }
        logState(old, t, '다른 구독으로 바꿈');
      }
    }
    if (data.replaced[key]) p.replacedBy = data.replaced[key];

    const latest = p.payments.reduce((n, x) => Math.max(n, x.at), 0);
    let renewed = false;
    for (const x of snap.payments.slice().sort((a, b) => a.at - b.at)) {
      const payId = `${snap.store}:${x.id}`;
      if (data.payIndex[payId] && data.payIndex[payId] !== key) { // 구독을 바꾸면 앞 결제가 새 구독에도 보인다. 한 번만 센다
        if (x.refundedAt && data.purchases[data.payIndex[payId]].ref === p.ref) markRefunded(payId, x.refundedAt); // 옛 주인의 결제
        continue;
      }
      if (key !== keyOf(snap.store, snap.ref) && x.at < p.startAt) continue; // 이어받기 전의 거래
      let row = p.payments.find((y) => y.payId === payId);
      if (!row) {
        renewed = renewed || (latest > 0 && x.at > latest); // 늦게 확인된 옛 주문은 갱신이 아니다
        row = { payId, at: x.at, paid: null, refundedAt: 0, plan: (x.productId && planOf(snap.store, x.productId, '')) || plan };
        p.payments.push(row);
        data.payIndex[payId] = key;
      }
      if (row.paid === null && typeof x.paid === 'boolean') setPaid(p, row, x.paid, x.at);
      if (x.refundedAt && !row.refundedAt) refund(p, row, x.refundedAt);
      else if (x.refundedAt === null && row.refundedAt) undoRefund(p, row);
      grantTickets(p, row);
    }

    if (p.lastPaymentId !== snap.lastPaymentId) p.extendedTo = 0;
    Object.assign(p, {
      lastPaymentId: snap.lastPaymentId, plan, productId: snap.productId, basePlanId: snap.basePlanId,
      nextPlan: snap.next ? planOf(snap.store, snap.next.productId, snap.next.basePlanId) : null,
      status: snap.status, autoRenew: !!snap.autoRenew, needsAck: !!snap.needsAck, consumed: !!snap.consumed, checkedAt: t, fails: 0,
      // 방금 미룬 결제일이 스토어 응답에 늦게 반영돼도 줄어들지 않게 한다
      endsAt: LIVE.includes(snap.status) ? Math.max(snap.endsAt, p.extendedTo || 0) : snap.endsAt,
    });

    if (renewed && p.nextSubjectId) {
      record('subject', { uid: owner, key, from: p.subjectId || null, to: p.nextSubjectId, why: '새 결제일' });
      p.subjectId = p.nextSubjectId;
      p.nextSubjectId = '';
    }
    if (subjectId && !PLANS[plan].allSubjects && subjectIds().has(subjectId) && p.subjectId !== subjectId) {
      if (!p.subjectId || (renewed && !wasOpen)) {
        p.subjectId = subjectId;
        p.nextSubjectId = '';
        record('subject', { uid: owner, key, to: subjectId, why: '구독하며 고름' });
      } else if (!existing) p.nextSubjectId = subjectId; // 같은 기간에 다시 구독하며 다른 과목을 골랐다: 다음 결제일부터
    }

    const last = lastPayment(p);
    logState(p, renewed || !existing ? Math.min(t, (last && last.at) || snap.startAt) : t, via);
    afterMoney(owner);
    return p;
  }

  /** 이용 상태가 바뀌었으면 원장에 한 줄 (숫자는 이 줄들로 계산한다). eff 는 실제로 바뀐 때 */
  function logState(p, eff, why) {
    const s = p.kind === 'once' ? semesterPeriods(p.uid).find((x) => x.p === p) : null;
    const live = p.kind === 'once' ? !!s : !p.replacedBy && LIVE.includes(p.status) && !refundedNow(p);
    const from = s ? s.from : p.startAt;
    const endsAt = s ? s.endsAt : p.endsAt;
    const sign = [p.plan, p.status, live, from, endsAt, p.autoRenew].join('|');
    if (p.logged === sign) return;
    if (p.kind === 'once') p.endedAt = live ? 0 : now();
    p.logged = sign;
    p.loggedEff = Math.max(eff, p.loggedEff || 0);
    record('sub', { uid: p.uid, key: p.key, plan: p.plan, status: p.status, live, from, endsAt, autoRenew: p.autoRenew, test: p.test, eff: p.loggedEff, why });
  }

  function setPaid(p, row, paid, at) {
    row.paid = paid;
    if (at) row.at = at;
    if (paid) record('payment', { uid: p.uid, key: p.key, payId: row.payId, plan: row.plan, at: row.at, test: p.test });
  }
  function grantTickets(p, row) {
    if (p.test || row.paid !== true || row.ticketed) return;
    row.ticketed = true;
    const c = cfg().invite;
    const n = row.plan === 'all_monthly' ? c.ticketsPerMonthlyPayment : row.plan === 'all_semester' ? c.ticketsPerSemesterPurchase : 0;
    if (!n || row.refundedAt) return;
    for (let i = 0; i < n; i++) put(data.tickets, { id: newId('tk'), uid: p.uid, payId: row.payId, at: now(), status: 'free' }, by.ticket, by.ticketPay, by.ticketId);
    record('tickets_granted', { uid: p.uid, payId: row.payId, count: n, why: '결제' });
  }

  function refund(p, row, at) {
    if (row.paid === null) setPaid(p, row, true, 0);
    row.refundedAt = at;
    record('refund', { uid: p.uid, key: p.key, payId: row.payId, at, test: p.test });
    const back = by.ticketPay.of(row.payId).filter((x) => x.status === 'free');
    for (const x of back) { x.status = 'void'; x.why = 'refund'; }
    if (back.length) record('tickets_taken', { uid: p.uid, payId: row.payId, count: back.length, why: '환불' });
  }
  function undoRefund(p, row) {
    row.refundedAt = 0;
    record('refund_undone', { uid: p.uid, key: p.key, payId: row.payId, test: p.test });
    const back = by.ticketPay.of(row.payId).filter((x) => x.status === 'void' && x.why === 'refund');
    for (const x of back) { x.status = 'free'; delete x.why; }
    if (back.length) record('tickets_granted', { uid: p.uid, payId: row.payId, count: back.length, why: '환불 취소' });
  }
  /** 스토어가 환불했다고 알려 준 결제. 모르는 결제면 null */
  function markRefunded(payId, at) {
    const p = data.purchases[data.payIndex[payId]];
    const row = findPayment(payId);
    if (!p || !row) return null;
    if (!row.refundedAt) {
      refund(p, row, at);
      logState(p, Math.min(now(), at), '환불');
      afterMoney(p.uid);
    }
    return p;
  }

  /** 돈이 움직인 뒤에 맞춰야 하는 것들 */
  function afterMoney(uid) {
    // 환불한 학기권에 붙어 있던 보상은 이용권으로 옮긴다 (친구가 결제해 얻은 것이므로)
    const alive = new Set(semesterPeriods(uid).map((s) => s.p.key));
    for (const r of by.reward.of(uid)) {
      if (r.status === 'granted' && r.kind === 'semester_extend' && r.placed && !alive.has(r.target)) giveCredit(r, '학기권 환불');
    }
    for (const inv of by.used.of(uid)) reconcileReward(inv);
    for (const p of purchasesOf(uid)) if (p.kind === 'once') logState(p, now(), '기간 다시 계산');
    settleCredits(uid);
  }

  /** 스토어에 확인 표시를 해야 하는가. 끝났거나 환불된 결제는 표시할 것이 없다 */
  function wantsAck(p) {
    if (!p.needsAck || refundedNow(p)) return false;
    if (p.kind === 'sub') return !p.replacedBy && [...LIVE, 'hold', 'paused'].includes(p.status);
    return p.status === 'paid' && semesterPeriods(p.uid).some((s) => s.p === p && now() < s.endsAt);
  }

  function chooseSubject(u, body) {
    const t = now();
    const p = purchasesOf(u.id).filter((x) => subscriptionEnd(x, t) && [x.plan, x.nextPlan].includes('single_monthly'))
      .sort((a, b) => Number(b.plan === 'single_monthly') - Number(a.plan === 'single_monthly') || b.endsAt - a.endsAt)[0];
    if (!p) throw deny('no_subscription', '한 과목 구독이 없어요');
    const id = needSubject(body.subjectId);
    if (p.plan === 'single_monthly' && !p.subjectId) {
      p.subjectId = id;
      record('subject', { uid: u.id, key: p.key, to: id, why: '처음 고름' });
      return;
    }
    const next = p.plan === 'single_monthly' && p.subjectId === id ? '' : id;
    if (p.nextSubjectId !== next) { p.nextSubjectId = next; record('subject_next', { uid: u.id, key: p.key, to: next || null }); }
  }

  // ───────────────────────── 보상 ─────────────────────────
  /** 친구의 결제 상태에 보상을 맞춘다: 결제가 살아 있으면 보상 하나, 모두 환불됐으면 없음 */
  function reconcileReward(inv) {
    const self = sameHuman(inv.from, inv.usedBy); // 초대한 뒤에 같은 번호로 밝혀졌다
    const good = self ? [] : friendPayments(inv).filter((x) => !x.refundedAt);
    const live = by.rewardInvite.of(inv.id).find((r) => r.status !== 'revoked');
    if (live) {
      if (good.some((x) => x.payId === live.payId)) return;
      if (!good.length) { revokeReward(live, self ? '같은 번호로 확인됨' : '친구의 환불'); settleCredits(live.uid); return; }
      live.payId = good[0].payId;
      record('reward_moved', { uid: live.uid, rewardId: live.id, payId: live.payId, why: '친구의 다른 결제가 남아 있음' });
      return;
    }
    if (!good.length || !inv.rewardMonths) return;
    const r = { id: newId('rw'), uid: inv.from, inviteId: inv.id, payId: good[0].payId, months: inv.rewardMonths, placed: 0, settled: 0, cutMs: 0, kind: 'credit', status: 'pending', at: now(), target: null, ext: null, attempts: 0, nextAt: 0 };
    put(data.rewards, r, by.reward, by.rewardInvite);
    record('reward', { uid: r.uid, rewardId: r.id, friend: inv.usedBy, payId: r.payId, months: r.months });
    // 취소됐지만 되돌리지 못한 보상(빚)이 있으면 먼저 갚는다
    const month = addMonths(now(), 1) - now();
    for (const d of by.debt.of(r.uid)) {
      const n = Math.min(d.months, r.months - r.settled);
      const ms = Math.min(d.ms || 0, Math.max(0, (r.months - r.settled - n) * month - r.cutMs));
      if (!n && !ms) continue;
      d.months -= n;
      d.ms = (d.ms || 0) - ms;
      r.settled += n;
      r.cutMs += ms;
      r.kind = d.kind;
      record('debt_settled', { uid: r.uid, rewardId: r.id, debtId: d.id, months: n, ms });
    }
    // 한 달을 통째로 갚았으면 달로 센다
    while (r.cutMs >= month && r.settled < r.months) { r.cutMs -= month; r.settled++; }
    r.placed = r.months - r.settled;
    if (r.placed) placeReward(r); else r.status = 'granted';
    settleCredits(r.uid);
  }

  /** 지금 스토어에 결제일 연장을 부탁할 수 있는 구독인가 */
  const canExtend = (p) => p.kind === 'sub' && !p.test && !p.replacedBy && p.status === 'active' && p.autoRenew && now() < p.endsAt && !refundedNow(p) && storeReady(p.store);

  function placeReward(r) {
    const sub = purchasesOf(r.uid).filter(canExtend).sort((a, b) => Number(PLANS[b.plan].allSubjects) - Number(PLANS[a.plan].allSubjects))[0];
    if (sub) {
      Object.assign(r, { kind: 'store_extend', status: 'pending', target: sub.key, nextAt: now() });
      record('reward_extend_asked', { uid: r.uid, rewardId: r.id, key: sub.key });
      return;
    }
    const sem = semesterPeriods(r.uid).filter((s) => now() < s.endsAt && !s.p.test).pop();
    if (!sem) { giveCredit(r, '이용 중인 구독이 없음'); return; }
    Object.assign(r, { kind: 'semester_extend', status: 'granted', target: sem.p.key });
    record('reward_granted', { uid: r.uid, rewardId: r.id, kind: r.kind, months: r.placed, key: sem.p.key });
    logState(sem.p, now(), '보상으로 늘어남');
  }
  function giveCredit(r, why) {
    Object.assign(r, { kind: 'credit', status: 'granted', target: null, ext: null });
    put(data.credits, { id: newId('cr'), uid: r.uid, rewardId: r.id, months: r.placed, cutMs: r.cutMs || 0, usedMs: 0, status: 'waiting', leftMs: null, startedAt: 0, endsAt: 0, at: now() }, by.credit);
    record('reward_granted', { uid: r.uid, rewardId: r.id, kind: 'credit', months: r.placed, why });
  }
  /** 취소된 보상 가운데 이미 쓴 만큼은 빚으로 남겨 다음 보상에서 뺀다 */
  function owe(r, { months = 0, ms = 0 }, why) {
    if (!months && !ms) return;
    const d = { id: newId('db'), uid: r.uid, kind: r.kind, months, ms, rewardId: r.id };
    put(data.debts, d, by.debt);
    record('debt', { uid: r.uid, debtId: d.id, rewardId: r.id, months, ms, why });
  }

  function revokeReward(r, why) {
    const was = r.status;
    const sem = r.kind === 'semester_extend' ? semesterPeriods(r.uid).find((s) => s.p.key === r.target) : null;
    r.status = 'revoked';
    record('reward_revoked', { uid: r.uid, rewardId: r.id, kind: r.kind, was, why });
    if (r.settled) owe(r, { months: r.settled }, '빚을 갚은 보상이 취소됨');
    const cut = r.cutMs || 0; // 이 보상에서 뺀 빚. 다 쓴 보상이면 (한 달 - cut) 을 쓰고 cut 을 갚은 것이라 한 달이 빚이다
    if (!r.placed) return;
    if (r.kind === 'store_extend') {
      // 부탁해 놓고 결과를 모르면(ext) sync 가 확인해서 정말 미뤄졌을 때만 빚으로 적는다
      if (was === 'granted') owe(r, { months: r.placed }, '이미 미룬 결제일은 되돌릴 수 없음');
      else if (!r.ext) owe(r, { ms: cut }, '빚을 갚은 보상이 취소됨');
    } else if (r.kind === 'semester_extend') {
      if (!sem || sem.endsAt <= now()) { owe(r, { months: r.placed }, '이미 다 쓴 연장'); return; }
      const end = semesterPeriods(r.uid).pop().endsAt; // 보상을 뺀 끝
      owe(r, { ms: cut + Math.max(0, now() - end) }, '연장을 일부 씀');
      logState(sem.p, now(), '보상 취소');
    } else {
      const c = by.credit.of(r.uid).find((x) => x.rewardId === r.id);
      if (c.status === 'done' || (c.status === 'running' && c.endsAt <= now())) { owe(r, { months: r.placed }, '이미 다 쓴 이용권'); return; }
      const used = usedOf(c, now());
      c.status = 'revoked';
      record('credit_revoked', { uid: r.uid, creditId: c.id, usedMs: used });
      owe(r, { ms: cut + used }, used ? '이용권을 일부 씀' : '빚을 갚은 보상이 취소됨');
    }
  }

  /** 스토어 연장의 결과. ok 면 endsAt 까지 미뤄졌다. 안 됐으면 이용권으로 쌓는다 */
  function finishExtension(r, ok, endsAt, why) {
    const p = data.purchases[r.target];
    r.ext = null;
    if (ok) { p.endsAt = Math.max(p.endsAt, endsAt); p.extendedTo = p.endsAt; logState(p, now(), '보상으로 결제일을 미룸'); }
    if (r.status === 'revoked') { owe(r, ok ? { months: r.placed } : { ms: r.cutMs || 0 }, ok ? '취소된 뒤에 확인된 결제일 연장' : '빚을 갚은 보상이 취소됨'); return; }
    if (!ok) { giveCredit(r, why); settleCredits(r.uid); return; }
    r.status = 'granted';
    record('reward_granted', { uid: r.uid, rewardId: r.id, kind: r.kind, months: r.placed, key: r.target, endsAt });
  }

  // ───────────────────────── 화면 ─────────────────────────
  function entitlement(u) {
    const student = u.role === 'student';
    const bar = student ? inviteBar(u.id) : 'used';
    const pass = by.pass.of(u.id).slice(-1)[0];
    return {
      now: now(),
      freeForAll: freeState(),
      access: accessOf(u),
      subscription: student ? subscriptionView(u.id) : null,
      coupon: student ? couponView(u.id) : null,
      pass: pass ? { status: now() < pass.endsAt ? 'active' : 'ended', subjectId: pass.subjectId, startedAt: pass.startedAt, endsAt: pass.endsAt } : null,
      credits: { months: by.credit.of(u.id).filter((x) => x.status === 'waiting').reduce((n, x) => n + x.months, 0) },
      phone: { verified: phonesOf(u.id).length > 0, available: phoneAvailable },
      canUseInvite: bar === null,
      canUseInviteReason: bar,
      subjects: subjects(),
    };
  }

  /** 바뀐 것이 있으면 true */
  function setConfig(by, patch) {
    const { next, changes } = applyPatch(cfg(), patch);
    if (!changes.length) return false;
    data.config = next;
    data.configUpdatedAt = Math.max(now(), data.configUpdatedAt + 1);
    rememberProducts();
    record('config', { by, changes });
    issueCoupons();
    settleAllCredits();
    return true;
  }

  return {
    issueTag, keyOf, purchaseOf, googleKind, accessOf, covers, entitlement, plansView, applySnapshot, markRefunded, findPayment, chooseSubject,
    semesterPeriods, subscriptionEnd, settleCredits, settleAllCredits, issueCoupon, issueCoupons, useCoupon, addPhone,
    invitesView, createInvite, cancelInvite, inviteInfo, inviteFor, redeem,
    forget, dropLeft, canExtend, finishExtension, wantsAck, setConfig, configView: () => ({ config: cfg(), updatedAt: data.configUpdatedAt }),
  };
}

module.exports = { createCore, emptyData, maskName };
