'use strict';
/**
 * 필기 창고 — 학생·선생님이 자기 필기를 여러 기기에서 이어 쓴다 (문서: docs/notes-api.md)
 *
 *   GET  /api/notes?since=번호       그 번호 뒤에 바뀐 종이 목록 (필기 내용은 없다)
 *   POST /api/notes/sync             종이마다 바뀐 획만 보내고, 그 사이 다른 기기에서 바뀐 획만 받는다
 *
 * 본인 필기만 읽고 쓴다. 종이 하나 = 열쇠 하나: c/… 개념 쪽, d/… 풀던 종이, a/… 채점된 풀이.
 * 획마다 (c, n) 이 붙는다. c 가 홀수면 있는 획, 짝수면 지운 획이고 큰 쪽이 이긴다(지움 > 고침).
 *
 * 저장: DATA_DIR/notes/<사용자>/index.json (종이마다 번호·크기) + <열쇠의 sha256>.gz (종이 하나)
 * 목록 요청은 그 사람의 index.json 하나만 읽는다.
 */

const fs = require('fs');
const path = require('path');
const zlib = require('zlib');
const crypto = require('crypto');
const { promisify } = require('util');
const { CORS, HttpError, sendError, pathParts } = require('./http-util');

const gzip = promisify(zlib.gzip);
const gunzip = promisify(zlib.gunzip);

const MB = 1024 * 1024;
const envMb = (name, def) => { const n = Number(process.env[name]); return (Number.isFinite(n) && n > 0 ? n : def) * MB; };
const DEFAULTS = {
  body: 8 * MB, // 보내는 본문 (압축한 크기)
  rawBody: 32 * MB, // 본문을 푼 크기
  paperRaw: 16 * MB, // 종이 하나의 JSON 크기
  strokes: 20000, // 종이 하나의 획 수
  points: 60000, // 획 하나의 점 수
  papers: 20000, // 한 사람의 종이 수
  userBytes: envMb('NOTES_USER_MAX_MB', 200), // 한 사람이 쓰는 저장 공간 (압축한 크기)
  perSync: 40, // 한 번에 주고받는 종이 수
  reply: 6 * MB, // 답이 이보다 커지면 나머지 종이는 다음 번에
  gone: 5000, // 종이마다 기억하는 지운 획 수
  goneDays: 90, // 지운 획을 기억하는 날수
  cachedUsers: 300, // 목록을 메모리에 들고 있는 사람 수
};

const KEY_RE = /^[cda]\/[A-Za-z0-9_~%!*'()-][A-Za-z0-9_.~%!*'()-]{0,399}$/;
const USER_RE = /^[A-Za-z0-9_-]{1,80}$/;
const FILE_RE = /^[0-9a-f]{64}\.gz$/;
const COLOR_RE = /^#[0-9a-fA-F]{6}$/;

/** 앱의 PenKind. 없으면 만년필(예전 필기)이라 적지 않는다 */
const PENS = ['fountain', 'ballpoint', 'pencil', 'brush', 'felt'];

const isInt = (v, min, max) => Number.isInteger(v) && v >= min && v <= max;
const sha256 = (s) => crypto.createHash('sha256').update(s).digest('hex');

/** 종이 하나에 대한 거절 — 같이 보낸 다른 종이는 그대로 처리한다 */
class PaperError extends Error {
  constructor(code, message) { super(message); this.code = code; }
}

function createNotesApi({ dataDir, accounts, log, limits }) {
  log = log || ((m) => console.warn(m));
  const L = Object.assign({}, DEFAULTS, limits);
  const root = path.join(dataDir, 'notes');

  // ── 파일 ──
  /** 임시 파일에 다 쓴 뒤 바꿔 끼운다 (쓰는 도중 꺼져도 예전 파일이 남는다) */
  async function writeFile(file, data) {
    const tmp = `${file}.${process.pid}.${crypto.randomBytes(4).toString('hex')}.tmp`;
    try {
      const fh = await fs.promises.open(tmp, 'w');
      try { await fh.writeFile(data); await fh.sync(); } finally { await fh.close(); }
      for (let i = 0; ; i++) {
        try { await fs.promises.rename(tmp, file); break; } catch (e) {
          // 윈도우: 백신 등이 잠깐 잡고 있으면 조금 뒤 다시
          if (i >= 5 || !['EPERM', 'EACCES', 'EBUSY'].includes(e.code)) throw e;
          await new Promise((r) => setTimeout(r, 20 * (i + 1)));
        }
      }
    } catch (e) {
      fs.promises.unlink(tmp).catch(() => {});
      throw e;
    }
  }

  // ── 사람마다 목록 ──
  /** @type {Map<string, {id: string, dir: string, era: string, rev: number, bytes: number, papers: Map<string, {r: number, b: number, n: number}>, chain: Promise<any>, busy: number}>} */
  const users = new Map();

  async function loadUser(id) {
    const dir = path.join(root, id);
    const u = { id, dir, era: '', rev: 0, bytes: 0, papers: new Map(), chain: Promise.resolve(), busy: 0 };
    const file = path.join(dir, 'index.json');
    let j = null;
    try {
      j = JSON.parse(await fs.promises.readFile(file, 'utf8'));
      if (!j || typeof j.era !== 'string' || !Array.isArray(j.papers)) throw new Error('모양이 다릅니다');
    } catch (e) {
      j = null;
      if (e.code !== 'ENOENT') {
        if (e.code) throw e; // 읽기 자체가 안 됨 — 빈 목록으로 덮어쓰지 않는다
        log(`필기 목록이 깨져 종이에서 다시 만듭니다 (${id}): ${e.message}`);
        await fs.promises.rename(file, `${file}.broken-${Date.now()}`).catch(() => {});
      }
    }
    if (j) {
      u.era = j.era;
      u.rev = j.rev || 0;
      for (const [key, r, b, n] of j.papers) u.papers.set(key, { r, b, n });
    } else {
      // 새 사람이거나 목록을 잃었다. era 가 달라지므로 기기들이 처음부터 다시 맞춘다.
      u.era = crypto.randomBytes(8).toString('hex');
      const names = await fs.promises.readdir(dir).catch((e) => { if (e.code === 'ENOENT') return []; throw e; });
      for (const name of names.filter((x) => FILE_RE.test(x))) {
        try {
          const buf = await fs.promises.readFile(path.join(dir, name));
          const p = JSON.parse((await gunzip(buf)).toString('utf8'));
          if (KEY_RE.test(p.key) && fileOf(u, p.key).endsWith(name)) {
            u.papers.set(p.key, { r: p.rev, b: buf.length, n: p.entries.filter((e) => e.c % 2 === 1).length });
          }
        } catch (e) { log(`필기 종이를 읽지 못했습니다 (${id}/${name}): ${e.message}`); }
      }
    }
    for (const p of u.papers.values()) { u.bytes += p.b; u.rev = Math.max(u.rev, p.r); }
    return u;
  }

  /** 한 사람의 요청은 하나씩 차례로 (두 기기가 동시에 보내도 서로 덮어쓰지 않는다) */
  function withUser(id, job) {
    if (!USER_RE.test(id)) return Promise.reject(new HttpError(400, '계정이 올바르지 않습니다'));
    let slot = users.get(id);
    if (slot) users.delete(id); // 가장 최근에 쓴 사람을 맨 뒤로
    else slot = { chain: Promise.resolve(), busy: 0, u: null };
    users.set(id, slot);
    slot.busy++;
    const run = slot.chain.then(async () => {
      if (!slot.u) slot.u = await loadUser(id);
      return job(slot.u);
    });
    slot.chain = run.catch(() => {}).then(() => {
      slot.busy--;
      if (users.size > L.cachedUsers) {
        for (const [k, s] of users) {
          if (users.size <= L.cachedUsers) break;
          if (s.busy === 0) users.delete(k);
        }
      }
    });
    return run;
  }

  function saveIndex(u) {
    const papers = [...u.papers].map(([key, p]) => [key, p.r, p.b, p.n]);
    return writeFile(path.join(u.dir, 'index.json'), JSON.stringify({ v: 1, era: u.era, rev: u.rev, papers }));
  }

  // ── 종이 ──
  // 열쇠를 그대로 파일 이름으로 쓰지 않는다 (경로 탈출·이름 길이·대소문자 문제를 없앤다)
  function fileOf(u, key) { return path.join(u.dir, `${sha256(key)}.gz`); }

  async function readPaper(u, key) {
    const fresh = { v: 1, key, rev: 0, floor: 0, meta: null, entries: [] };
    let buf;
    try { buf = await fs.promises.readFile(fileOf(u, key)); } catch (e) {
      if (e.code === 'ENOENT') return fresh;
      throw e;
    }
    try {
      const p = JSON.parse((await gunzip(buf)).toString('utf8'));
      if (p.key !== key || !Array.isArray(p.entries)) throw new Error('모양이 다릅니다');
      return p;
    } catch (e) {
      // 깨진 종이는 치워 두고 비운다. 번호가 0 이 되어 기기가 가진 획을 모두 다시 보낸다.
      log(`필기 종이가 깨져 따로 둡니다 (${u.id}): ${e.message}`);
      await fs.promises.rename(fileOf(u, key), `${fileOf(u, key)}.broken-${Date.now()}`).catch(() => {});
      return fresh;
    }
  }

  function cleanStroke(id, s) {
    const bad = () => { throw new PaperError('bad', '필기 모양이 잘못되었습니다'); };
    if (!s || typeof s !== 'object' || !Array.isArray(s.points)) bad();
    if (s.points.length > L.points) throw new PaperError('too_big', '획 하나가 너무 깁니다');
    if (!COLOR_RE.test(s.color) || !(s.width >= 0 && s.width <= 1000)) bad();
    for (const p of s.points) {
      if (!Array.isArray(p) || p.length < 2 || p.length > 4) bad();
      for (const v of p) if (typeof v !== 'number' || !Number.isFinite(v)) bad();
    }
    return {
      id,
      tool: s.tool === 'highlighter' ? 'highlighter' : 'pen',
      ...(PENS.includes(s.pen) ? { pen: s.pen } : {}),
      color: s.color,
      alpha: isInt(s.alpha, 0, 255) ? s.alpha : 255,
      width: s.width,
      startedAt: Number.isFinite(s.startedAt) ? s.startedAt : 0,
      points: s.points,
    };
  }

  function cleanMeta(m) {
    if (!m || typeof m !== 'object') return null;
    const out = { pageHeight: Number.isFinite(m.pageHeight) ? Math.min(100000, Math.max(0, m.pageHeight)) : 0 };
    if (isInt(m.sheet, 0, 1000)) out.sheet = m.sheet;
    if (Array.isArray(m.notAnswer)) out.notAnswer = m.notAnswer.filter((x) => typeof x === 'string' && x.length <= 80).slice(0, L.strokes);
    return out;
  }

  /** 종이 높이는 긴 쪽, 문제지 배치는 예전 쪽, 답이 아닌 획은 합집합 (앱의 NotePaper 와 같은 규칙) */
  function mergeMeta(a, b) {
    if (!a) return b;
    if (!b) return a;
    const out = { pageHeight: Math.max(a.pageHeight, b.pageHeight), sheet: Math.min(a.sheet || 0, b.sheet || 0) };
    if (a.notAnswer || b.notAnswer) out.notAnswer = [...new Set([...(a.notAnswer || []), ...(b.notAnswer || [])])];
    return out;
  }

  /** 종이 하나를 합치고, 이 기기가 아직 모르는 것을 돌려준다 */
  async function syncPaper(u, q) {
    if (!q || typeof q !== 'object' || typeof q.key !== 'string' || !KEY_RE.test(q.key)) {
      return { key: q && typeof q.key === 'string' ? q.key.slice(0, 400) : '', error: 'bad', message: '종이 이름이 잘못되었습니다' };
    }
    const key = q.key;
    try {
      const sent = Array.isArray(q.entries) ? q.entries : [];
      const known = u.papers.get(key);
      let since = isInt(q.since, 0, Number.MAX_SAFE_INTEGER) ? q.since : 0;
      if (!known && !sent.length) return { key, rev: 0, ...(since > 0 ? { reset: true } : {}), entries: [] };
      if (known && !sent.length && known.r === since) return { key, rev: since, entries: [] };

      const doc = await readPaper(u, key);
      const reset = since > doc.rev; // 서버가 예전 것으로 되돌아갔다 → 기기가 가진 것을 다시 받는다
      if (reset) since = 0;
      const byId = new Map(doc.entries.map((e) => [e.id, e]));
      const alive = () => { let n = 0; for (const e of byId.values()) if (e.c % 2 === 1) n++; return n; };
      const next = Math.max(u.rev, doc.rev) + 1;
      const accepted = new Set();
      const lost = new Set();
      const wasEmpty = alive() === 0;
      for (const e of sent) {
        if (!e || typeof e.id !== 'string' || !e.id || e.id.length > 80 || !isInt(e.c, 1, 1e9)) throw new PaperError('bad', '필기 모양이 잘못되었습니다');
        const live = e.c % 2 === 1;
        const n = isInt(e.n, 1, 1e9) ? e.n : 1;
        const mine = byId.get(e.id);
        const order = mine ? e.c - mine.c || (live ? n - mine.n : 0) : 1;
        if (order > 0) {
          byId.set(e.id, live ? { id: e.id, c: e.c, n, q: next, s: cleanStroke(e.id, e.s) } : { id: e.id, c: e.c, q: next, t: Date.now() });
          accepted.add(e.id);
        } else if (order < 0 || (live && JSON.stringify(mine.s) !== JSON.stringify(cleanStroke(e.id, e.s)))) {
          lost.add(e.id); // 서버 것이 이긴다
        }
      }
      if (accepted.size) {
        const meta = cleanMeta(q.meta);
        doc.meta = wasEmpty ? meta || doc.meta : mergeMeta(doc.meta, meta);
      }
      // 파일에는 적었는데 목록에는 못 적고 꺼졌던 종이도 새 번호로 다시 알린다
      if (accepted.size || (known ? known.r : 0) !== doc.rev) {
        const n = alive();
        if (n > L.strokes) throw new PaperError('too_big', '종이 한 장에 획이 너무 많습니다');
        doc.entries = prune(doc, [...byId.values()]);
        doc.rev = next;
        const raw = JSON.stringify(doc);
        if (raw.length > L.paperRaw) throw new PaperError('too_big', '종이 한 장의 필기가 너무 큽니다');
        const buf = await gzip(raw);
        const was = known ? known.b : 0;
        if (buf.length > was && u.bytes - was + buf.length > L.userBytes) throw new PaperError('full', '필기 저장 공간이 가득 찼습니다');
        if (!known && u.papers.size >= L.papers) throw new PaperError('full', '필기한 종이가 너무 많습니다');
        await fs.promises.mkdir(u.dir, { recursive: true });
        await writeFile(fileOf(u, key), buf);
        u.papers.set(key, { r: next, b: buf.length, n });
        u.bytes += buf.length - was;
        u.rev = next;
        u.dirty = true;
      }
      // 오래된 지움 표시를 버린 뒤라 "바뀐 것만" 으로는 모자란 기기 → 전부 준다
      const full = since > 0 && since < (doc.floor || 0);
      const entries = [];
      for (const e of doc.entries) {
        if (!full && accepted.has(e.id)) continue;
        if (full || e.q > since || lost.has(e.id)) entries.push(e.c % 2 === 1 ? { id: e.id, c: e.c, n: e.n, s: e.s } : { id: e.id, c: e.c });
      }
      return { key, rev: doc.rev, ...(full ? { full } : {}), ...(reset ? { reset } : {}), ...(doc.meta ? { meta: doc.meta } : {}), entries };
    } catch (e) {
      if (e instanceof PaperError) return { key, error: e.code, message: e.message };
      throw e;
    }
  }

  /** 오래됐거나 너무 많은 지움 표시를 버린다 (버린 번호까지를 floor 로 적어 둔다) */
  function prune(doc, entries) {
    const cutoff = Date.now() - L.goneDays * 86400000;
    const gone = entries.filter((e) => e.c % 2 === 0).sort((a, b) => a.q - b.q);
    const drop = new Set(gone.filter((e, i) => e.t < cutoff || i < gone.length - L.gone));
    if (!drop.size) return entries;
    for (const e of drop) doc.floor = Math.max(doc.floor || 0, e.q);
    return entries.filter((e) => !drop.has(e));
  }

  // ── 요청 ──
  function readBody(req) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      let size = 0;
      let done = false;
      req.on('data', (c) => {
        if (done) return;
        size += c.length;
        if (size > L.body) {
          done = true;
          reject(new HttpError(413, '한 번에 보낸 필기가 너무 큽니다'));
          req.resume();
          return;
        }
        chunks.push(c);
      });
      req.on('end', () => { if (!done) { done = true; resolve(Buffer.concat(chunks)); } });
      req.on('error', (e) => { if (!done) { done = true; reject(e); } });
    });
  }

  async function readRequest(req) {
    let buf = await readBody(req);
    if (/\bgzip\b/i.test(String(req.headers['content-encoding'] || ''))) {
      try { buf = await gunzip(buf, { maxOutputLength: L.rawBody }); } catch (e) {
        if (e.code === 'ERR_BUFFER_TOO_LARGE') throw new HttpError(413, '한 번에 보낸 필기가 너무 큽니다');
        throw new HttpError(400, '압축이 손상되었습니다');
      }
    }
    let j;
    try { j = JSON.parse(buf.toString('utf8')); } catch (_) { throw new HttpError(400, 'JSON 형식이 잘못되었습니다'); }
    if (!j || !Array.isArray(j.papers)) throw new HttpError(400, 'papers 를 보내세요');
    if (j.papers.length > L.perSync) throw new HttpError(400, `한 번에 ${L.perSync}장까지 보낼 수 있습니다`);
    return j;
  }

  async function reply(req, res, obj) {
    let body = Buffer.from(JSON.stringify(obj), 'utf8');
    const head = { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' };
    if (body.length > 1024 && /\bgzip\b/i.test(String(req.headers['accept-encoding'] || ''))) {
      body = await gzip(body);
      head['Content-Encoding'] = 'gzip';
    }
    head['Content-Length'] = body.length;
    res.writeHead(200, Object.assign(head, CORS));
    res.end(body);
  }

  function list(u, url) {
    const since = Number(url.searchParams.get('since')) || 0;
    const limit = Math.min(1000, Math.max(1, Number(url.searchParams.get('limit')) || 1000));
    let papers = [];
    if (since < u.rev) {
      for (const [key, p] of u.papers) if (p.r > since) papers.push({ key, rev: p.r, strokes: p.n });
      papers.sort((a, b) => a.rev - b.rev);
    }
    const more = papers.length > limit;
    if (more) papers = papers.slice(0, limit);
    return { era: u.era, rev: u.rev, next: more ? papers[papers.length - 1].rev : u.rev, more, papers };
  }

  async function sync(u, body) {
    if (!accounts.isHere(u.id)) throw new HttpError(401, '지운 계정이에요');
    if (typeof body.era === 'string' && body.era && body.era !== u.era) {
      throw new HttpError(409, '필기 목록을 처음부터 다시 맞춰야 합니다');
    }
    const papers = [];
    let size = 0;
    try {
      for (const q of body.papers) {
        if (size > L.reply) { papers.push({ key: q && q.key, later: true }); continue; }
        const r = await syncPaper(u, q);
        size += r.entries && r.entries.length ? JSON.stringify(r.entries).length : 0;
        papers.push(r);
      }
    } finally {
      if (u.dirty) { await saveIndex(u); u.dirty = false; }
    }
    return { era: u.era, rev: u.rev, papers };
  }

  async function route(req, res, url) {
    const parts = pathParts(url.pathname).slice(1); // 'api' 다음
    const me = accounts.auth(req);
    if (parts.length === 1 && req.method === 'GET') return reply(req, res, await withUser(me.id, (u) => list(u, url)));
    if (parts.length === 2 && parts[1] === 'sync' && req.method === 'POST') {
      const body = await readRequest(req);
      return reply(req, res, await withUser(me.id, (u) => sync(u, body)));
    }
    throw new HttpError(404, '없는 주소이거나 지원하지 않는 방식입니다');
  }

  /** @returns {boolean} 처리했으면 true */
  function handle(req, res, url) {
    if (!/^\/api\/notes(\/|$)/.test(url.pathname)) return false;
    if (req.method === 'OPTIONS') { res.writeHead(204, CORS).end(); return true; }
    Promise.resolve().then(() => route(req, res, url)).catch((e) => sendError(res, e, log));
    return true;
  }

  /** 계정을 지울 때 부른다: 그 사람의 필기 폴더를 통째로 지운다. 먼저 온 저장이 끝난 뒤에 지우고, 뒤에 온 저장은 sync 가 거절한다 */
  async function removeUser(userId) {
    if (!USER_RE.test(userId)) return;
    await withUser(userId, async () => {
      await fs.promises.rm(path.join(root, userId), { recursive: true, force: true, maxRetries: 8, retryDelay: 100 });
      users.get(userId).u = null; // 메모리에 든 목록도 버린다
    });
  }

  return { handle, removeUser };
}

module.exports = { createNotesApi };
