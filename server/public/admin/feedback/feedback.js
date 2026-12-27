'use strict';
/**
 * 신고 화면 (/admin/feedback/) — 버그·불편 신고와 오류 기록 보기, 상태 바꾸기, 답장.
 * 서버 약속: docs/feedback-api.md
 *
 *  - 로그인 토큰과 관리자 키는 sessionStorage 에만 둔다 (운영 화면과 같은 자리라 오갈 때 다시 묻지 않는다).
 *  - 사용자가 쓴 글과 오류 글은 모두 글자로만 넣는다 (HTML 로 넣는 길을 쓰지 않는다).
 */
(() => {
  const TOKEN = 'solvit.business.token';
  const ADMIN = 'solvit.business.key';
  const NAME = 'solvit.business.name';
  const KIND = { broken: '안 돼요', annoying: '불편해요', wish: '이랬으면 좋겠어요', book: '교재 내용이 틀려요' };
  const STATUS = { open: '접수', fixing: '고치는 중', done: '고쳤어요' };
  const PAGE = 50;
  const $ = (id) => document.getElementById(id);

  /** h('p', { class: 'soft' }, '글자', 다른요소) — 글자는 항상 글자로만 들어간다 */
  function h(tag, attrs, ...kids) {
    const node = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v == null || v === false) continue;
      if (k.startsWith('on')) node.addEventListener(k.slice(2), v); else node.setAttribute(k, v === true ? '' : String(v));
    }
    for (const kid of kids.flat(Infinity)) if (kid != null && kid !== false) node.append(kid);
    return node;
  }
  const say = (el, text) => { el.textContent = text || ''; el.hidden = !text; };
  const seoul = new Intl.DateTimeFormat('ko-KR', { timeZone: 'Asia/Seoul', month: 'long', day: 'numeric', hour: 'numeric', minute: '2-digit' });
  const when = (ms) => (Number.isFinite(ms) && ms > 0 ? seoul.format(new Date(ms)) : '-');
  const num = (n) => (Number.isFinite(n) ? n : 0).toLocaleString('ko-KR');

  const store = {
    get: (k) => { try { return sessionStorage.getItem(k) || ''; } catch (_) { return ''; } },
    set: (k, v) => { try { if (v) sessionStorage.setItem(k, v); else sessionStorage.removeItem(k); } catch (_) { /* 저장을 막아 둔 브라우저 */ } },
  };
  const auth = { token: store.get(TOKEN), key: store.get(ADMIN) };

  class ApiError extends Error { constructor(message, status) { super(message); this.status = status; } }
  async function call(path, { method = 'GET', json, blob } = {}) {
    const headers = {};
    if (auth.token) headers.Authorization = `Bearer ${auth.token}`;
    if (auth.key) {
      if (/[^\x20-\x7e]/.test(auth.key)) throw new ApiError('관리자 키가 맞지 않습니다. 영문과 숫자만 들어갑니다.', 401);
      headers['X-Admin-Key'] = auth.key;
    }
    if (json !== undefined) headers['Content-Type'] = 'application/json';
    let res;
    try { res = await fetch(path, { method, headers, cache: 'no-store', body: json === undefined ? undefined : JSON.stringify(json) }); } catch (_) {
      throw new ApiError('서버에 연결하지 못했습니다. 인터넷과 서버가 켜져 있는지 확인해 주세요.', 0);
    }
    if (blob && res.ok) return res.blob();
    let data = {};
    try { data = JSON.parse(await res.text()) || {}; } catch (_) { /* JSON 이 아닌 답 */ }
    if (!res.ok) throw new ApiError(typeof data.error === 'string' && data.error ? data.error : `서버가 ${res.status} 로 답했습니다.`, res.status);
    return data;
  }

  // ───────────────────────── 들어가기 ─────────────────────────

  function signOut(message) {
    auth.token = '';
    auth.key = '';
    for (const k of [TOKEN, ADMIN, NAME]) store.set(k, '');
    run += 1;
    $('list').replaceChildren(); // 로그아웃한 뒤 남의 글이 화면 뒤에 남지 않게
    $('appPane').hidden = true;
    $('loginPane').hidden = false;
    say($('loginError'), message);
  }
  function failed(err, el) {
    if (err.status === 401 || err.status === 403) signOut(err.message); else say(el, err.message);
  }

  $('loginForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    const [loginId, password, key] = [$('loginId').value.trim(), $('password').value, $('adminKey').value.trim()];
    if (!loginId || !password || !key) { say($('loginError'), '아이디, 비밀번호, 관리자 키를 모두 넣어 주세요.'); return; }
    say($('loginError'), '');
    $('loginBtn').disabled = true;
    auth.token = '';
    auth.key = '';
    try {
      const out = await call('/api/auth/login', { method: 'POST', json: { loginId, password } });
      auth.token = String(out.token || '');
      if (!out.user || out.user.role !== 'teacher') throw new ApiError('선생님 계정으로 들어와 주세요.', 403);
      auth.key = key;
      await call('/api/admin/feedback?limit=1'); // 키가 맞는지 확인
      store.set(TOKEN, auth.token);
      store.set(ADMIN, auth.key);
      store.set(NAME, String(out.user.name || ''));
      $('password').value = '';
      $('adminKey').value = '';
      enter();
    } catch (err) {
      if (auth.token) { auth.key = ''; call('/api/auth/logout', { method: 'POST' }).catch(() => {}); }
      auth.token = '';
      auth.key = '';
      say($('loginError'), err.message);
    } finally { $('loginBtn').disabled = false; }
  });
  $('logout').addEventListener('click', () => { call('/api/auth/logout', { method: 'POST' }).catch(() => {}); signOut(''); });

  function enter() {
    $('loginPane').hidden = true;
    $('appPane').hidden = false;
    const name = store.get(NAME);
    $('whoName').textContent = name ? `${name} 선생님` : '';
    show(location.hash.slice(1));
  }

  // ───────────────────────── 목록 ─────────────────────────

  const VIEWS = {
    reports: { title: '신고', note: '학생과 선생님이 앱에서 보낸 불편한 점입니다. 답장은 보낸 사람의 앱에 나옵니다.', path: '/api/admin/feedback', field: 'reports', unit: '건', row: reportRow,
      sorts: [['new', '새것부터'], ['many', '많이 나온 순']] },
    errors: { title: '오류 기록', note: '같은 오류는 하나로 묶었습니다. 고쳤다고 표시한 뒤 새 버전에서 또 나면 다시 접수로 돌아옵니다.', path: '/api/admin/feedback/errors', field: 'errors', unit: '가지', row: errorRow,
      sorts: [['many', '많이 나온 순'], ['new', '최근에 난 순']] },
  };
  const FILTERS = ['status', 'kind', 'version', 'where', 'sort'];
  let view = 'reports';
  let run = 0;

  function show(name) {
    view = Object.hasOwn(VIEWS, name) ? name : 'reports';
    const v = VIEWS[view];
    document.querySelectorAll('.nav button').forEach((b) => { if (b.dataset.view === view) b.setAttribute('aria-current', 'page'); else b.removeAttribute('aria-current'); });
    $('title').textContent = v.title;
    $('note').textContent = v.note;
    $('f-kind').hidden = view !== 'reports';
    for (const f of FILTERS) $(`f-${f}`).replaceChildren();
    $('f-sort').replaceChildren(...v.sorts.map(([id, label]) => h('option', { value: id }, label)));
    $('f-q').value = '';
    $('list').replaceChildren();
    load();
  }
  document.querySelectorAll('.nav button').forEach((b) => b.addEventListener('click', () => {
    if (location.hash === `#${b.dataset.view}`) show(b.dataset.view); else location.hash = b.dataset.view;
  }));
  window.addEventListener('hashchange', () => { if (!$('appPane').hidden) show(location.hash.slice(1)); });

  /** 고르는 칸에는 지금 있는 것과 개수만 보인다. 고른 것은 그대로 둔다 */
  function fillFilter(id, all, rows, label = (x) => x) {
    const el = $(`f-${id}`);
    const picked = el.value;
    el.replaceChildren(h('option', { value: '' }, all), ...rows.map((r) => h('option', { value: r.name }, `${label(r.name)} (${num(r.count)})`)));
    if (picked && !rows.some((r) => r.name === picked)) el.append(h('option', { value: picked }, label(picked)));
    el.value = picked;
  }

  async function load(skip = 0) {
    const v = VIEWS[view];
    const mine = ++run;
    const q = new URLSearchParams({ skip, limit: PAGE });
    for (const f of [...FILTERS, 'q']) { const x = $(`f-${f}`).value.trim(); if (x) q.set(f, x); }
    say($('error'), '');
    try {
      const out = await call(`${v.path}?${q}`);
      if (mine !== run) return; // 그사이 다른 것을 골랐다
      const c = out.counts || {};
      fillFilter('status', '모든 상태', c.status || [], (x) => STATUS[x] || x);
      if (view === 'reports') fillFilter('kind', '모든 종류', c.kind || [], (x) => KIND[x] || x);
      fillFilter('version', '모든 버전', c.version || []);
      fillFilter('where', '모든 화면', c.where || []);
      const rows = out[v.field].map(v.row);
      if (skip) $('list').append(...rows); else $('list').replaceChildren(...rows);
      $('count').textContent = out.total ? `${num(out.total)}${v.unit}` : c.all ? '고른 것에 맞는 기록이 없습니다.' : '아직 들어온 것이 없습니다.';
      const shown = skip + rows.length;
      $('more').hidden = shown >= out.total;
      $('more').onclick = () => load(shown);
    } catch (err) { if (mine === run) failed(err, $('error')); }
  }
  for (const f of FILTERS) $(`f-${f}`).addEventListener('change', () => load());
  let typing = 0;
  $('f-q').addEventListener('input', () => { clearTimeout(typing); typing = setTimeout(load, 300); });
  $('reload').addEventListener('click', () => load());

  const join = (...xs) => xs.filter(Boolean).join(' · ');
  const statePick = (now) => { const el = h('select', { 'aria-label': '상태' }, Object.entries(STATUS).map(([k, t]) => h('option', { value: k }, t))); el.value = now; return el; };
  const facts = (rows) => h('dl', {}, rows.filter(([, v]) => v).map(([k, v]) => [h('dt', {}, k), h('dd', {}, String(v))]));

  function reportRow(r) {
    const state = h('span', { class: `state ${Object.hasOwn(STATUS, r.status) ? r.status : ''}` }, STATUS[r.status] || r.status);
    const box = h('div', { class: 'inside' });
    const el = h('details', { class: 'item', 'data-id': r.id },
      h('summary', {}, h('span', { class: 'say' }, r.text), state,
        h('span', { class: 'meta' }, join(KIND[r.kind] || r.kind, r.info.where, r.info.version, when(r.at), r.photo && '사진', r.errors.length && `오류 ${r.errors.length}`, r.replies.length && `답장 ${r.replies.length}`))),
      box);
    el.addEventListener('toggle', () => { if (el.open && !box.childNodes.length) fill(); });

    function fill() {
      const info = r.info;
      const pick = statePick(r.status);
      const write = h('textarea', { maxlength: 2000, 'aria-label': '답장', placeholder: '보낸 사람에게 할 말 (비워 두면 상태만 바꿉니다)' });
      const error = h('p', { class: 'error', role: 'alert', hidden: true });
      const save = h('button', { class: 'primary', type: 'button', onclick: async () => {
        save.disabled = true;
        say(error, '');
        try {
          const out = await call(`/api/admin/feedback/${encodeURIComponent(r.id)}`, { method: 'POST', json: { status: pick.value, reply: write.value } });
          const next = reportRow(out.report);
          el.replaceWith(next);
          next.open = true;
        } catch (err) { save.disabled = false; failed(err, error); }
      } }, '저장');
      const drop = h('button', { class: 'link danger', type: 'button', onclick: async () => {
        if (!window.confirm('이 신고를 지울까요? 사진과 답장도 함께 지워지고 되돌릴 수 없습니다.')) return;
        try { await call(`/api/admin/feedback/${encodeURIComponent(r.id)}`, { method: 'DELETE' }); load(); } catch (err) { failed(err, error); }
      } }, '지우기');
      const photo = r.photo && h('div', {}, h('h3', {}, '사진'), h('button', { class: 'link', type: 'button', onclick: async (e) => {
        try {
          const url = URL.createObjectURL(await call(`/api/admin/feedback/${encodeURIComponent(r.id)}/photo`, { blob: true }));
          e.target.replaceWith(h('img', { src: url, alt: '보낸 화면 사진', onload: () => URL.revokeObjectURL(url) }));
        } catch (err) { failed(err, error); }
      } }, '사진 보기'));
      box.replaceChildren(
        h('div', {},
          r.replies.length > 0 && [h('h3', {}, '보낸 답장'), r.replies.map((x) => h('p', { class: 'reply' }, x.text, h('span', { class: 'meta' }, `\n${when(x.at)}`)))],
          h('h3', {}, '답장과 상태'), write, h('div', { class: 'acts' }, pick, save, drop), error,
          photo,
          r.errors.length > 0 && [h('h3', {}, '함께 온 오류 기록'), r.errors.map((x) => h('pre', {}, `${when(x.at)}  ${num(x.n)}번\n${x.message}`))]),
        facts([['보낸 사람', join(r.name, r.role === 'teacher' ? '선생님' : '학생')], ['화면', info.where], ['문제 번호', info.problemId], ['앱 버전', info.version], ['기기', info.device], ['화면 크기', info.size],
          ['쓴 때', when(r.writtenAt)], ['받은 때', when(r.at)]]));
    }
    return el;
  }

  function errorRow(g) {
    const box = h('div', { class: 'inside' });
    const el = h('details', { class: 'item code', 'data-id': g.key },
      h('summary', {}, h('span', { class: 'say' }, g.message),
        h('span', { class: 'state big' }, `${num(g.count)}번`, h('small', {}, `${num(g.people)}명`)),
        h('span', { class: 'meta' }, join(STATUS[g.status] || g.status, g.again && '고친 뒤 다시 남', g.wheres[0] && g.wheres[0].name, g.versions.slice(0, 3).map((x) => x.name).join(', '), `${when(g.first)}부터 ${when(g.last)}까지`))),
      box);
    el.addEventListener('toggle', () => { if (el.open && !box.childNodes.length) fill(); });

    function fill() {
      const pick = statePick(g.status);
      const error = h('p', { class: 'error', role: 'alert', hidden: true });
      const act = (method, json) => async () => {
        if (method === 'DELETE' && !window.confirm('이 오류 기록을 지울까요? 되돌릴 수 없습니다.')) return;
        try { await call(`/api/admin/feedback/errors/${encodeURIComponent(g.key)}`, { method, json: json && json() }); load(); } catch (err) { failed(err, error); }
      };
      const counts = (rows) => rows.map((x) => `${x.name} ${num(x.count)}번`).join(', ');
      box.replaceChildren(
        h('div', {}, h('h3', {}, '난 자리'), h('pre', {}, g.stack.join('\n') || '기록이 없습니다'),
          h('div', { class: 'acts' }, pick, h('button', { class: 'primary', type: 'button', onclick: act('POST', () => ({ status: pick.value })) }, '저장'),
            h('button', { class: 'link danger', type: 'button', onclick: act('DELETE') }, '지우기')), error),
        facts([['버전', counts(g.versions)], ['화면', counts(g.wheres)], ['마지막 기기', g.device]]));
    }
    return el;
  }

  if (auth.token && auth.key) enter(); else $('loginPane').hidden = false;
})();
