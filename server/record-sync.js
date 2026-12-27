'use strict';
/**
 * 여러 기기의 풀이 기록 · 오답노트 · 공부시간 합치기 (docs/accounts-api.md "여러 기기에서 합치기")
 *
 * POST /api/student/sync 의 선택 필드 since · era · reset · marks · study 를 맡는다.
 * 옛 앱은 이 필드를 보내지 않고, 그때는 응답도 예전 그대로다.
 *
 * 학생 기록(study.json)에 더해지는 것
 *   era, seq        기록 창고 이름표와 마지막 번호. 바뀐 것마다 번호 q 를 붙여, 기기는 자기가 본 번호 뒤만 받는다
 *   reset           이 때까지의 풀이는 지웠다
 *   marks           문제 id → { review, bm, memo, q }  손으로 바꾼 오답노트 상태 · 북마크 · 메모
 *   spans           [시작, 끝, 과목, 종류(0 읽기 · 1 풀기 · 2 순공 타이머), q]
 *   studySince      저절로 재기 시작한 가장 이른 때
 *   days, folded    folded 이전의 구간을 날짜별로 줄인 합계
 */

const crypto = require('crypto');
const { HttpError } = require('./http-util');

const DAY = 86400000;
const TZ = (Number(process.env.TZ_OFFSET_MIN) || 540) * 60000; // 날짜 계산: 한국 시간
const SKEW = 10 * 60000; // 기기 시계가 이만큼 빠른 것은 봐준다
const LIMITS = {
  marksPerSync: 1000,
  marks: 20000, // 학생 한 명의 문제 수
  memo: 2000,
  spansPerSync: 5000,
  spans: 20000, // 학생 한 명의 구간 수. 넘으면 오래된 날부터 합계로 줄인다
  spanMs: DAY,
  keepDays: 366,
};
const TIMER = 2;

const num = (v) => { const x = typeof v === 'number' ? v : NaN; return Number.isFinite(x) ? Math.round(x) : 0; };
const dayStart = (ms) => Math.floor((ms + TZ) / DAY) * DAY - TZ;
const dayKey = (ms) => new Date(ms + TZ).toISOString().slice(0, 10);

/** 오답노트 상태 둘 중 나중 일이 이긴다: [열림, 기준 때, 마지막 풀이, 단계, 다음 복습]. 기준 때 = 틀린 때 또는 졸업한 때 */
function later(a, b) {
  for (const i of [1, 0, 2, 3]) if (a[i] !== b[i]) return a[i] > b[i] ? a : b;
  return a;
}

function cleanReview(v, now) {
  if (!Array.isArray(v)) return null;
  const key = Math.min(num(v[1]), now + SKEW);
  if (key <= 0) return null;
  const open = v[0] === 1 ? 1 : 0;
  return [open, key, Math.max(key, Math.min(num(v[2]), now + SKEW)), open ? Math.max(0, Math.min(9, num(v[3]))) : 0, open ? Math.max(0, num(v[4])) : 0];
}

function cleanSpan(v, now) {
  if (!Array.isArray(v)) return null;
  const s = num(v[0]), e = num(v[1]), kind = num(v[3]);
  if (s <= 0 || e <= s || e - s > LIMITS.spanMs || e > now + SKEW || kind < 0 || kind > TIMER) return null;
  return [s, e, kind === TIMER || typeof v[2] !== 'string' ? '' : v[2].slice(0, 60), kind];
}

const spanKey = (x) => `${x[3]}|${x[0]}|${x[2]}`;

/** 풀이 시간은 풀이 기록과 함께 지운다 (읽은 시간과 순공 타이머는 남긴다). */
function cutSolving(spans, reset) {
  const out = [];
  for (const x of spans) {
    if (x[3] !== 1 || x[0] >= reset) out.push(x);
    else if (x[1] > reset) out.push([reset, ...x.slice(1)]);
  }
  return out;
}

/** 겹친 시간은 한 번만. list = [[시작, 끝]…] */
function union(list) {
  let ms = 0, end = -Infinity;
  for (const [s, e] of [...list].sort((a, b) => a[0] - b[0])) {
    if (e <= end) continue;
    ms += e - Math.max(s, end);
    end = e;
  }
  return ms;
}

/** 하루치 구간 → { t: 타이머, a: 문제 푼 시간, s: 과목별 푼 시간 }. 읽은 시간은 세지 않는다. */
function totals(list) {
  const pair = (x) => [x[0], x[1]];
  const t = union(list.filter((x) => x[3] === TIMER).map(pair));
  const s = {};
  let end = -Infinity;
  for (const x of list.filter((y) => y[3] === 1).sort((a, b) => a[0] - b[0])) {
    if (x[1] <= end) continue;
    s[x[2]] = (s[x[2]] || 0) + x[1] - Math.max(x[0], end);
    end = x[1];
  }
  return { t, a: union(list.filter((x) => x[3] === 1).map(pair)), s };
}

/** 오래된 구간을 날짜별 합계로 줄인다. 이미 줄인 날에 뒤늦게 온 구간은 버린다 (두 번 세지 않게). */
function fold(r, now, tick) {
  let to = Math.max(dayStart(now - LIMITS.keepDays * DAY), r.folded || 0);
  if (r.spans.length > LIMITS.spans) to = Math.max(to, dayStart(r.spans[r.spans.length - LIMITS.spans - 1][0]) + DAY);
  if (!r.spans.length || r.spans[0][0] >= to) return;
  const days = r.days && typeof r.days === 'object' ? r.days : {};
  const parts = new Map();
  const rest = new Map();
  for (const x of r.spans) {
    let s = x[0];
    while (s < Math.min(x[1], to)) {
      const e = Math.min(x[1], dayStart(s) + DAY);
      const k = dayKey(s);
      if (!Object.prototype.hasOwnProperty.call(days, k)) {
        if (!parts.has(k)) parts.set(k, []);
        parts.get(k).push([s, e, x[2], x[3]]);
      }
      s = e;
    }
    if (x[1] > to) { const y = x[0] < to ? [to, ...x.slice(1)] : x; rest.set(spanKey(y), y); }
  }
  for (const [k, list] of parts) days[k] = totals(list);
  Object.assign(r, { spans: [...rest.values()], days, folded: to, foldQ: tick() });
}

/**
 * 한 번의 동기화를 연다. 모양이 잘못됐으면 아무것도 바꾸지 않고 400.
 * accounts.js 가 풀이를 take() 로 받아 저장한 뒤 close() 로 나머지를 합치고 답을 받는다.
 */
function openSync(r, body, now = Date.now()) {
  const marks = body.marks === undefined ? [] : body.marks;
  const study = body.study === undefined ? {} : body.study;
  if (!Array.isArray(marks)) throw new HttpError(400, 'marks 는 배열이어야 합니다');
  if (marks.length > LIMITS.marksPerSync) throw new HttpError(400, `marks 는 한 번에 ${LIMITS.marksPerSync}개까지 보낼 수 있습니다`);
  if (!study || typeof study !== 'object' || Array.isArray(study)) throw new HttpError(400, 'study 는 객체여야 합니다');
  const spans = study.spans === undefined ? [] : study.spans;
  if (!Array.isArray(spans)) throw new HttpError(400, 'study.spans 는 배열이어야 합니다');
  if (spans.length > LIMITS.spansPerSync) throw new HttpError(400, `study.spans 는 한 번에 ${LIMITS.spansPerSync}개까지 보낼 수 있습니다`);

  let q = 0;
  let count = Object.keys(r.marks || {}).length;
  const tick = () => q || (q = r.seq = (r.seq || 0) + 1);
  const mine = new Set(); // 방금 이 기기가 보낸 것은 되돌려 주지 않는다
  let made = false;
  if (body.since !== undefined && !r.era) { r.era = crypto.randomBytes(8).toString('hex'); made = true; }

  const reset = Math.min(num(body.reset), now);
  if (reset > (r.reset || 0)) {
    r.reset = reset;
    r.attempts = r.attempts.filter((a) => a.at > reset);
    r.wrongNote = [];
    if (r.spans) r.spans = cutSolving(r.spans, reset);
    for (const [id, m] of Object.entries(r.marks || {})) {
      if (m.review && m.review[2] <= reset) delete m.review;
      if (m.bm && m.bm[1] <= reset) delete m.bm;
      if (m.memo && m.memo[1] <= reset) delete m.memo;
      if (!m.review && !m.bm && !m.memo) delete r.marks[id];
    }
    tick();
  }
  const dropped = r.reset || 0;

  function mergeMark(raw) {
    const id = raw && typeof raw === 'object' && typeof raw.id === 'string' ? raw.id.trim() : '';
    if (!id || id.length > 160 || id === '__proto__') return;
    const all = r.marks || (r.marks = {});
    const had = Object.prototype.hasOwnProperty.call(all, id) ? all[id] : null;
    if (!had && count >= LIMITS.marks) return;
    const m = had || {};
    let changed = false, lost = false;
    const put = (k, v, wins) => {
      if (!v) return;
      if (m[k] && JSON.stringify(m[k]) === JSON.stringify(v)) return;
      if (m[k] && !wins(m[k], v)) { lost = true; return; }
      m[k] = v;
      changed = true;
    };
    const review = cleanReview(raw.review, now);
    if (review && review[2] > dropped) put('review', review, (a, b) => later(a, b) === b);
    const flag = (v, make) => {
      const at = Array.isArray(v) ? Math.min(num(v[1]), now + SKEW) : 0;
      return at > dropped ? [make(v[0]), at] : null;
    };
    put('bm', flag(raw.bm, (v) => (v === 1 ? 1 : 0)), (a, b) => b[1] > a[1]);
    put('memo', flag(raw.memo, (v) => (typeof v === 'string' ? v.slice(0, LIMITS.memo) : '')), (a, b) => b[1] > a[1]);
    if (changed) { if (!had) count++; all[id] = m; m.q = tick(); }
    if (!lost) mine.add(`m|${id}`);
  }

  function mergeSpans() {
    const at = new Map((r.spans || (r.spans = [])).map((x) => [spanKey(x), x]));
    for (const raw of cutSolving(spans.map((x) => cleanSpan(x, now)).filter(Boolean), dropped)) {
      const k = spanKey(raw);
      const had = at.get(k);
      if (had && had[1] >= raw[1]) { if (had[1] === raw[1]) mine.add(k); continue; }
      mine.add(k);
      if (had) { had[1] = raw[1]; had[4] = tick(); continue; } // 끝난 뒤 바로 이어 잰 구간
      raw[4] = tick();
      at.set(k, raw);
      r.spans.push(raw);
    }
    r.spans.sort((a, b) => a[0] - b[0]);
    const since = Math.min(num(study.since), now);
    if (since > 0 && (!r.studySince || since < r.studySince)) { r.studySince = since; tick(); }
    if (study.more !== true) fold(r, now, tick); // 나눠 보내는 중에는 줄이지 않는다
  }

  return {
    /** 받아들일 풀이면 번호를 붙여 true. 지운 뒤에 온 옛 풀이는 false */
    take(a) {
      if (a.at > now) a.at = now; // 앞서 가는 시계
      if (a.at <= dropped) return false;
      a.q = tick();
      mine.add(`a|${a.id}`);
      return true;
    },
    /** 나머지를 합치고 { changed, changes } — changes 는 since 를 보낸 앱에만 */
    close() {
      for (const m of marks) mergeMark(m);
      if (body.study !== undefined) mergeSpans();
      const changed = q > 0 || made;
      if (body.since === undefined) return { changed };
      const full = (typeof body.era === 'string' && body.era !== '' && body.era !== r.era) || num(body.since) > (r.seq || 0) - (q ? 1 : 0);
      const c = changesOf(r, full ? 0 : num(body.since), mine);
      if (full) c.full = true;
      return { changed, changes: c };
    },
  };
}

const plain = ({ q, ...a }) => a; // eslint-disable-line no-unused-vars

/** 번호 [since] 뒤에 바뀐 것. 0 이면 전부 */
function changesOf(r, since = 0, except = new Set()) {
  const isNew = (q, key) => (!since || (q || 0) > since) && !except.has(key);
  const marks = [];
  for (const [id, m] of Object.entries(r.marks || {})) if (isNew(m.q, `m|${id}`)) marks.push({ id, ...plain(m) });
  const study = { since: r.studySince || 0, spans: (r.spans || []).filter((x) => isNew(x[4], spanKey(x))).map((x) => x.slice(0, 4)) };
  if (r.folded && (!since || r.foldQ > since)) Object.assign(study, { folded: r.folded, days: r.days });
  return {
    era: r.era || '',
    rev: r.seq || 0,
    reset: r.reset || 0,
    attempts: r.attempts.filter((a) => isNew(a.q, `a|${a.id}`)).map(plain),
    marks,
    study,
  };
}

module.exports = { openSync, changesOf, plain, LIMITS };
