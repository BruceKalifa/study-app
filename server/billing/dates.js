'use strict';
/** 날짜 계산 — 모두 서버 시간대(TZ_OFFSET_MIN, 기본 한국) 달력 기준 */

const DAY_MS = 86400000;
const TZ_OFFSET_MS = (Number(process.env.TZ_OFFSET_MIN) || 540) * 60000;

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const MONTH_RE = /^\d{4}-(0[1-9]|1[0-2])$/;

function dayOf(ms) { return new Date(ms + TZ_OFFSET_MS).toISOString().slice(0, 10); }
function monthOf(ms) { return dayOf(ms).slice(0, 7); }
/** 있는 날짜인가 (2027-02-30 같은 것은 false) */
function isDay(s) {
  if (typeof s !== 'string' || !DATE_RE.test(s)) return false;
  const t = Date.parse(`${s}T00:00:00Z`);
  return Number.isFinite(t) && new Date(t).toISOString().slice(0, 10) === s;
}
function startOfDay(day) { return Date.parse(`${day}T00:00:00Z`) - TZ_OFFSET_MS; }
/** 그날의 마지막 순간 (화면에 날짜로 바꿔도 그날로 보이게 다음 날 0시에서 1ms 를 뺀다) */
function endOfDay(day) { return startOfDay(day) + DAY_MS - 1; }
function addDays(day, n) { return new Date(Date.parse(`${day}T00:00:00Z`) + n * DAY_MS).toISOString().slice(0, 10); }

/** 달력으로 n개월 뒤 같은 시각. 그달에 없는 날이면 그달 마지막 날 (1월 31일 + 1개월 = 2월 말일) */
function addMonths(ms, n) {
  const d = new Date(ms + TZ_OFFSET_MS);
  const day = d.getUTCDate();
  const target = new Date(d.getTime());
  target.setUTCDate(1);
  target.setUTCMonth(target.getUTCMonth() + n);
  const last = new Date(Date.UTC(target.getUTCFullYear(), target.getUTCMonth() + 1, 0)).getUTCDate();
  target.setUTCDate(Math.min(day, last));
  return target.getTime() - TZ_OFFSET_MS;
}

/** 'YYYY-MM' → 그달 [시작, 다음 달 시작) */
function monthRange(month) {
  const start = startOfDay(`${month}-01`);
  return [start, addMonths(start, 1)];
}
function addMonthName(month, n) { return monthOf(addMonths(startOfDay(`${month}-01`), n)); }

module.exports = { DAY_MS, MONTH_RE, dayOf, monthOf, isDay, startOfDay, endOfDay, addDays, addMonths, monthRange, addMonthName };
