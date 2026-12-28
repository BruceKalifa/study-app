'use strict';
/**
 * 답칸 손글씨와 답의 짝 모으기 — "AI 학습에 활용" 을 켠 학생만 (문서: docs/learning-api.md)
 *
 *    POST /api/learning   { build?, items: [ … ] }   로그인한 학생 + 서버에 기록된 동의가 켜져 있을 때만 (아니면 403 consent_off)
 *
 * 동의를 켜고 끄는 곳은 accounts.js (POST /api/me/learning). 끄면 removeUser 가 불려 그 학생 것이 모두 지워진다.
 *
 * 저장: DATA_DIR/learning/<계정 id>.jsonl — 한 사람에 파일 하나, 한 줄에 하나. 지울 때 파일째 지우려고 .bak 을 남기지 않는다.
 * 풀이 채점 기록은 study.json 에 이미 있어 여기에 옮겨 적지 않는다. 밖으로 내보내는 주소는 없다 (tools/export-learning.js 는 서버 PC 에서만).
 */

const fs = require('fs');
const path = require('path');
const { CORS, HttpError, sendJson, sendError, readJson } = require('./http-util');

const MB = 1024 * 1024;
const HOUR = 3600000;
const SKEW = 10 * 60000; // 기기 시계가 이만큼 다른 것은 봐준다
const HOW = ['kept', 'picked', 'typed']; // 읽은 그대로 · 후보에서 고름 · 직접 고침
const ID_RE = /^[A-Za-z0-9_-]{8,80}$/;
const FILE_RE = /^([A-Za-z0-9_-]{1,80})\.jsonl$/;
const CTRL = /[\u0000-\u001F\u007F\u200B\u2028\u2029]/g; // eslint-disable-line no-control-regex
const envMb = (name, def) => { const n = Number(process.env[name]); return (Number.isFinite(n) && n > 0 ? n : def) * MB; };
const DEFAULTS = {
  body: 2 * MB,
  perPost: 20,
  postsPerHour: 240,
  strokes: 60,
  points: 6000, // 답 하나의 점 수
  itemBytes: 160 * 1024,
  cands: 12,
  userItems: 20000,
  userBytes: 60 * MB,
  totalBytes: envMb('LEARNING_MAX_MB', 2000),
};
const UNLINK_WAITS = [30, 100, 300, 800]; // 백신·백업 프로그램이 잠깐 잡고 있는 파일

const line = (v, max) => (typeof v === 'string' ? v.replace(CTRL, ' ').trim().slice(0, max) : '');
const int = (v, min, max) => { const n = Math.round(Number(v)); return Number.isFinite(n) ? Math.min(max, Math.max(min, n)) : min; };
const near = (v, digits) => { const n = Number(v); const k = 10 ** digits; return typeof v === 'number' && Number.isFinite(n) && Math.abs(n) <= 20000 ? Math.round(n * k) / k : null; };

/** 앱이 보낸 것 하나 → 저장할 모양. 아는 칸만 옮긴다. 잘못된 것은 null */
function cleanItem(o, L, now) {
  if (!o || typeof o !== 'object' || typeof o.id !== 'string' || !ID_RE.test(o.id)) return null;
  const pid = line(o.pid, 160), answer = line(o.answer, 200);
  if (!pid || !answer || !HOW.includes(o.how) || typeof o.ok !== 'boolean') return null;
  if (!Array.isArray(o.box) || !Array.isArray(o.strokes) || !Array.isArray(o.cands)) return null;
  const box = [near(o.box[0], 1), near(o.box[1], 1)];
  if (!(box[0] > 0) || !(box[1] > 0) || !o.strokes.length || o.strokes.length > L.strokes) return null;
  let count = 0;
  const strokes = [];
  for (const s of o.strokes) {
    if (!s || !Array.isArray(s.points) || !s.points.length || (count += s.points.length) > L.points) return null;
    const points = [];
    for (const p of s.points) {
      if (!Array.isArray(p)) return null;
      const q = [near(p[0], 1), near(p[1], 1), near(p[2], 3), int(p[3], 0, HOUR)];
      if (q.includes(null)) return null;
      points.push(q);
    }
    strokes.push({ at: int(s.at, 0, 24 * HOUR), points });
  }
  const at = int(o.at, 0, now);
  if (!at) return null;
  return { id: o.id, at, pid, sub: line(o.sub, 60), unit: line(o.unit, 120), topic: line(o.topic, 120), mode: line(o.mode, 20), box, strokes,
    cands: o.cands.slice(0, L.cands).map((c) => line(c, 200)).filter(Boolean), answer, how: o.how, ok: o.ok, build: int(o.build, 0, 1e9) };
}

/** 저장된 파일의 줄들. 쓰다 끊긴 줄은 건너뛴다 */
function readRows(text) {
  const out = [];
  for (const l of text.split('\n')) {
    if (!l) continue;
    try { const o = JSON.parse(l); if (o && typeof o === 'object' && typeof o.id === 'string') out.push(o); } catch (_) { /* 끊긴 줄 */ }
  }
  return out;
}

function createLearningApi({ dataDir, accounts, log, limits }) {
  log = log || ((m) => console.warn(m));
  const L = Object.assign({}, DEFAULTS, limits);
  const dir = path.join(dataDir, 'learning');
  const fileOf = (userId) => {
    if (!FILE_RE.test(`${userId}.jsonl`)) throw new HttpError(400, '계정 번호가 잘못되었어요');
    return path.join(dir, `${userId}.jsonl`);
  };

  const boxes = new Map(); // 계정 id → { ids, bytes, torn } (파일에 무엇이 있나)
  const chains = new Map(); // 계정 id → 차례. 받기와 지우기가 엇갈리지 않게
  let total = 0;

  /** 동의를 거뒀거나 없어진 계정의 파일이 남아 있으면 지운다 (지우는 도중에 꺼졌을 때) */
  function sweep() {
    let names = [];
    try { names = fs.readdirSync(dir); } catch (e) { if (e.code !== 'ENOENT') log(`learning: ${e.message}`); }
    for (const name of names) {
      const m = FILE_RE.exec(name);
      if (!m) continue;
      try {
        if (accounts.learningOf(m[1])) total += fs.statSync(path.join(dir, name)).size;
        else fs.unlinkSync(path.join(dir, name));
      } catch (e) { log(`learning ${e.code || e.message}`); }
    }
  }
  sweep();

  function inTurn(userId, job) {
    const p = (chains.get(userId) || Promise.resolve()).then(job);
    const quiet = p.catch(() => {});
    chains.set(userId, quiet);
    quiet.then(() => { if (chains.get(userId) === quiet) chains.delete(userId); });
    return p;
  }

  async function boxOf(userId) {
    let b = boxes.get(userId);
    if (b) return b;
    let text = '';
    try { text = await fs.promises.readFile(fileOf(userId), 'utf8'); } catch (e) { if (e.code !== 'ENOENT') throw e; }
    b = { ids: new Set(readRows(text).map((r) => r.id)), bytes: Buffer.byteLength(text), torn: !!text && !text.endsWith('\n') };
    if (boxes.size > 500) boxes.clear();
    boxes.set(userId, b);
    return b;
  }

  const posts = new Map(); // 계정 id → 보낸 시각들
  function checkRate(userId) {
    const now = Date.now();
    const mine = (posts.get(userId) || []).filter((t) => now - t < HOUR);
    if (mine.length >= L.postsPerHour) throw new HttpError(429, '너무 자주 보냈어요', 'too_many');
    posts.set(userId, [...mine, now]);
    if (posts.size > 5000) for (const [k, v] of posts) if (now - v[v.length - 1] > HOUR) posts.delete(k);
  }

  /** 켜져 있으면 이때부터의 것만 받는다. 꺼져 있으면 403 */
  function needConsent(userId) {
    const c = accounts.learningOf(userId);
    if (!c) throw new HttpError(403, '학습에 활용하는 데 동의한 학생 것만 받아요', 'consent_off');
    return c.since;
  }

  async function take(req, u) {
    accounts.need(u, 'student');
    needConsent(u.id);
    checkRate(u.id);
    const b = await readJson(req, L.body);
    if (!Array.isArray(b.items)) throw new HttpError(400, 'items 를 보내세요');
    if (b.items.length > L.perPost) throw new HttpError(400, `한 번에 ${L.perPost}개까지 보낼 수 있어요`);
    return inTurn(u.id, async () => {
      const box = await boxOf(u.id);
      const since = needConsent(u.id); // 보내는 사이에 거뒀을 수 있다. 여기부터 쓰기까지는 지우기가 끼어들지 못한다
      let text = '', stored = 0, full = false;
      const fresh = [];
      for (const raw of b.items) {
        const it = cleanItem(raw, L, Date.now());
        if (!it || it.at < since - SKEW || box.ids.has(it.id) || fresh.includes(it.id)) continue;
        const row = `${JSON.stringify(it)}\n`;
        const size = Buffer.byteLength(text) + Buffer.byteLength(row);
        if (row.length > L.itemBytes) continue;
        if (box.ids.size + fresh.length >= L.userItems || box.bytes + size > L.userBytes || total + size > L.totalBytes) { full = true; break; }
        text += row;
        fresh.push(it.id);
        stored++;
      }
      if (stored) {
        if (box.torn) text = `\n${text}`;
        try {
          await fs.promises.mkdir(dir, { recursive: true });
          const fh = await fs.promises.open(fileOf(u.id), 'a');
          try { await fh.writeFile(text, 'utf8'); await fh.sync(); } finally { await fh.close(); }
        } catch (e) {
          boxes.delete(u.id); // 어디까지 적혔는지 다음에 파일을 보고 안다
          log(`learning 저장 실패: ${e.message}`);
          throw new HttpError(503, '지금은 저장할 수 없어요. 잠시 뒤에 다시 시도해 주세요', 'save_failed');
        }
        const n = Buffer.byteLength(text);
        for (const id of fresh) box.ids.add(id);
        box.torn = false;
        box.bytes += n;
        total += n;
      }
      return { ok: true, stored, ...(full ? { full: true } : {}) };
    });
  }

  /** 동의를 거두거나, 기록을 초기화하거나, 계정을 지울 때 부른다: 그 사람 것을 모두 지운다 */
  function removeUser(userId) {
    return inTurn(userId, async () => {
      const file = fileOf(userId);
      boxes.delete(userId);
      for (let i = 0; ; i++) {
        try {
          const { size } = await fs.promises.stat(file);
          await fs.promises.unlink(file);
          total = Math.max(0, total - size);
          return true;
        } catch (e) {
          if (e.code === 'ENOENT') return false;
          if (i >= UNLINK_WAITS.length) {
            log(`★ learning/${userId}.jsonl 을(를) 지우지 못했습니다 (${e.code}). 서버를 다시 켜면 지웁니다.`);
            throw new HttpError(503, '모아 둔 것을 아직 지우지 못했어요. 잠시 뒤에 다시 꺼 주세요', 'save_failed');
          }
          await new Promise((r) => { setTimeout(r, UNLINK_WAITS[i]); });
        }
      }
    });
  }

  /** @returns {boolean} 처리했으면 true */
  function handle(req, res, url) {
    if (!/^\/api\/learning(\/|$)/.test(url.pathname)) return false;
    if (req.method === 'OPTIONS') { res.writeHead(204, CORS).end(); return true; }
    Promise.resolve().then(async () => {
      const u = accounts.auth(req);
      if (req.method !== 'POST' || url.pathname !== '/api/learning') throw new HttpError(404, '없는 주소이거나 지원하지 않는 방식입니다');
      sendJson(res, 200, await take(req, u));
    }).catch((e) => sendError(res, e, log));
    return true;
  }

  return { handle, removeUser };
}

module.exports = { createLearningApi, readRows };
