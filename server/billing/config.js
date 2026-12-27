'use strict';
/** 관리자 설정의 기본값과 검사 (docs/billing-api.md "관리자"). 가격과 스토어 상품 id 는 여기에 적지 않는다 — 기본값은 모두 비어 있다. */

const { HttpError } = require('../http-util');
const { isDay, addDays } = require('./dates');

const PLANS = {
  single_monthly: { autoRenew: true, allSubjects: false, months: 1 },
  all_monthly: { autoRenew: true, allSubjects: true, months: 1 },
  all_semester: { autoRenew: false, allSubjects: true, months: null }, // 설정의 semesterMonths
};
const PLAN_IDS = Object.keys(PLANS);

const emptyProduct = () => ({ googleProductId: '', googleBasePlanId: '', appleProductId: '', refPrice: null });
function defaults() {
  return {
    freeForAll: { enabled: false, until: null },
    signupCoupon: { enabled: true, months: 1, from: null, to: null, useBy: null, requirePhone: false },
    invite: {
      enabled: true, ticketsPerMonthlyPayment: 1, ticketsPerSemesterPurchase: 3, passMonths: 1, rewardMonths: 1,
      semesterStart: null, examDate: null, stopWeeksBefore: 4, shareText: '',
    },
    semesterMonths: 4,
    offlineGraceDays: 3,
    products: Object.fromEntries(PLAN_IDS.map((id) => [id, emptyProduct()])),
    links: { publicBase: '', androidApp: '', iosApp: '' },
  };
}

const bool = (v) => (typeof v === 'boolean' ? null : '켜기·끄기 값이어야 해요');
const int = (min, max) => (v) => (Number.isInteger(v) && v >= min && v <= max ? null : `${min}~${max} 사이의 숫자여야 해요`);
const day = (v) => (v === null || isDay(v) ? null : '날짜(예: 2027-03-02)이거나 비어 있어야 해요');
const productId = (v) => (typeof v === 'string' && /^[A-Za-z0-9._-]{0,150}$/.test(v) ? null : '영문·숫자·. _ - 만 쓸 수 있어요');
const price = (v) => (v === null || (Number.isInteger(v) && v >= 0 && v <= 100000000) ? null : '0 이상의 숫자이거나 비어 있어야 해요');
const words = (max) => (v) => (typeof v === 'string' && Array.from(v).length <= max && !/[\u0000-\u0009\u000B-\u001F\u007F]/.test(v) ? null : `${max}자까지의 글이어야 해요`); // eslint-disable-line no-control-regex
function link(v) {
  if (v === '') return null;
  try {
    const u = new URL(v);
    if (typeof v === 'string' && v.length <= 300 && u.protocol === 'https:' && !u.username && !u.password) return null;
  } catch (_) { /* 아래 */ }
  return 'https:// 로 시작하는 주소여야 해요';
}

const PRODUCT_RULES = { googleProductId: productId, googleBasePlanId: productId, appleProductId: productId, refPrice: price };
const RULES = {
  freeForAll: { enabled: bool, until: day },
  signupCoupon: { enabled: bool, months: int(1, 12), from: day, to: day, useBy: day, requirePhone: bool },
  invite: {
    enabled: bool,
    ticketsPerMonthlyPayment: int(0, 20),
    ticketsPerSemesterPurchase: int(0, 20),
    passMonths: int(1, 12),
    rewardMonths: int(0, 12),
    semesterStart: day,
    examDate: day,
    stopWeeksBefore: int(0, 20),
    shareText: words(300),
  },
  semesterMonths: int(1, 12),
  offlineGraceDays: int(0, 30),
  products: Object.fromEntries(PLAN_IDS.map((id) => [id, PRODUCT_RULES])),
  links: { publicBase: link, androidApp: link, iosApp: link },
};

const bad = (field, message) => new HttpError(400, message, 'bad_config', field);

/** 바꿀 부분(patch)을 지금 설정에 얹은 새 설정과 바뀐 칸 목록. 잘못된 칸이 있으면 아무것도 바꾸지 않고 400 */
function applyPatch(current, patch) {
  const next = JSON.parse(JSON.stringify(current));
  const changes = [];
  (function walk(rules, src, dst, at) {
    for (const [k, v] of Object.entries(src)) {
      const field = at ? `${at}.${k}` : k;
      const rule = Object.hasOwn(rules, k) ? rules[k] : null;
      if (!rule) throw bad(field, '모르는 칸이에요');
      if (typeof rule === 'function') {
        const why = rule(v);
        if (why) throw bad(field, why);
        const val = field === 'links.publicBase' ? v.replace(/\/+$/, '') : v;
        if (dst[k] !== val) { changes.push({ field, from: dst[k], to: val }); dst[k] = val; }
      } else {
        if (!v || typeof v !== 'object' || Array.isArray(v)) throw bad(field, '칸의 모양이 잘못됐어요');
        walk(rule, v, dst[k], field);
      }
    }
  })(RULES, patch, next, '');

  const c = next.signupCoupon;
  if (c.from && c.to && c.to < c.from) throw bad('signupCoupon.to', '끝나는 날이 시작하는 날보다 빨라요');
  if (c.useBy && c.from && c.useBy < c.from) throw bad('signupCoupon.useBy', '쓸 수 있는 마지막 날이 주기 시작하는 날보다 빨라요');
  const inv = next.invite;
  if (inv.semesterStart && inv.examDate && addDays(inv.examDate, -7 * inv.stopWeeksBefore) < inv.semesterStart) {
    throw bad('invite.examDate', '초대권을 보낼 수 있는 날이 하루도 없어요. 개강일과 시험 날짜를 확인해 주세요');
  }
  const seen = new Map();
  for (const id of PLAN_IDS) {
    const p = next.products[id];
    if (p.googleProductId) {
      // 구독 상품 하나에 기본 요금제를 여러 개 둘 수 있어서 둘을 묶어 본다. 기본 요금제를 비우면 그 상품 전체를 뜻한다.
      for (const [other, o] of seen) {
        if (o.googleProductId === p.googleProductId && (!o.googleBasePlanId || !p.googleBasePlanId || o.googleBasePlanId === p.googleBasePlanId)) {
          throw bad(`products.${id}.googleProductId`, `${other} 와 같은 상품이에요`);
        }
      }
    }
    if (p.appleProductId) {
      for (const [other, o] of seen) if (o.appleProductId === p.appleProductId) throw bad(`products.${id}.appleProductId`, `${other} 와 같은 상품이에요`);
    }
    seen.set(id, p);
  }
  return { next, changes };
}

/** 저장돼 있던 설정에 새로 생긴 칸을 채운다 */
function withDefaults(saved) {
  const out = defaults();
  (function fill(rules, dst, src) {
    if (!src || typeof src !== 'object') return;
    for (const [k, rule] of Object.entries(rules)) {
      if (src[k] === undefined) continue;
      if (typeof rule === 'function') { if (!rule(src[k])) dst[k] = src[k]; } else fill(rule, dst[k], src[k]);
    }
  })(RULES, out, saved);
  return out;
}

module.exports = { PLANS, PLAN_IDS, defaults, applyPatch, withDefaults };
