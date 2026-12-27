'use strict';
/**
 * 휴대폰 인증. 전화번호 원문은 문자 업체에 넘길 때만 쓰고 저장하거나 로그에 남기지 않는다.
 * 저장하는 것은 서버 비밀값으로 만든 HMAC 뿐이고, 인증번호도 HMAC 으로만 메모리에 잠깐 둔다.
 */

const crypto = require('crypto');
const { HttpError } = require('../http-util');

const TTL_MS = 180000;
const MAX_WRONG = 5;
const HOUR = 3600000;
const DAY = 86400000;
/** [기간, 횟수] — 문자 요금을 노린 요청과 번호 괴롭히기를 막는다 */
const LIMITS = {
  phone: [[HOUR, 5], [DAY, 10]],
  user: [[HOUR, 5], [DAY, 10]],
  ip: [[HOUR, 30], [DAY, 100]],
  all: [[HOUR, 500], [DAY, 3000]],
};
const RESEND_MS = 20000; // 단추를 두 번 눌러도 문자는 한 통
const MAX_TRIES_PER_HOUR = 30; // 인증번호를 새로 받아 가며 찍어 보지 못하게 계정마다 센다

/** 010-1234-5678, +82 10 1234 5678 → 01012345678 */
function normalizePhone(v) {
  let d = typeof v === 'string' && v.length <= 30 ? v.replace(/[\s().-]/g, '') : '';
  if (/^\+?82/.test(d)) d = `0${d.replace(/^\+?82/, '').replace(/^0/, '')}`;
  if (!/^01[016789]\d{7,8}$/.test(d)) throw new HttpError(400, '휴대폰 번호를 다시 확인해 주세요', 'bad_phone');
  return d;
}

function createPhone({ secret, sender, now, log }) {
  const hmac = (what, v) => crypto.createHmac('sha256', secret).update(`${what}:${v}`).digest('hex');
  const pending = new Map(); // uid → { phone(해시), code(해시), until, wrong, sentAt }
  const sent = new Map(); // 'phone:…' → [times]
  const tries = new Map(); // uid → [times]

  function countOf(map, key, span) {
    const t = now();
    const list = (map.get(key) || []).filter((x) => t - x < DAY);
    if (list.length) map.set(key, list); else map.delete(key);
    return list.filter((x) => t - x < span).length;
  }
  function add(map, key) {
    const list = map.get(key) || [];
    list.push(now());
    map.set(key, list);
    if (map.size > 20000) for (const k of [...map.keys()]) countOf(map, k, DAY);
  }

  async function request(uid, ip, body) {
    if (!sender) throw new HttpError(503, '지금은 휴대폰 인증을 할 수 없어요', 'sms_off');
    if (body.consent !== true) throw new HttpError(400, '휴대폰 번호 이용에 동의해 주세요', 'consent_needed');
    const phone = normalizePhone(body.phone);
    const hash = hmac('phone', phone);
    const before = pending.get(uid);
    if (before && before.phone === hash && now() - before.sentAt < RESEND_MS) {
      return { ok: true, ttlSec: Math.max(1, Math.ceil((before.until - now()) / 1000)) };
    }
    const keys = { phone: `phone:${hash}`, user: `user:${uid}`, ip: `ip:${ip}`, all: 'all' };
    for (const [k, key] of Object.entries(keys)) {
      for (const [span, max] of LIMITS[k]) {
        if (countOf(sent, key, span) >= max) throw new HttpError(429, '인증번호를 너무 많이 요청했어요. 잠시 뒤에 다시 시도해 주세요', 'too_many');
      }
    }
    // 문자를 보내는 사이 같은 요청이 또 와도 횟수를 넘지 못하게 먼저 센다
    for (const key of Object.values(keys)) add(sent, key);
    const code = String(crypto.randomInt(0, 1000000)).padStart(6, '0');
    const row = { phone: hash, code: hmac('code', `${uid}:${hash}:${code}`), until: now() + TTL_MS, wrong: 0, sentAt: now() };
    pending.set(uid, row);
    if (pending.size > 5000) for (const [k, v] of [...pending]) if (v.until < now()) pending.delete(k);
    try {
      await sender.send({ to: phone, text: `[솔빗] 인증번호 ${code}` });
    } catch (e) {
      if (pending.get(uid) === row) pending.delete(uid);
      log(`문자 보내기 실패 (${/^[A-Za-z_]{1,40}$/.test(e && e.name) ? e.name : 'Error'})`); // 오류 글에는 번호가 들어 있을 수 있어 적지 않는다
      throw new HttpError(502, '문자를 보내지 못했어요. 잠시 뒤에 다시 시도해 주세요', 'sms_failed');
    }
    return { ok: true, ttlSec: TTL_MS / 1000 };
  }

  /** 맞으면 전화번호 해시, 아니면 오류 */
  function verify(uid, body) {
    if (!sender) throw new HttpError(503, '지금은 휴대폰 인증을 할 수 없어요', 'sms_off');
    const hash = hmac('phone', normalizePhone(body.phone));
    if (countOf(tries, uid, HOUR) >= MAX_TRIES_PER_HOUR) throw new HttpError(429, '여러 번 틀렸어요. 잠시 뒤에 다시 시도해 주세요', 'too_many');
    add(tries, uid);
    const row = pending.get(uid);
    if (!row || row.phone !== hash || row.until < now()) throw new HttpError(400, '인증번호를 다시 받아 주세요', 'code_expired');
    const given = Buffer.from(hmac('code', `${uid}:${hash}:${typeof body.code === 'string' ? body.code.trim() : ''}`), 'hex');
    if (!crypto.timingSafeEqual(given, Buffer.from(row.code, 'hex'))) {
      row.wrong++;
      if (row.wrong >= MAX_WRONG) { pending.delete(uid); throw new HttpError(400, `${MAX_WRONG}번 틀렸어요. 인증번호를 다시 받아 주세요`, 'code_expired'); }
      throw new HttpError(400, '인증번호가 맞지 않아요', 'bad_code');
    }
    pending.delete(uid);
    return hash;
  }

  return { request, verify, available: !!sender };
}

module.exports = { createPhone, normalizePhone };
