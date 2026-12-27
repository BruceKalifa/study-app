'use strict';
/**
 * 운영 화면 (/admin/business/) — 구독·초대권 숫자 보기, 설정 바꾸기, 준비 상태.
 * 서버 약속: docs/billing-api.md "관리자".
 *
 *  - 로그인 토큰과 관리자 키는 sessionStorage 에만 둔다. 주소에는 넣지 않는다.
 *  - 서버가 준 글자는 모두 글자로만 넣는다 (innerHTML 을 쓰지 않는다).
 *  - 설정은 바뀐 칸만 PUT 한다. 다른 창에서 먼저 바꾼 칸을 모르고 덮어쓰지 않는다.
 */
(() => {
  const TOKEN = 'solvit.business.token';
  const ADMIN = 'solvit.business.key';
  const NAME = 'solvit.business.name';
  const $ = (id) => document.getElementById(id);

  // ───────────────────────── 화면 조각 ─────────────────────────

  /** h('p', { class: 'soft' }, '글자', 다른요소) — 글자는 항상 글자로만 들어간다 */
  function build(node, attrs, kids) {
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v == null || v === false) continue;
      if (k.startsWith('on')) node.addEventListener(k.slice(2), v);
      else node.setAttribute(k, v === true ? '' : String(v));
    }
    for (const kid of kids.flat()) if (kid != null && kid !== false) node.append(kid);
    return node;
  }
  const h = (tag, attrs, ...kids) => build(document.createElement(tag), attrs, kids);
  const s = (tag, attrs, ...kids) => build(document.createElementNS('http://www.w3.org/2000/svg', tag), attrs, kids);

  function say(el, text) {
    el.textContent = text || '';
    el.hidden = !text;
  }

  // ───────────────────────── 날짜 (한국 시간) ─────────────────────────

  const seoul = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul', year: 'numeric', month: '2-digit', day: '2-digit' });
  const today = () => seoul.format(new Date(Date.now()));
  function addDays(ymd, days) {
    const [y, m, d] = ymd.split('-').map(Number);
    return new Date(Date.UTC(y, m - 1, d + days)).toISOString().slice(0, 10);
  }
  function addMonths(ym, n) {
    const [y, m] = ym.split('-').map(Number);
    return new Date(Date.UTC(y, m - 1 + n, 1)).toISOString().slice(0, 7);
  }
  const dateText = (ymd) => { const [y, m, d] = ymd.split('-').map(Number); return `${y}년 ${m}월 ${d}일`; };
  const monthText = (ym) => { const [y, m] = String(ym).split('-').map(Number); return `${y}년 ${m}월`; };

  // ───────────────────────── 서버 부르기 ─────────────────────────

  const store = {
    get: (k) => { try { return sessionStorage.getItem(k) || ''; } catch (_) { return ''; } },
    set: (k, v) => { try { if (v) sessionStorage.setItem(k, v); else sessionStorage.removeItem(k); } catch (_) { /* 저장을 막아 둔 브라우저 */ } },
  };
  const auth = { token: store.get(TOKEN), key: store.get(ADMIN) };

  class ApiError extends Error {
    constructor(message, status, data) { super(message); this.status = status; this.data = data || {}; }
  }

  async function api(path, { method = 'GET', json } = {}) {
    const headers = {};
    if (auth.token) headers.Authorization = `Bearer ${auth.token}`;
    // 관리자 키는 HTTP 머리글에 한글이 들어가면 fetch 가 던진다 → 틀린 키로 알린다
    if (auth.key) {
      if (/[^\x20-\x7e]/.test(auth.key)) throw new ApiError('관리자 키가 맞지 않습니다. 영문과 숫자만 들어갑니다.', 401);
      headers['X-Admin-Key'] = auth.key;
    }
    if (json !== undefined) headers['Content-Type'] = 'application/json';
    let res;
    try {
      res = await fetch(path, { method, headers, cache: 'no-store', body: json === undefined ? undefined : JSON.stringify(json) });
    } catch (_) {
      throw new ApiError('서버에 연결하지 못했습니다. 인터넷과 서버가 켜져 있는지 확인해 주세요.', 0);
    }
    let data = {};
    try { data = JSON.parse(await res.text()) || {}; } catch (_) { /* JSON 이 아닌 답 */ }
    if (!res.ok) {
      const fallback = { 401: '로그인이 끝났거나 관리자 키가 맞지 않습니다.', 403: '이 화면을 볼 권한이 없습니다.', 404: '서버에 아직 이 기능이 없습니다.' }[res.status];
      throw new ApiError(typeof data.error === 'string' && data.error ? data.error : fallback || `서버가 ${res.status} 로 답했습니다.`, res.status, data);
    }
    return data;
  }

  /** 권한 오류면 로그인으로 돌려보낸다. 쓰던 설정은 이 창에 남아 있어 다시 들어오면 이어진다. */
  function denied(err) {
    if (err.status !== 401 && err.status !== 403) return false;
    signOut(changes().length ? `${err.message} 고치던 설정은 다시 들어오면 그대로 있습니다.` : err.message);
    return true;
  }

  // ───────────────────────── 들어가기 ─────────────────────────

  function signOut(message) {
    auth.token = '';
    auth.key = '';
    for (const k of [TOKEN, ADMIN, NAME]) store.set(k, '');
    if ($('confirm').open) $('confirm').close();
    // 로그아웃한 뒤 숫자가 화면 뒤에 남지 않게 지운다
    metrics = null;
    metricsRun += 1;
    $('numbersBody').replaceChildren();
    $('statusBody').replaceChildren();
    $('appPane').hidden = true;
    $('loginPane').hidden = false;
    say($('loginError'), message);
  }

  $('loginForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    const loginId = $('loginId').value.trim();
    const password = $('password').value;
    const key = $('adminKey').value.trim();
    if (!loginId || !password || !key) { say($('loginError'), '아이디, 비밀번호, 관리자 키를 모두 넣어 주세요.'); return; }
    say($('loginError'), '');
    $('loginBtn').disabled = true;
    auth.token = '';
    auth.key = '';
    try {
      const out = await api('/api/auth/login', { method: 'POST', json: { loginId, password } });
      auth.token = String(out.token || '');
      if (!out.user || out.user.role !== 'teacher') throw new ApiError('선생님 계정으로 들어와 주세요.', 403);
      auth.key = key;
      const cfg = await api('/api/admin/billing/config'); // 키가 맞는지도 여기서 확인된다
      store.set(TOKEN, auth.token);
      store.set(ADMIN, auth.key);
      store.set(NAME, String(out.user.name || ''));
      $('password').value = '';
      $('adminKey').value = '';
      enter(cfg);
    } catch (err) {
      // 로그인은 됐는데 키가 틀렸으면, 쓰지 않을 로그인을 서버에 남기지 않는다
      if (auth.token) { auth.key = ''; api('/api/auth/logout', { method: 'POST' }).catch(() => {}); }
      auth.token = '';
      auth.key = '';
      say($('loginError'), err.message);
    } finally {
      $('loginBtn').disabled = false;
    }
  });

  $('logout').addEventListener('click', () => {
    if (changes().length && !window.confirm('저장하지 않은 설정이 있습니다. 버리고 로그아웃할까요?')) return;
    api('/api/auth/logout', { method: 'POST' }).catch(() => {});
    draft.clear();
    origin.clear();
    signOut('');
  });

  function enter(cfg) {
    $('loginPane').hidden = true;
    $('appPane').hidden = false;
    const name = store.get(NAME);
    $('whoName').textContent = name ? `${name} 선생님` : '';
    if (cfg) takeConfig(cfg);
    show(location.hash.slice(1));
  }

  const VIEWS = { numbers: () => loadMetrics(), settings: () => loadConfig(), status: () => loadStatus() };
  function show(view) {
    const v = Object.hasOwn(VIEWS, view) ? view : 'numbers';
    for (const name of Object.keys(VIEWS)) $(`view-${name}`).hidden = name !== v;
    document.querySelectorAll('.nav button').forEach((b) => {
      if (b.dataset.view === v) b.setAttribute('aria-current', 'page'); else b.removeAttribute('aria-current');
    });
    VIEWS[v]();
    renderSavebar();
  }
  document.querySelectorAll('.nav button').forEach((b) => b.addEventListener('click', () => {
    if (location.hash === `#${b.dataset.view}`) show(b.dataset.view); else location.hash = b.dataset.view;
  }));
  window.addEventListener('hashchange', () => { if (!$('appPane').hidden) { show(location.hash.slice(1)); window.scrollTo(0, 0); } });

  // ───────────────────────── 숫자 보기 ─────────────────────────

  const PLANS = [
    { id: 'single_monthly', name: '한 과목 · 월' },
    { id: 'all_monthly', name: '전 과목 · 월' },
    { id: 'all_semester', name: '전 과목 · 한 학기' },
  ];
  let month = '';
  let metrics = null;
  let metricsRun = 0;
  let asTable = false;

  const n0 = (v) => (Number.isFinite(v) ? v : 0);
  const count = (v) => n0(v).toLocaleString('ko-KR');
  /** 나눌 수가 0이면 null (화면에는 "-") */
  const ratio = (a, b) => (n0(b) > 0 ? n0(a) / b : null);
  const percent = (r) => (Number.isFinite(r) ? `${Number((r * 100).toFixed(1))}%` : '-');

  function fillMonths() {
    const now = today().slice(0, 7);
    if (!month) month = now;
    const list = Array.from({ length: 24 }, (_, i) => addMonths(now, -i));
    if (!list.includes(month)) list.push(month);
    $('monthPick').replaceChildren(...list.map((m) => h('option', { value: m }, monthText(m))));
    $('monthPick').value = month;
    $('monthNext').disabled = month >= now;
    $('monthPrev').disabled = month <= list[list.length - 1];
    $('monthNote').textContent = month === now ? '이번 달은 아직 끝나지 않아 숫자가 계속 바뀝니다. 시험 결제는 세지 않습니다.' : '시험 결제는 세지 않습니다.';
  }
  function pickMonth(m) { month = m; loadMetrics(); }
  $('monthPick').addEventListener('change', () => pickMonth($('monthPick').value));
  $('monthPrev').addEventListener('click', () => pickMonth(addMonths(month, -1)));
  $('monthNext').addEventListener('click', () => pickMonth(addMonths(month, 1)));

  async function loadMetrics() {
    fillMonths();
    const run = ++metricsRun;
    $('numbersBody').classList.add('is-loading');
    try {
      const data = await api(`/api/admin/billing/metrics?month=${encodeURIComponent(month)}`);
      if (run !== metricsRun) return; // 그사이 다른 달을 골랐다
      metrics = data;
      say($('numbersError'), '');
      renderMetrics();
    } catch (err) {
      if (run !== metricsRun || denied(err)) return;
      // 고른 달과 다른 달의 숫자가 남아 있으면 헷갈린다
      metrics = null;
      $('numbersBody').replaceChildren();
      say($('numbersError'), err.message);
    } finally {
      if (run === metricsRun) $('numbersBody').classList.remove('is-loading');
    }
  }

  /** 지난달들 + 고른 달, 오래된 달부터 최대 12달 */
  function trendRows(m) {
    const cur = {
      month,
      total: n0(m.subscribers?.total),
      churn: ratio(m.churn?.ended, m.churn?.activeAtStart),
      couponUseRate: ratio(m.coupons?.used, m.coupons?.issued),
      couponPaidRate: ratio(m.coupons?.paid, m.coupons?.used),
      inviteRate: ratio(m.invites?.used, m.invites?.sent),
      paidRate: ratio(m.passes?.paid, m.passes?.users),
    };
    const past = (Array.isArray(m.months) ? m.months : []).filter((r) => r && /^\d{4}-\d{2}$/.test(r.month) && r.month < month);
    return [...past, cur].sort((a, b) => (a.month < b.month ? -1 : 1)).slice(-12);
  }

  function renderMetrics() {
    const m = metrics;
    const sub = m.subscribers || {};
    const rows = trendRows(m);
    const prev = rows.find((r) => r.month === addMonths(month, -1));
    const most = Math.max(1, ...PLANS.map((p) => n0(sub[p.id])));

    let versus = '앞 달 기록이 없습니다';
    if (prev && Number.isFinite(prev.total)) {
      const d = n0(sub.total) - prev.total;
      versus = d === 0 ? `앞 달과 같습니다 (${count(prev.total)}명)` : `앞 달 ${count(prev.total)}명보다 ${count(Math.abs(d))}명 ${d > 0 ? '늘었습니다' : '줄었습니다'}`;
    }

    /** 비율 하나: 이름, 큰 숫자, 분모 가운데 분자, 뜻 한 줄 */
    const rate = (name, a, b, unit, what, extra) => h('div', { class: 'rate' },
      h('p', { class: 'name' }, name),
      h('p', { class: 'mid' }, percent(ratio(a, b))),
      h('p', { class: 'frac' }, `${count(b)}${unit} 가운데 ${count(a)}${unit}`),
      extra,
      h('p', { class: 'what' }, what));
    const before = (v) => h('p', { class: 'sub' }, `앞 달 ${percent(v)}`);

    const byPlan = PLANS.filter((p) => m.churn?.byPlan?.[p.id])
      .map((p) => `${p.name} ${count(m.churn.byPlan[p.id].ended)}/${count(m.churn.byPlan[p.id].activeAtStart)}명`).join(', ');

    $('numbersBody').replaceChildren(
      h('div', { class: 'lead' },
        h('div', {},
          h('p', { class: 'name' }, '구독자'),
          h('p', { class: 'big' }, count(sub.total), h('small', {}, '명')),
          h('p', { class: 'versus' }, versus)),
        h('div', {},
          h('ul', { class: 'plans' }, PLANS.map((p) => h('li', {},
            h('span', {}, p.name),
            h('span', { class: 'track', 'aria-hidden': 'true' }, planBar(n0(sub[p.id]) / most)),
            h('span', { class: 'n' }, `${count(sub[p.id])}명`)))),
          h('p', { class: 'fine' }, '요금제를 결제하고 이용 중인 사람입니다.'))),
      h('div', { class: 'rates' },
        h('section', { id: 'g-churn' }, h('h2', {}, '해지'),
          rate('해지율', m.churn?.ended, m.churn?.activeAtStart, '명',
            '1일 0시에 이용 중이던 월 구독자 가운데 그 달에 끊긴 사람입니다. 한 학기권은 자동 갱신이 없어 뺍니다.',
            [before(prev?.churn), byPlan ? h('p', { class: 'sub' }, byPlan) : null])),
        h('section', { id: 'g-coupons' }, h('h2', {}, '가입 쿠폰'),
          rate('받은 쿠폰 중 쓴 비율', m.coupons?.used, m.coupons?.issued, '장', '그 달에 받은 쿠폰 가운데 지금까지 쓴 것입니다.', before(prev?.couponUseRate)),
          rate('쓴 사람 중 결제한 비율', m.coupons?.paid, m.coupons?.used, '명', '그 달에 받은 쿠폰을 쓴 학생 가운데 지금까지 결제한 사람입니다.', before(prev?.couponPaidRate))),
        h('section', { id: 'g-invites' }, h('h2', {}, '친구 초대권'),
          rate('보낸 초대권 중 쓰인 비율', m.invites?.used, m.invites?.sent, '장', '그 달에 보낸 초대권 가운데 지금까지 친구가 쓴 것입니다.', before(prev?.inviteRate)),
          rate('쓴 친구 중 결제한 비율', m.passes?.paid, m.passes?.users, '명', '그 달에 초대권으로 무료 이용을 시작한 친구 가운데 지금까지 결제한 사람입니다.', before(prev?.paidRate)))),
      h('div', { class: 'trend-head' },
        h('h2', {}, '달마다 어떻게 변했나'),
        h('button', { class: 'link', type: 'button', id: 'asTable', onclick: () => { asTable = !asTable; renderMetrics(); $('asTable').focus(); } }, asTable ? '그래프로 보기' : '표로 보기')),
      asTable ? trendTable(rows) : h('div', { class: 'trends' }, TRENDS.map((t) => trendChart(t, rows))));
    drawCharts();
  }

  function planBar(share) {
    // 너비 100 기준. 0명이면 아무것도 그리지 않는다
    const svg = s('svg', { viewBox: '0 0 100 6', preserveAspectRatio: 'none' });
    if (share > 0) svg.append(s('rect', { class: 'bar', x: 0, y: 0, width: Math.max(1, share * 100), height: 6 }));
    return svg;
  }

  const TRENDS = [
    { key: 'total', name: '구독자', show: (v) => (Number.isFinite(v) ? `${count(v)}명` : '-'), tick: count },
    { key: 'churn', name: '해지율', show: percent, tick: percent },
    { key: 'couponUseRate', name: '쿠폰 중 쓴 비율', show: percent, tick: percent },
    { key: 'couponPaidRate', name: '쿠폰 쓴 사람 중 결제한 비율', show: percent, tick: percent },
    { key: 'inviteRate', name: '초대권 중 쓰인 비율', show: percent, tick: percent },
    { key: 'paidRate', name: '초대받은 친구 중 결제한 비율', show: percent, tick: percent },
  ];

  function trendTable(rows) {
    return h('table', {},
      h('thead', {}, h('tr', {}, h('th', { scope: 'col' }, '달'), ['구독자', '해지율', '쿠폰 사용', '쿠폰 결제', '초대 사용', '초대 결제'].map((t) => h('th', { scope: 'col' }, t)))),
      h('tbody', {}, rows.slice().reverse().map((r) => h('tr', { class: r.month === month ? 'now' : null },
        h('td', {}, monthText(r.month)), TRENDS.map((t) => h('td', {}, t.key === 'total' && Number.isFinite(r.total) ? count(r.total) : t.show(r[t.key])))))));
  }

  /** 눈금 꼭대기: 절반도 깔끔한 수 */
  function niceTop(max, isCount) {
    if (!(max > 0)) return isCount ? 4 : 0.1;
    if (isCount && max <= 4) return 4;
    const unit = 10 ** Math.floor(Math.log10(max));
    const top = [1, 2, 4, 6, 8, 10].map((k) => k * unit).find((v) => v >= max * 0.999);
    return isCount ? Math.ceil(top) : Math.min(1, top);
  }

  let charts = [];
  function trendChart(t, rows) {
    const fig = h('figure', { class: 'trend' }, h('figcaption', {}, t.name));
    if (!rows.some((r) => Number.isFinite(r[t.key]))) {
      fig.append(h('p', { class: 'none' }, '아직 기록이 없습니다'));
      return fig;
    }
    const last = rows[rows.length - 1];
    const svg = s('svg', { role: 'img', tabindex: 0, 'aria-label': `${t.name}, ${monthText(rows[0].month)}부터 ${monthText(last.month)}까지. 마지막 값 ${t.show(last[t.key])}. 좌우 화살표로 달마다 볼 수 있습니다.` });
    fig.append(svg);
    charts.push(() => drawTrend(fig, svg, t, rows));
    return fig;
  }

  function drawCharts() {
    const list = charts;
    charts = [];
    list.forEach((draw) => draw());
    redraw = list;
  }
  let redraw = [];
  let redrawTimer = 0;
  window.addEventListener('resize', () => { clearTimeout(redrawTimer); redrawTimer = setTimeout(() => redraw.forEach((draw) => draw()), 80); });

  function drawTrend(fig, svg, t, rows) {
    const W = svg.clientWidth;
    if (!W) return;
    const H = 170;
    const isCount = t.key === 'total';
    const top = niceTop(Math.max(...rows.map((r) => (Number.isFinite(r[t.key]) ? r[t.key] : 0))), isCount);
    const L = 44, R = 56, T = 14, B = 26;
    const x = (i) => (rows.length === 1 ? L + (W - L - R) / 2 : L + ((W - L - R) * i) / (rows.length - 1));
    const y = (v) => T + (H - T - B) * (1 - v / top);
    svg.setAttribute('viewBox', `0 0 ${W} ${H}`);
    svg.replaceChildren();
    fig.querySelector('.tip')?.remove();

    for (const v of [0, top / 2, top]) {
      svg.append(s('line', { class: v ? 'grid' : 'base', x1: L, x2: W - R, y1: y(v), y2: y(v) }),
        s('text', { class: 'tick', x: L - 8, y: y(v) + 4, 'text-anchor': 'end' }, t.tick(v)));
    }
    // 달 이름은 처음·가운데·끝만
    const marks = rows.length > 4 ? [0, Math.floor((rows.length - 1) / 2), rows.length - 1] : rows.map((_, i) => i);
    for (const i of marks) {
      const [yy, mm] = rows[i].month.split('-').map(Number);
      svg.append(s('text', { class: 'tick', x: x(i), y: H - 6, 'text-anchor': 'middle' }, i === 0 || mm === 1 ? `${String(yy).slice(2)}년 ${mm}월` : `${mm}월`));
    }
    // 기록이 없는 달에서는 선을 끊는다
    const runs = [];
    rows.forEach((r, i) => {
      if (!Number.isFinite(r[t.key])) return;
      if (i > 0 && Number.isFinite(rows[i - 1][t.key])) runs[runs.length - 1].push(i); else runs.push([i]);
    });
    for (const run of runs) {
      if (run.length > 1) svg.append(s('polyline', { class: 'series', points: run.map((i) => `${x(i)},${y(rows[i][t.key])}`).join(' ') }));
      else svg.append(s('circle', { class: 'dot', cx: x(run[0]), cy: y(rows[run[0]][t.key]), r: 5 }));
    }
    const end = rows.length - 1;
    if (Number.isFinite(rows[end][t.key])) {
      svg.append(s('circle', { class: 'dot', cx: x(end), cy: y(rows[end][t.key]), r: 5 }),
        s('text', { class: 'end', x: x(end) + 10, y: y(rows[end][t.key]) + 4 }, t.show(rows[end][t.key])));
    }

    // 가리키면 그 달의 값
    const cross = s('line', { class: 'cross', y1: T, y2: H - B, visibility: 'hidden' });
    const spot = s('circle', { class: 'dot', r: 5, visibility: 'hidden' });
    const tip = h('div', { class: 'tip', hidden: true });
    svg.append(cross, spot);
    fig.append(tip);
    let at = end;
    const point = (i) => {
      at = Math.max(0, Math.min(end, i));
      const v = rows[at][t.key];
      cross.setAttribute('x1', x(at)); cross.setAttribute('x2', x(at)); cross.setAttribute('visibility', 'visible');
      if (Number.isFinite(v)) { spot.setAttribute('cx', x(at)); spot.setAttribute('cy', y(v)); }
      spot.setAttribute('visibility', Number.isFinite(v) ? 'visible' : 'hidden');
      tip.replaceChildren(h('b', {}, t.show(v)), monthText(rows[at].month));
      tip.hidden = false;
      const w = tip.offsetWidth;
      tip.style.left = `${Math.max(0, Math.min(W - w, x(at) - w / 2))}px`;
      tip.style.top = `${svg.getBoundingClientRect().top - fig.getBoundingClientRect().top - tip.offsetHeight + 10}px`;
    };
    const leave = () => { cross.setAttribute('visibility', 'hidden'); spot.setAttribute('visibility', 'hidden'); tip.hidden = true; };
    const near = (e) => {
      const px = e.clientX - svg.getBoundingClientRect().left;
      point(rows.length === 1 ? 0 : Math.round(((px - L) / (W - L - R)) * end));
    };
    svg.onpointermove = near;
    svg.onpointerdown = near;
    svg.onpointerleave = leave;
    svg.onfocus = () => point(at);
    svg.onblur = leave;
    svg.onkeydown = (e) => {
      const d = { ArrowLeft: -1, ArrowRight: 1 }[e.key];
      if (d) { e.preventDefault(); point(at + d); }
    };
  }

  // ───────────────────────── 설정: 칸 목록 ─────────────────────────

  /** 종류: bool 켜고 끄기 · int 0 이상 정수 · date 날짜(비면 null) · price 원(비면 null) · text · url · long 여러 줄 */
  const F = {};
  const field = (path, type, label, hint, unit) => { F[path] = { path, type, label, hint, unit }; return path; };

  const SECTIONS = [
    { title: '가입 쿠폰', about: '학생마다 평생 한 장입니다. 새로 가입한 학생과 이미 가입한 학생이 모두 받고, ‘쿠폰 쓰기’를 누른 때부터 전 과목을 무료로 씁니다. 끝나도 결제되지 않습니다.', note: 'couponNote',
      fields: [
        field('signupCoupon.enabled', 'bool', '가입 쿠폰 주기'),
        field('signupCoupon.months', 'int', '쿠폰 무료 이용', '쿠폰을 쓴 때부터 셉니다. 바꾸면 새로 받는 쿠폰부터 적용됩니다.', '개월'),
        [field('signupCoupon.from', 'date', '쿠폰을 받을 수 있는 첫날', '비워 두면 바로 받습니다.'),
          field('signupCoupon.to', 'date', '쿠폰을 받을 수 있는 마지막 날', '비워 두면 계속 받습니다.')],
        field('signupCoupon.useBy', 'date', '쿠폰을 쓸 수 있는 마지막 날', '이미 받은 쿠폰에도 적용됩니다. 비워 두면 언제든 쓸 수 있습니다.'),
        field('signupCoupon.requirePhone', 'bool', '쿠폰에 휴대폰 인증 필요', '번호 하나에 한 번만 쓸 수 있게 합니다. 문자 업체가 연결된 뒤에 켜세요.'),
      ] },
    { title: '전체 무료로 열기', about: '급할 때 쓰는 스위치입니다. 켜면 쿠폰이 없어도 로그인한 모든 학생이 전 과목을 씁니다. 그동안 새 결제, 쿠폰, 초대권 사용은 받지 않습니다.',
      fields: [
        field('freeForAll.enabled', 'bool', '모두에게 무료'),
        field('freeForAll.until', 'date', '무료가 끝나는 날', '이 날 밤 12시까지 무료입니다. 비워 두면 끝나는 날 없이 계속 무료입니다.'),
      ] },
    { title: '친구 초대권', about: '한 과목 구독자에게는 초대권이 나가지 않습니다.',
      fields: [
        field('invite.enabled', 'bool', '초대권 보내기'),
        [field('invite.ticketsPerMonthlyPayment', 'int', '전 과목 월 결제 때마다', '', '장'),
          field('invite.ticketsPerSemesterPurchase', 'int', '한 학기권을 살 때', '', '장')],
        [field('invite.passMonths', 'int', '친구의 무료 이용', '과목 하나만 고릅니다.', '개월'),
          field('invite.rewardMonths', 'int', '초대한 사람의 보상', '친구가 결제하면 이만큼 늘어납니다.', '개월')],
      ] },
    { title: '초대권을 보낼 수 있는 기간', about: '개강일부터 시험 몇 주 전까지입니다. 날짜가 비어 있으면 보낼 수 없습니다.', note: 'window',
      fields: [
        [field('invite.semesterStart', 'date', '개강일'), field('invite.examDate', 'date', '시험일')],
        field('invite.stopWeeksBefore', 'int', '시험 몇 주 전까지', '', '주 전'),
      ] },
    { title: '공유 글', about: '학생이 카카오톡 등으로 초대 링크를 보낼 때 함께 가는 글입니다.',
      fields: [field('invite.shareText', 'long', '함께 보낼 글')] },
    { title: '상품과 참고 가격', about: '상품 id는 구글과 애플에 등록한 것과 똑같아야 합니다. 비워 두면 그 스토어에서는 팔지 않습니다. 가격은 여기서만 보는 메모이고, 학생에게는 스토어에 등록한 가격이 보입니다.',
      plans: PLANS.map((p) => ({ name: p.name, fields: [
        field(`products.${p.id}.googleProductId`, 'text', '구글 상품 id'),
        field(`products.${p.id}.googleBasePlanId`, 'text', '구글 기본 요금제 id', p.id === 'all_semester' ? '한 번 결제 상품이라 보통 비워 둡니다.' : ''),
        field(`products.${p.id}.appleProductId`, 'text', '애플 상품 id'),
        field(`products.${p.id}.refPrice`, 'price', '참고 가격', '', '원'),
      ].map((path) => { F[path].plan = p.name; return path; }) })) },
    { title: '이용 기간',
      fields: [[
        field('semesterMonths', 'int', '한 학기권 이용 기간', '', '개월'),
        field('offlineGraceDays', 'int', '인터넷 없이 볼 수 있는 기간', '마지막으로 인터넷에 연결된 뒤부터 셉니다.', '일'),
      ]] },
    { title: '링크 주소', about: '초대 링크와 앱 받기 단추에 쓰입니다.',
      fields: [
        field('links.publicBase', 'url', '초대 링크의 앞 주소', '예: https://example.com'),
        field('links.androidApp', 'url', '안드로이드 앱 받는 주소'),
        field('links.iosApp', 'url', '아이폰·아이패드 앱 받는 주소'),
      ] },
  ];

  const EMPTY = { bool: false, int: null, date: null, price: null, text: '', url: '', long: '' };
  const read = (obj, path) => {
    const v = path.split('.').reduce((o, k) => (o && typeof o === 'object' ? o[k] : undefined), obj);
    return v === undefined || v === null ? EMPTY[F[path].type] : v;
  };
  function write(obj, path, value) {
    const keys = path.split('.');
    const leaf = keys.pop();
    let o = obj;
    for (const k of keys) { if (!o[k] || typeof o[k] !== 'object') o[k] = {}; o = o[k]; }
    o[leaf] = value;
  }
  function valueText(path, v) {
    const f = F[path];
    if (f.type === 'bool') return v ? '켜짐' : '꺼짐';
    if (v === null || v === '') return ({ 'freeForAll.until': '끝나는 날 없음', 'signupCoupon.from': '제한 없음', 'signupCoupon.to': '제한 없음', 'signupCoupon.useBy': '제한 없음' })[path] || '비어 있음';
    if (f.type === 'date') return /^\d{4}-\d{2}-\d{2}$/.test(v) ? dateText(v) : String(v);
    if (f.type === 'int' || f.type === 'price') return `${count(v)}${f.unit}`;
    return String(v);
  }
  const labelOf = (path) => (F[path].plan ? `${F[path].plan} · ${F[path].label}` : F[path].label);

  // ───────────────────────── 설정: 상태 ─────────────────────────

  let base = null; // 서버에 저장된 설정 (마지막으로 읽은 것)
  let updatedAt; // 이 설정이 저장된 때. PUT 에 그대로 돌려보내 그사이 바뀌었는지 서버가 견준다
  /** 고친 칸만: path → { value, error } */
  const draft = new Map();
  /** 고치기 시작했을 때 서버 값: 그 뒤 다른 창에서 바뀌었는지 알아낸다 */
  const origin = new Map();
  const controls = new Map(); // path → { row, input, msg, was }

  const current = (path) => (draft.has(path) ? draft.get(path).value : read(base, path));
  const changes = () => [...draft.keys()];

  async function loadConfig() {
    try {
      takeConfig(await api('/api/admin/billing/config'));
      say($('settingsError'), '');
    } catch (err) {
      if (!denied(err)) say($('settingsError'), err.message);
    }
  }

  function takeConfig(out) {
    base = out.config && typeof out.config === 'object' ? out.config : {};
    updatedAt = out.updatedAt;
    if (!controls.size) renderForm();
    for (const path of Object.keys(F)) {
      const d = draft.get(path);
      if (d && !d.error && d.value === read(base, path)) { draft.delete(path); origin.delete(path); }
      if (!draft.has(path)) putControl(path, read(base, path));
      paint(path);
    }
    $('updatedAt').textContent = Number(updatedAt) > 0
      ? `마지막으로 바뀐 때: ${new Intl.DateTimeFormat('ko-KR', { timeZone: 'Asia/Seoul', dateStyle: 'long', timeStyle: 'short' }).format(new Date(updatedAt))}` : '';
    renderNotes();
    renderSavebar();
  }

  // ───────────────────────── 설정: 그리기 ─────────────────────────

  function renderForm() {
    const list = (items) => items.map((it) => (Array.isArray(it) ? h('div', { class: 'pair' }, it.map(control)) : control(it)));
    $('settingsForm').replaceChildren(...SECTIONS.map((sec) => h('section', { class: 'set' },
      h('header', {}, h('h2', {}, sec.title), sec.about ? h('p', { class: 'fine' }, sec.about) : null),
      h('div', { class: 'fields' },
        sec.fields ? list(sec.fields) : null,
        sec.note ? h('div', { class: 'window', id: sec.note, 'aria-live': 'polite' }) : null,
        (sec.plans || []).map((p) => h('div', { class: 'plan' }, h('h3', {}, p.name), h('div', { class: 'pair two' }, p.fields.map(control))))))));
  }

  function control(path) {
    const f = F[path];
    const id = `f-${path.replace(/\./g, '-')}`;
    const common = { id, name: path, 'aria-describedby': `${id}-note`, oninput: () => edited(path) };
    const was = h('p', { class: 'was', hidden: true });
    const msg = h('p', { class: 'error', role: 'alert', hidden: true });
    const note = h('div', { id: `${id}-note` }, f.hint ? h('p', { class: 'hint' }, f.hint) : null, was, msg);
    let input;
    let row;
    if (f.type === 'bool') {
      input = h('input', { type: 'checkbox', ...common });
      row = h('div', { class: 'field' }, h('label', { class: 'toggle', for: id }, input, h('span', {}, f.label), h('span', { class: 'state' })), note);
    } else {
      if (f.type === 'long') input = h('textarea', { rows: 4, ...common });
      else if (f.type === 'date') input = h('input', { type: 'date', max: '2099-12-31', ...common });
      else if (f.unit) input = h('input', { type: 'text', inputmode: 'numeric', autocomplete: 'off', ...common });
      else input = h('input', { type: 'text', inputmode: f.type === 'url' ? 'url' : null, autocomplete: 'off', autocapitalize: 'off', spellcheck: 'false', ...common });
      row = h('div', { class: 'field' }, h('label', { for: id }, f.label), f.unit ? h('div', { class: 'unit' }, input, h('span', {}, f.unit)) : input, note);
    }
    controls.set(path, { row, input, msg, was });
    return row;
  }

  function putControl(path, v) {
    const { input } = controls.get(path);
    if (F[path].type === 'bool') input.checked = v === true;
    else input.value = v === null ? '' : String(v);
  }

  /** 칸의 글자 → 저장할 값. 잘못 넣었으면 error */
  function parse(path) {
    const f = F[path];
    const { input } = controls.get(path);
    if (f.type === 'bool') return { value: input.checked };
    const raw = f.type === 'long' ? input.value.trimEnd() : input.value.trim();
    if (f.type === 'date') {
      // 날짜를 넣다 만 칸은 브라우저가 빈 값으로 준다. "비움"(= 끝나는 날 없음)으로 저장되면 안 된다
      if (input.validity.badInput) return { value: null, error: '날짜를 끝까지 넣어 주세요.' };
      if (raw && !/^20\d{2}-\d{2}-\d{2}$/.test(raw)) return { value: raw, error: '연도를 다시 확인해 주세요.' };
      return { value: raw || null };
    }
    if (f.type === 'int' || f.type === 'price') {
      const digits = raw.replace(/,/g, '');
      if (!digits && f.type === 'price') return { value: null };
      if (!/^\d{1,9}$/.test(digits)) return { value: raw, error: '0 이상의 숫자만 넣어 주세요.' };
      return { value: Number(digits) };
    }
    if (f.type === 'url' && raw && !/^https:\/\/[^\s]+$/i.test(raw)) return { value: raw, error: 'https:// 로 시작하는 주소를 넣어 주세요.' };
    return { value: raw };
  }

  function edited(path) {
    if (!base) return;
    const d = parse(path);
    if (!origin.has(path)) origin.set(path, read(base, path));
    if (!d.error && d.value === read(base, path)) { draft.delete(path); origin.delete(path); } else draft.set(path, d);
    say($('settingsDone'), '');
    paint(path);
    renderNotes();
    renderSavebar();
  }

  function paint(path, serverMessage) {
    const { row, input, msg, was } = controls.get(path);
    const d = draft.get(path);
    const error = serverMessage || d?.error || '';
    row.classList.toggle('changed', !!d && !error);
    row.classList.toggle('bad', !!error);
    if (error) input.setAttribute('aria-invalid', 'true'); else input.removeAttribute('aria-invalid');
    say(msg, error);
    say(was, d ? `지금 저장된 값: ${valueText(path, read(base, path)).slice(0, 80)}` : '');
    const state = row.querySelector('.state');
    if (state) state.textContent = input.checked ? '켜짐' : '꺼짐';
  }

  function windowOf(get) {
    const start = get('invite.semesterStart');
    const exam = get('invite.examDate');
    const weeks = get('invite.stopWeeksBefore');
    if (!start || !exam || !Number.isInteger(weeks)) return null;
    const to = addDays(exam, -7 * weeks);
    return { from: start, to, empty: to < start };
  }
  const sendable = (get) => { const w = windowOf(get); const t = today(); return get('invite.enabled') === true && !!w && !w.empty && w.from <= t && t <= w.to; };
  const isFree = (get) => get('freeForAll.enabled') === true && (!get('freeForAll.until') || get('freeForAll.until') >= today());

  /** 오늘 쿠폰을 받을 수 있는가 */
  const couponOpen = (get) => { const t = today(); const c = (k) => get(`signupCoupon.${k}`); return c('enabled') === true && (!c('from') || c('from') <= t) && (!c('to') || t <= c('to')) && (!c('useBy') || t <= c('useBy')); };

  function renderNotes() { renderCoupon(); renderWindow(); }

  function renderCoupon() {
    const el = $('couponNote');
    if (!el) return;
    const c = (k) => current(`signupCoupon.${k}`);
    const t = today();
    const bad = ['months', 'from', 'to', 'useBy'].some((k) => draft.get(`signupCoupon.${k}`)?.error);
    let title;
    let note = '';
    if (bad) { title = '칸을 확인해 주세요'; note = '위 칸을 고치면 다시 알려 드립니다.'; }
    else if (!c('enabled')) { title = '지금은 쿠폰을 주지 않습니다'; note = c('useBy') && c('useBy') < t ? '이미 받은 쿠폰도 쓸 수 있는 날이 지났습니다.' : '이미 받은 쿠폰은 그대로 쓸 수 있습니다.'; }
    else if (c('from') && c('to') && c('to') < c('from')) { title = '받을 수 있는 날이 없습니다'; note = '마지막 날이 첫날보다 앞섭니다.'; }
    else if (c('from') && c('useBy') && c('useBy') < c('from')) { title = '쓸 수 있는 날이 없습니다'; note = '쓸 수 있는 마지막 날이 받는 첫날보다 앞섭니다.'; }
    else if (c('useBy') && c('useBy') < t) { title = '쿠폰을 쓸 수 있는 날이 지났습니다'; note = `마지막 날: ${dateText(c('useBy'))}`; }
    else if (c('to') && c('to') < t) { title = '쿠폰을 받을 수 있는 기간이 끝났습니다'; note = `마지막 날: ${dateText(c('to'))}. 이미 받은 쿠폰은 그대로 쓸 수 있습니다.`; }
    else {
      title = c('from') && c('from') > t ? `${dateText(c('from'))}부터 ${c('months')}개월 무료 쿠폰을 줍니다` : `지금 가입하면 ${c('months')}개월 무료 쿠폰을 받습니다`;
      note = [c('to') ? `${dateText(c('to'))}까지 받을 수 있습니다.` : '받는 기간에 끝이 없습니다.', c('useBy') ? `${dateText(c('useBy'))}까지 써야 합니다.` : ''].filter(Boolean).join(' ');
      if (isFree(current)) note += ' 전체 무료로 열려 있는 동안은 쿠폰을 쓸 수 없습니다.';
    }
    el.replaceChildren(h('strong', {}, title), h('span', {}, note));
  }

  function renderWindow() {
    const el = $('window');
    if (!el) return;
    const bad = ['invite.semesterStart', 'invite.examDate', 'invite.stopWeeksBefore'].some((p) => draft.get(p)?.error);
    const w = bad ? null : windowOf(current);
    const t = today();
    let title = '아직 정해지지 않았습니다';
    let note = '개강일과 시험일을 모두 넣으면 여기에 기간이 나옵니다. 그 전에는 학생이 초대권을 보낼 수 없습니다.';
    if (bad) { title = '날짜를 확인해 주세요'; note = '위 칸을 고치면 기간을 다시 계산합니다.'; }
    else if (w && w.empty) { title = '보낼 수 있는 날이 없습니다'; note = `마지막 날이 ${dateText(w.to)}로 계산되어 개강일보다 앞섭니다.`; }
    else if (w) {
      const days = Math.round((Date.parse(w.to) - Date.parse(w.from)) / 864e5) + 1;
      title = `${dateText(w.from)}부터 ${dateText(w.to)}까지`;
      const when = t < w.from ? '아직 시작 전입니다.' : t > w.to ? '이미 끝난 기간입니다.' : '오늘은 보낼 수 있는 날입니다.';
      note = `${days}일 동안입니다. ${current('invite.enabled') ? when : '다만 초대권 보내기가 꺼져 있습니다.'}`;
      if (current('invite.enabled') && isFree(current) && (!current('freeForAll.until') || current('freeForAll.until') >= w.to)) note += ' 전체 무료로 열려 있는 동안은 친구가 초대권을 쓸 수 없습니다.';
    }
    el.replaceChildren(h('strong', {}, title), h('span', {}, note));
  }

  function renderSavebar() {
    const n = changes().length;
    $('savebar').hidden = !n || $('view-settings').hidden;
    $('saveCount').textContent = `바뀐 칸 ${n}개`;
  }

  $('settingsForm').addEventListener('submit', (e) => { e.preventDefault(); if (changes().length) review(); });
  $('revert').addEventListener('click', () => {
    draft.clear();
    origin.clear();
    say($('settingsError'), '');
    takeConfig({ config: base, updatedAt });
  });
  window.addEventListener('beforeunload', (e) => { if (changes().length) e.preventDefault(); });

  // ───────────────────────── 설정: 확인하고 저장 ─────────────────────────

  /** 저장하면 학생에게 바로 생기는 일 */
  function impacts(smsReady) {
    const was = (p) => read(base, p);
    const out = [];
    const freeBefore = isFree(was);
    const freeAfter = isFree(current);
    const u0 = was('freeForAll.until');
    const u1 = current('freeForAll.until');
    if (freeBefore && !freeAfter) out.push('저장하는 즉시 전체 무료가 끝납니다. 구독이나 쿠폰이 없는 학생은 교재가 바로 잠깁니다.');
    else if (!freeBefore && freeAfter) out.push('저장하는 즉시 모든 학생에게 전 과목이 열립니다. 그동안 새 결제, 쿠폰, 초대권 사용은 받지 않습니다.');
    else if (freeAfter && u1 && (!u0 || u1 < u0)) {
      out.push(`${u0 ? '전체 무료가 끝나는 날이 앞당겨집니다' : '전체 무료에 끝나는 날이 생깁니다'}. ${dateText(addDays(u1, 1))}부터 구독이나 쿠폰이 없는 학생은 교재가 잠깁니다.`);
    }

    // 이미 받은 쿠폰은 개월 수가 그대로이고, 쓸 수 있는 마지막 날은 지금 설정을 따른다. 끄면 새로 주는 것만 멈춘다
    const cBy = 'signupCoupon.useBy';
    const past = (d) => !!d && d < today();
    if (!couponOpen(was) && couponOpen(current)) out.push('저장하는 즉시 이미 가입한 학생까지 모두 무료 쿠폰을 받습니다.');
    else if (couponOpen(was) && !couponOpen(current)) out.push(`저장하는 즉시 쿠폰을 새로 주지 않습니다.${past(current(cBy)) ? '' : ' 이미 받은 쿠폰은 그대로 쓸 수 있습니다.'}`);
    if (past(was(cBy)) && !past(current(cBy))) out.push('쓸 수 있는 날이 지났던 쿠폰을 저장하는 즉시 다시 쓸 수 있습니다.');
    else if (!past(was(cBy)) && current(cBy) && (!was(cBy) || current(cBy) < was(cBy))) {
      out.push(past(current(cBy)) ? '받아 두고 아직 쓰지 않은 쿠폰을 저장하는 즉시 쓸 수 없게 됩니다.' : `받아 두고 아직 쓰지 않은 쿠폰은 ${dateText(addDays(current(cBy), 1))}부터 쓸 수 없습니다.`);
    }
    if (current('signupCoupon.requirePhone') && !was('signupCoupon.requirePhone')) {
      out.push(smsReady ? '이제 휴대폰 번호를 인증해야 쿠폰을 쓸 수 있습니다.' : '문자 업체가 아직 연결되지 않아 번호를 인증할 수 없습니다. 이대로 저장하면 아무도 쿠폰을 쓸 수 없습니다.');
    }

    const sendBefore = sendable(was);
    const sendAfter = sendable(current);
    const w0 = windowOf(was);
    const w1 = windowOf(current);
    if (sendBefore && !sendAfter) out.push('지금 열려 있는 초대권 보내기가 바로 닫힙니다.');
    else if (!sendBefore && sendAfter) out.push('저장하는 즉시 학생이 초대권을 보낼 수 있습니다.');
    if (w0 && !w0.empty && w0.to >= today() && (!w1 || w1.to < w0.to)) {
      out.push(`${w1 && !w1.empty ? `초대권을 보낼 수 있는 마지막 날이 ${dateText(w1.to)}로 앞당겨집니다.` : '초대권을 보낼 수 있는 기간이 없어집니다.'} 이미 보낸 링크의 사용 기한도 함께 바뀝니다.`);
    }

    for (const p of PLANS) {
      for (const [key, shop] of [['googleProductId', '구글'], ['appleProductId', '애플']]) {
        const path = `products.${p.id}.${key}`;
        if (!was(path) || was(path) === current(path)) continue;
        out.push(current(path) ? `${shop}에서 파는 ‘${p.name}’ 상품이 바뀝니다. 스토어에 등록한 id와 다르면 학생이 결제할 수 없습니다.` : `${shop}에서 ‘${p.name}’을 더는 살 수 없습니다.`);
      }
    }
    return out;
  }

  async function review() {
    const wrong = changes().find((p) => draft.get(p).error);
    if (wrong) { controls.get(wrong).input.focus(); return; }
    $('review').disabled = true;
    try {
      // 확인 화면에는 "지금" 서버 값을 보여 준다 — 그사이 다른 창에서 바꿨을 수 있다
      takeConfig(await api('/api/admin/billing/config'));
      say($('settingsError'), '');
    } catch (err) {
      if (!denied(err)) { say($('settingsError'), err.message); $('settingsError').scrollIntoView({ block: 'center' }); }
      return;
    } finally {
      $('review').disabled = false;
    }
    await showReview('', []);
  }

  /** 확인 화면을 지금 서버 값 기준으로 그린다. others: 다른 곳에서 바꾼, 내가 고치지 않은 칸 */
  async function showReview(notice, others) {
    if (!changes().length) {
      if ($('confirm').open) $('confirm').close();
      say($('settingsDone'), '다른 창에서 이미 같은 내용으로 바뀌어 있어 저장할 것이 없습니다.');
      window.scrollTo(0, 0);
      return;
    }
    // 휴대폰 인증을 켜려면 문자 업체가 연결돼 있어야 한다. 확인이 안 되면 연결되지 않은 것으로 본다
    let smsReady = false;
    if (current('signupCoupon.requirePhone')) {
      try { smsReady = (await api('/api/admin/billing/status')).sms?.ready === true; } catch (err) { if (denied(err)) return; }
    }

    const items = Object.keys(F).filter((p) => draft.has(p)).map((p) => {
      const clash = origin.get(p) !== read(base, p);
      return h('li', { 'data-path': p },
        h('p', { class: 'what' }, labelOf(p)),
        h('p', { class: 'to' }, h('s', {}, valueText(p, read(base, p))), '→', h('b', {}, valueText(p, current(p)))),
        p === 'signupCoupon.months' ? h('p', { class: 'fine' }, '새로 받는 쿠폰부터 적용됩니다. 이미 받은 쿠폰의 개월 수는 그대로입니다.') : null,
        clash ? h('p', { class: 'clash' }, `고치는 사이 다른 곳에서 먼저 바뀐 칸입니다 (처음 값: ${valueText(p, origin.get(p))}). 저장하면 그 값을 덮어씁니다.`) : null);
    });
    const hits = impacts(smsReady);
    const agree = h('input', { type: 'checkbox', id: 'agree', onchange: () => { $('confirmSave').disabled = !agree.checked; } });
    $('confirmBody').replaceChildren(
      notice ? h('p', { class: 'error', id: 'conflictNote', role: 'alert' }, notice) : '',
      h('ul', { class: 'diff' }, items),
      others.length ? h('p', { class: 'fine', id: 'others' }, `다른 곳에서 바뀐 칸 (그대로 둡니다): ${others.map((p) => `${labelOf(p)} ${valueText(p, read(base, p))}`).join(', ')}`) : '',
      hits.length ? h('div', { class: 'impact' },
        h('h3', {}, '학생에게 바로 영향이 있습니다'),
        h('ul', {}, hits.map((t) => h('li', {}, t))),
        h('label', {}, agree, '위 내용을 읽었고, 이대로 바꾸겠습니다.')) : '');
    $('confirmSave').disabled = hits.length > 0;
    say($('confirmError'), '');
    if (!$('confirm').open) $('confirm').showModal();
    $('confirm').scrollTop = 0;
  }

  /** 저장하는 사이 다른 곳에서 설정이 바뀌었다 (409). 덮어쓰지 않고 새 값으로 다시 확인받는다 */
  async function conflicted(data) {
    const old = base;
    takeConfig(data.config ? data : await api('/api/admin/billing/config'));
    const others = Object.keys(F).filter((p) => !draft.has(p) && read(old, p) !== read(base, p));
    await showReview('저장하지 않았습니다. 그사이 다른 곳에서 설정이 바뀌었습니다. 새 값으로 다시 확인해 주세요.', others);
  }
  $('review').addEventListener('click', review);
  $('confirmCancel').addEventListener('click', () => $('confirm').close());

  /** 서버가 알려 준 칸 이름 → 우리 칸 (앞부분을 빼고 보내도 찾는다) */
  function findField(name) {
    if (typeof name !== 'string' || !name) return null;
    if (Object.hasOwn(F, name)) return name;
    const tail = Object.keys(F).filter((p) => p.endsWith(`.${name}`));
    if (tail.length === 1) return tail[0];
    return tail.find((p) => draft.has(p)) || null;
  }

  $('confirmSave').addEventListener('click', async () => {
    const paths = changes();
    const body = { updatedAt };
    for (const p of paths) write(body, p, current(p));
    $('confirmSave').disabled = true;
    $('confirmCancel').disabled = true;
    try {
      let out = await api('/api/admin/billing/config', { method: 'PUT', json: body });
      draft.clear();
      origin.clear();
      $('confirm').close();
      say($('settingsError'), '');
      say($('settingsDone'), `저장했습니다. ${paths.length}개 칸이 바로 적용됐습니다.`);
      if (!out.config) out = await api('/api/admin/billing/config');
      takeConfig(out);
      window.scrollTo(0, 0);
    } catch (err) {
      if (denied(err)) return;
      if (err.status === 409) {
        try { await conflicted(err.data); } catch (again) { if (!denied(again)) { say($('confirmError'), again.message); $('confirmSave').disabled = false; } }
        return;
      }
      const path = findField(err.data?.field);
      if (path) {
        $('confirm').close();
        paint(path, err.message);
        controls.get(path).input.focus();
        controls.get(path).row.scrollIntoView({ block: 'center' });
      } else if ($('confirm').open) {
        say($('confirmError'), err.message);
        $('confirmSave').disabled = false;
      } else {
        say($('settingsError'), err.message);
      }
    } finally {
      $('confirmCancel').disabled = false;
    }
  });

  // ───────────────────────── 준비 상태 ─────────────────────────

  const SERVICES = [
    { id: 'google', name: '구글 결제', off: '안드로이드 앱에서 결제할 수 없습니다.' },
    { id: 'apple', name: '애플 결제', off: '아이폰·아이패드 앱에서 결제할 수 없습니다.' },
    { id: 'sms', name: '휴대폰 문자 인증', off: '번호를 확인할 수 없어 친구가 초대권을 쓸 수 없습니다. 가입 쿠폰에 휴대폰 인증을 켰다면 쿠폰도 쓸 수 없습니다.' },
  ];
  async function loadStatus() {
    $('statusReload').disabled = true;
    try {
      const out = await api('/api/admin/billing/status');
      say($('statusError'), '');
      const warnings = Array.isArray(out.warnings) ? out.warnings : [];
      const warned = warnings.length ? [h('div', { class: 'ready' },
        h('h2', {}, '확인이 필요한 설정'),
        h('ul', {}, warnings.map((t) => h('li', {}, String(t)))))] : [];
      $('statusBody').replaceChildren(...warned, ...SERVICES.map((sv) => {
        const st = out[sv.id] || {};
        const on = st.ready === true;
        const missing = Array.isArray(st.missing) ? st.missing : [];
        return h('div', { class: 'ready' },
          h('h2', {}, sv.name),
          h('div', {},
            h('p', { class: `state ${on ? 'on' : 'off'}` }, on ? '연결됨' : '아직 연결되지 않음'),
            on ? null : h('p', { class: 'soft' }, sv.off),
            !on && missing.length ? h('p', { class: 'soft' }, '아직 없는 것') : null,
            !on && missing.length ? h('ul', {}, missing.map((t) => h('li', {}, String(t)))) : null));
      }));
    } catch (err) {
      if (denied(err)) return;
      $('statusBody').replaceChildren();
      say($('statusError'), err.message);
    } finally {
      $('statusReload').disabled = false;
    }
  }
  $('statusReload').addEventListener('click', loadStatus);

  // ───────────────────────── 시작 ─────────────────────────

  if (auth.token && auth.key) enter(null);
  else signOut('');
})();
