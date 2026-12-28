'use strict';
/**
 * 버그·불편 신고와 오류 기록 (문서: docs/feedback-api.md)
 *
 *  로그인한 사람(학생·선생님):
 *    POST /api/feedback              신고 보내기. 같은 id 로 다시 보내면 새로 만들지 않고 전에 받은 것을 돌려준다
 *    GET  /api/feedback              내가 보낸 신고 (상태와 답장)
 *    POST /api/feedback/errors       오류 기록만 보내기 (앱에서 스위치를 켠 사람만 보낸다)
 *
 *  관리자 (선생님 로그인 + 관리자 키):
 *    GET    /api/admin/feedback?status=&kind=&version=&where=&q=&sort=new|many&skip=&limit=
 *    GET    /api/admin/feedback/errors?status=&version=&where=&q=&sort=many|new&skip=&limit=
 *    GET    /api/admin/feedback/:id/photo
 *    POST   /api/admin/feedback/:id           { status?, reply? }
 *    POST   /api/admin/feedback/errors/:key   { status }
 *    DELETE /api/admin/feedback/:id  ·  /api/admin/feedback/errors/:key
 *  관리자 키 없이 선생님 로그인만 하면 목록 읽기만 되고, 보낸 사람 이름과 사진은 주지 않는다.
 *
 * 저장: DATA_DIR/feedback/feedback.json + photos/<신고 id>.png|jpg
 * 이름은 저장하지 않고 볼 때 계정에서 찾는다. 계정이 없어지면 이름도 함께 없어진다.
 */

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { JsonStore } = require('./json-store');
const { CORS, HttpError, sendJson, sendError, readJson, pathParts, charLen, charSlice } = require('./http-util');
const { decodeImage } = require('./questions');

const KINDS = ['broken', 'annoying', 'wish', 'book']; // 안 돼요 · 불편해요 · 이랬으면 좋겠어요 · 교재 내용이 틀려요
const STATUSES = ['open', 'fixing', 'done']; // 접수 · 고치는 중 · 고쳤어요
const MB = 1024 * 1024;
const HOUR = 3600000;
const CTRL_LINE = /[\u0000-\u001F\u007F\u200B\u2028\u2029]/g; // eslint-disable-line no-control-regex
const CTRL_BODY = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g; // eslint-disable-line no-control-regex
const ID_RE = /^[A-Za-z0-9_-]{8,60}$/;
const envMb = (name, def) => { const n = Number(process.env[name]); return (Number.isFinite(n) && n > 0 ? n : def) * MB; };
const DEFAULTS = {
  body: 4 * MB,
  errorBody: 512 * 1024,
  text: 2000, // 글자 수
  perHour: 20, // 한 사람이 한 시간에 보내는 신고
  perUser: 200, // 한 사람의 신고 수
  reports: 5000,
  replies: 50,
  errorsPerReport: 20,
  errorsPerPost: 40,
  errorPostsPerHour: 30,
  groups: 1000, // 서로 다른 오류
  seen: 1000, // 오류 하나마다 기억하는 "누가 몇 번까지 보냈나"
  userPhotoBytes: 30 * MB,
  photoBytes: envMb('FEEDBACK_MAX_MB', 500), // 사진 전체
};

const line = (v, max) => (typeof v === 'string' ? charSlice(v.replace(CTRL_LINE, ' ').replace(/\s+/g, ' ').trim(), max) : '');
const body = (v) => (typeof v === 'string' ? v.replace(/\r\n?/g, '\n').replace(CTRL_BODY, '').trim() : '');
const int = (v, min, max, def) => { const n = Math.round(Number(v)); return Number.isFinite(n) ? Math.min(max, Math.max(min, n)) : def; };
const newId = () => `fb_${Date.now().toString(36)}${crypto.randomBytes(4).toString('hex')}`;
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');
/** 앱에서 이미 지우고 보내지만, 오류 글에 연락처가 섞여 오면 여기서도 가린다 */
const mask = (s) => s.replace(/[^\s@]+@[^\s@]+/g, '…').replace(/\b01\d[-. ]?\d{3,4}[-. ]?\d{4}\b/g, '…');

/** 이름표마다 센다 (버전, 화면). 종류가 너무 많아지면 새 이름은 세지 않는다 */
function bump(counts, name, n) {
  if (!name || name in Object.prototype || (!Object.hasOwn(counts, name) && Object.keys(counts).length >= 40)) return;
  counts[name] = (counts[name] || 0) + n;
}
const ranked = (counts) => Object.entries(counts).sort((a, b) => b[1] - a[1]).map(([name, count]) => ({ name, count }));

function createFeedbackApi({ dataDir, accounts, checkKey, log, limits }) {
  log = log || ((m) => console.warn(m));
  const L = Object.assign({}, DEFAULTS, limits);
  const root = path.join(dataDir, 'feedback');
  const photoDir = path.join(root, 'photos');
  const store = new JsonStore({ file: path.join(root, 'feedback.json'), empty: () => ({ version: 1, reports: [], groups: {} }), log }).load();
  const data = store.data;
  const reports = () => data.reports;
  const sizeOf = (list) => list.reduce((n, r) => n + (r.photo ? r.photo.bytes : 0), 0);

  /** 디스크에 적힌 뒤에만 "받았다" 고 답한다. 앱은 같은 id 로 다시 보내므로 두 번 접수되지 않는다 */
  async function persist() {
    if (!await store.save()) throw new HttpError(503, '지금은 저장할 수 없어요. 잠시 뒤에 다시 시도해 주세요', 'save_failed');
  }

  // ── 받은 것 다듬기 ──
  function cleanInfo(v) {
    const o = v && typeof v === 'object' ? v : {};
    return { version: line(o.version, 40), build: int(o.build, 0, 1e9, 0), device: line(o.device, 160), size: line(o.size, 40), where: line(o.where, 60), problemId: line(o.problemId, 160) };
  }
  function cleanError(v) {
    if (!v || typeof v !== 'object' || typeof v.id !== 'string' || !ID_RE.test(v.id)) return null;
    const message = mask(line(v.message, 300));
    if (!message) return null;
    const stack = mask(body(v.stack)).split('\n').slice(0, 12).map((s) => s.trim().slice(0, 200)).filter(Boolean);
    const now = Date.now();
    return { id: v.id, message, stack, where: line(v.where, 60), version: line(v.version, 40), build: int(v.build, 0, 1e9, 0),
      n: int(v.n, 1, 100000, 1), at: Math.min(now, int(v.at, 0, now, now)) };
  }
  /** 같은 오류인가: 글의 숫자와 줄 번호는 빼고 본다 (버전이 바뀌면 줄 번호가 달라진다) */
  function keyOf(e) {
    const frames = e.stack.slice(0, 3).map((s) => s.replace(/^#\d+\s+/, '').replace(/(:\d+)+/g, ''));
    return sha([e.message.replace(/\d+(\.\d+)?/g, '#'), ...frames].join('\n')).slice(0, 16);
  }

  /** 오류 하나를 묶음에 더한다. n 은 그 기기에서 지금까지 난 횟수라, 같은 것을 다시 보내도 늘어난 만큼만 센다 */
  function addError(userId, e, device) {
    const key = keyOf(e);
    let g = data.groups[key];
    if (!g) {
      const keys = Object.keys(data.groups);
      if (keys.length >= L.groups) { // 고친 것부터, 그다음 오래된 것부터 자리를 비운다
        const old = keys.sort((a, b) => (data.groups[b].status === 'done') - (data.groups[a].status === 'done') || data.groups[a].last - data.groups[b].last)[0];
        delete data.groups[old];
      }
      g = data.groups[key] = { key, message: e.message, stack: e.stack, status: 'open', count: 0, first: e.at, last: e.at, people: {}, versions: {}, wheres: {}, seen: {}, build: 0, device: '' };
    }
    const mark = `${userId}|${e.id}`;
    const more = Math.max(0, e.n - (g.seen[mark] || 0));
    if (more) {
      delete g.seen[mark];
      g.seen[mark] = e.n;
      const marks = Object.keys(g.seen);
      if (marks.length > L.seen) delete g.seen[marks[0]];
      g.count += more;
      g.people[userId] = 1;
      bump(g.versions, e.version, more);
      bump(g.wheres, e.where, more);
      if (g.status === 'done' && e.build > (g.doneBuild || 0)) { g.status = 'open'; g.again = true; } // 고친 뒤에 나온 버전에서 또 났다
    }
    g.first = Math.min(g.first, e.at);
    if (e.at >= g.last) { g.last = e.at; g.device = device || g.device; }
    if (e.build >= g.build) { g.build = e.build; g.message = e.message; g.stack = e.stack; } // 가장 새 버전의 줄 번호를 보인다
    return key;
  }

  // ── 사진 ──
  async function savePhoto(id, img) {
    await fs.promises.mkdir(photoDir, { recursive: true });
    const name = `${id}.${img.ext}`;
    const tmp = path.join(photoDir, `.${name}.tmp`);
    try {
      await fs.promises.writeFile(tmp, img.buf);
      await fs.promises.rename(tmp, path.join(photoDir, name));
    } catch (e) { await fs.promises.unlink(tmp).catch(() => {}); throw e; }
    return { name, bytes: img.buf.length };
  }
  const dropPhoto = (r) => (r.photo ? fs.promises.unlink(path.join(photoDir, r.photo.name)).catch(() => {}) : null);

  // ── 보내는 사람 ──
  const mineView = (r) => ({ id: r.cid, kind: r.kind, text: r.text, status: r.status, at: r.at, updatedAt: r.updatedAt, photo: !!r.photo, replies: r.replies });

  const arriving = new Map(); // 같은 신고가 거의 동시에 두 번 왔을 때
  async function create(req, u) {
    const b = await readJson(req, L.body);
    const cid = typeof b.id === 'string' ? b.id : '';
    if (!ID_RE.test(cid)) throw new HttpError(400, '신고 번호가 잘못되었어요', 'bad', 'id');
    const slot = `${u.id}|${cid}`;
    while (arriving.has(slot)) await arriving.get(slot);
    const same = reports().find((r) => r.userId === u.id && r.cid === cid);
    if (same) { await persist(); return { ok: true, again: true, report: mineView(same) }; }
    const job = take(u, cid, b);
    arriving.set(slot, job.catch(() => {}));
    try { return await job; } finally { arriving.delete(slot); }
  }

  async function take(u, cid, b) {
    if (!accounts.isHere(u.id)) throw new HttpError(401, '지운 계정이에요');
    if (!KINDS.includes(b.kind)) throw new HttpError(400, '어떤 신고인지 골라 주세요', 'bad', 'kind');
    const text = body(b.text);
    if (!text) throw new HttpError(400, '내용을 써 주세요', 'bad', 'text');
    if (charLen(text) > L.text) throw new HttpError(400, `내용은 ${L.text}자까지 쓸 수 있어요 (지금 ${charLen(text)}자)`, 'bad', 'text');
    let img = decodeImage(b.photo);
    const now = Date.now();
    const mine = reports().filter((r) => r.userId === u.id);
    if (mine.filter((r) => now - r.at < HOUR).length >= L.perHour) throw new HttpError(429, '한 시간에 보낼 수 있는 만큼 다 보냈어요. 잠시 뒤에 다시 보내 주세요', 'too_many');
    makeRoom(mine, L.perUser, '아직 답을 기다리는 신고가 너무 많아요');
    makeRoom(reports(), L.reports, '지금은 신고가 너무 많이 밀려 있어요. 나중에 다시 보내 주세요');
    // 사진 자리가 없어도 글은 받는다
    const noRoom = !!img && (sizeOf(mine) + img.buf.length > L.userPhotoBytes || sizeOf(reports()) + img.buf.length > L.photoBytes);
    if (noRoom) img = null;
    const info = cleanInfo(b.info);
    const r = { id: newId(), cid, userId: u.id, role: u.role, kind: b.kind, text, status: 'open', at: now, updatedAt: now,
      writtenAt: Math.min(now, int(b.at, 0, now, now)), info, errors: [], photo: null, replies: [] };
    if (img) r.photo = await savePhoto(r.id, img);
    for (const raw of (Array.isArray(b.errors) ? b.errors : []).slice(0, L.errorsPerReport)) {
      const e = cleanError(raw);
      if (e) r.errors.push({ key: addError(u.id, e, info.device), n: e.n, at: e.at });
    }
    reports().push(r);
    await persist();
    return { ok: true, report: mineView(r), ...(noRoom ? { photoDropped: true } : {}) };
  }

  /** 가득 찼으면 이미 고친 신고 가운데 가장 오래된 것을 비운다. 그런 것이 없으면 받지 않는다 */
  function makeRoom(list, max, message) {
    if (list.length < max) return;
    const old = list.filter((r) => r.status === 'done').sort((a, b) => a.at - b.at)[0];
    if (!old) throw new HttpError(429, message, 'full');
    dropPhoto(old);
    data.reports = reports().filter((r) => r !== old);
  }

  const posts = new Map(); // 사용자 → 오류 기록을 보낸 시각들
  async function takeErrors(req, u) {
    const now = Date.now();
    const mine = (posts.get(u.id) || []).filter((t) => now - t < HOUR);
    if (mine.length >= L.errorPostsPerHour) throw new HttpError(429, '오류 기록을 너무 자주 보냈어요', 'too_many');
    posts.set(u.id, [...mine, now]);
    if (posts.size > 5000) for (const [k, v] of posts) if (now - v[v.length - 1] > HOUR) posts.delete(k);
    const b = await readJson(req, L.errorBody);
    if (!Array.isArray(b.errors)) throw new HttpError(400, 'errors 를 보내세요');
    if (b.errors.length > L.errorsPerPost) throw new HttpError(400, `한 번에 ${L.errorsPerPost}개까지 보낼 수 있어요`);
    const { device } = cleanInfo(b.info);
    let stored = 0;
    for (const raw of b.errors) { const e = cleanError(raw); if (e) { addError(u.id, e, device); stored++; } }
    if (stored) await persist();
    return { ok: true, stored };
  }

  // ── 관리자 ──
  /** 이름 없이 "같은 사람인지" 만 알 수 있는 짧은 표 */
  const tagOf = (userId) => sha(`feedback|${userId}`).slice(0, 6);
  function groupView(g) {
    return { key: g.key, message: g.message, stack: g.stack, status: g.status, again: !!g.again, count: g.count, people: Object.keys(g.people).length,
      first: g.first, last: g.last, versions: ranked(g.versions), wheres: ranked(g.wheres), device: g.device };
  }
  function reportView(r, full) {
    const u = full ? accounts.userById(r.userId) : null;
    return { id: r.id, kind: r.kind, text: r.text, status: r.status, at: r.at, writtenAt: r.writtenAt, updatedAt: r.updatedAt, role: r.role, who: tagOf(r.userId),
      ...(full ? { name: u ? u.name : '(탈퇴)' } : {}), info: r.info, photo: !!r.photo, replies: r.replies,
      errors: r.errors.map((e) => ({ n: e.n, at: e.at, key: e.key, message: data.groups[e.key] ? data.groups[e.key].message : '(지운 오류)' })) };
  }
  function page(url, list) {
    const skip = int(url.searchParams.get('skip'), 0, 1e6, 0);
    const limit = int(url.searchParams.get('limit') || 50, 1, 200, 50);
    return { total: list.length, skip, list: list.slice(skip, skip + limit) };
  }
  function filterOf(url) {
    const get = (k) => (url.searchParams.get(k) || '').trim();
    const f = { status: get('status'), kind: get('kind'), version: get('version'), where: get('where'), q: get('q').toLowerCase(), sort: get('sort') };
    if (f.status && !STATUSES.includes(f.status)) throw new HttpError(400, `status 는 ${STATUSES.join('·')} 중 하나입니다`);
    if (f.kind && !KINDS.includes(f.kind)) throw new HttpError(400, `kind 는 ${KINDS.join('·')} 중 하나입니다`);
    return f;
  }
  const tally = (list, of) => { const c = {}; for (const x of list) bump(c, of(x), 1); return ranked(c); };

  function listReports(url, full) {
    const f = filterOf(url);
    const all = reports();
    const list = all.filter((r) => (!f.status || r.status === f.status) && (!f.kind || r.kind === f.kind) && (!f.version || r.info.version === f.version)
      && (!f.where || r.info.where === f.where) && (!f.q || `${r.text}\n${r.info.problemId}\n${r.info.device}`.toLowerCase().includes(f.q)));
    list.sort((a, b) => b.at - a.at);
    if (f.sort === 'many') { // 같은 화면의 같은 종류가 많이 들어온 것부터
      const spot = (r) => `${r.info.where}|${r.kind}`;
      const n = new Map();
      for (const r of list) n.set(spot(r), (n.get(spot(r)) || 0) + 1);
      list.sort((a, b) => n.get(spot(b)) - n.get(spot(a)) || (spot(a) < spot(b) ? -1 : spot(a) > spot(b) ? 1 : 0) || b.at - a.at);
    }
    const { list: rows, ...rest } = page(url, list);
    return { ...rest, reports: rows.map((r) => reportView(r, full)),
      counts: { all: all.length, status: tally(all, (r) => r.status), kind: tally(all, (r) => r.kind), version: tally(all, (r) => r.info.version), where: tally(all, (r) => r.info.where) },
      photoBytes: sizeOf(all), photoMax: L.photoBytes };
  }
  function listErrors(url) {
    const f = filterOf(url);
    const all = Object.values(data.groups);
    const list = all.filter((g) => (!f.status || g.status === f.status) && (!f.version || Object.hasOwn(g.versions, f.version)) && (!f.where || Object.hasOwn(g.wheres, f.where))
      && (!f.q || `${g.message}\n${g.stack.join('\n')}`.toLowerCase().includes(f.q)));
    list.sort(f.sort === 'new' ? (a, b) => b.last - a.last : (a, b) => b.count - a.count || b.last - a.last);
    const sum = (field) => { const c = {}; for (const g of all) for (const k of Object.keys(g[field])) bump(c, k, 1); return ranked(c); };
    const { list: rows, ...rest } = page(url, list);
    return { ...rest, errors: rows.map(groupView), counts: { all: all.length, status: tally(all, (g) => g.status), version: sum('versions'), where: sum('wheres') } };
  }

  const find = (id) => { const r = reports().find((x) => x.id === id); if (!r) throw new HttpError(404, '없는 신고입니다'); return r; };
  const findGroup = (key) => { if (!Object.hasOwn(data.groups, key)) throw new HttpError(404, '없는 오류입니다'); return data.groups[key]; };
  const needStatus = (v) => { if (!STATUSES.includes(v)) throw new HttpError(400, `status 는 ${STATUSES.join('·')} 중 하나입니다`); return v; };

  async function change(req, r) {
    const b = await readJson(req, 64 * 1024);
    const reply = body(b.reply);
    if (b.status === undefined && !reply) throw new HttpError(400, '바꿀 상태나 답장을 보내세요');
    const status = b.status === undefined ? r.status : needStatus(b.status);
    if (charLen(reply) > L.text) throw new HttpError(400, `답장은 ${L.text}자까지 쓸 수 있습니다`);
    if (reply && r.replies.length >= L.replies) throw new HttpError(400, `답장은 ${L.replies}번까지 쓸 수 있습니다`);
    const now = Date.now();
    if (reply) r.replies.push({ text: reply, at: now });
    if (reply || status !== r.status) r.updatedAt = now;
    r.status = status;
    await persist();
    return { report: reportView(r, true) };
  }
  async function changeGroup(req, g) {
    g.status = needStatus((await readJson(req, 4096)).status);
    g.again = false;
    if (g.status === 'done') g.doneBuild = g.build; // 이보다 새 버전에서 또 나면 다시 연다
    await persist();
    return { error: groupView(g) };
  }
  async function sendPhoto(res, r) {
    const buf = r.photo ? await fs.promises.readFile(path.join(photoDir, r.photo.name)).catch(() => null) : null;
    if (!buf) throw new HttpError(404, '사진이 없습니다');
    res.writeHead(200, { ...CORS, 'Content-Type': r.photo.name.endsWith('.png') ? 'image/png' : 'image/jpeg', 'Content-Length': buf.length,
      'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' });
    res.end(buf);
  }

  async function admin(req, res, url, parts) {
    const u = accounts.auth(req);
    accounts.need(u, 'teacher');
    const m = req.method;
    const [a, b] = parts;
    const keyed = !!(req.headers['x-admin-key'] || url.searchParams.get('key'));
    if (keyed) checkKey(req, url);
    if (m === 'GET' && !parts.length) return listReports(url, keyed);
    if (m === 'GET' && a === 'errors' && parts.length === 1) return listErrors(url);
    if (!keyed) checkKey(req, url); // 여기부터는 키가 있어야 한다 (없으면 401)
    if (a === 'errors' && parts.length === 2) {
      const g = findGroup(b);
      if (m === 'POST') return changeGroup(req, g);
      if (m === 'DELETE') { delete data.groups[b]; await persist(); return { ok: true }; }
    } else if (a && a !== 'errors') {
      const r = find(a);
      if (m === 'GET' && b === 'photo' && parts.length === 2) { await sendPhoto(res, r); return null; }
      if (m === 'POST' && parts.length === 1) return change(req, r);
      if (m === 'DELETE' && parts.length === 1) {
        data.reports = reports().filter((x) => x !== r);
        await persist();
        await dropPhoto(r);
        return { ok: true };
      }
    }
    return undefined;
  }

  /** 계정을 지울 때 부른다: 그 사람의 신고·사진과, 오류 기록에 남은 표시를 지운다 */
  async function removeUser(userId) {
    const gone = reports().filter((r) => r.userId === userId);
    data.reports = reports().filter((r) => r.userId !== userId);
    for (const g of Object.values(data.groups)) {
      delete g.people[userId];
      for (const k of Object.keys(g.seen)) if (k.startsWith(`${userId}|`)) delete g.seen[k];
    }
    await persist();
    await Promise.all(gone.map(dropPhoto));
    return gone.length;
  }

  async function route(req, res, url) {
    const parts = pathParts(url.pathname).slice(1); // 'api' 다음
    let out;
    if (parts[0] === 'admin') out = await admin(req, res, url, parts.slice(2));
    else {
      const u = accounts.auth(req);
      const at = `${req.method} ${parts.slice(1).join('/')}`;
      if (at === 'GET ') out = { reports: reports().filter((r) => r.userId === u.id).sort((a, b) => b.at - a.at).map(mineView) };
      else if (at === 'POST ') out = await create(req, u);
      else if (at === 'POST errors') out = await takeErrors(req, u);
    }
    if (out === undefined) throw new HttpError(404, '없는 주소이거나 지원하지 않는 방식입니다');
    if (out) sendJson(res, 200, out);
  }

  /** @returns {boolean} 처리했으면 true */
  function handle(req, res, url) {
    if (url.pathname === '/admin/feedback') { res.writeHead(301, { Location: '/admin/feedback/' }).end(); return true; }
    if (!/^\/api\/(admin\/)?feedback(\/|$)/.test(url.pathname)) return false;
    if (req.method === 'OPTIONS') { res.writeHead(204, CORS).end(); return true; }
    Promise.resolve().then(() => route(req, res, url)).catch((e) => sendError(res, e, log));
    return true;
  }

  return { handle, removeUser, saveSync: () => store.saveSync() };
}

module.exports = { createFeedbackApi };
