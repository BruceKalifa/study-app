'use strict';
/**
 * 초대 화면 (/i/<코드>) — docs/billing-api.md "초대권".
 * 서버가 준 글자는 모두 textContent 로만 넣는다.
 */
(() => {
  const $ = (id) => document.getElementById(id);
  let code = '';
  try { code = decodeURIComponent(location.pathname.replace(/\/+$/, '').split('/').pop() || ''); } catch (_) { /* 깨진 주소 */ }
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(code)) code = '';

  const REASONS = {
    invalid: ['없는 초대 코드예요', '링크가 잘리지 않았는지 확인해 주세요. 그래도 안 되면 친구에게 링크를 다시 보내 달라고 해 주세요.'],
    expired: ['기간이 끝난 초대장이에요', '초대장은 시험 몇 주 전까지만 쓸 수 있어요.'],
    used: ['이미 쓰인 초대장이에요', '초대장 하나로 한 사람만 쓸 수 있어요. 친구에게 새 초대장을 부탁해 보세요.'],
    canceled: ['친구가 취소한 초대장이에요', '친구에게 새 초대장을 부탁해 보세요.'],
    free_for_all: ['지금은 초대장이 없어도 무료예요', '모든 과목이 모두에게 열려 있어요. 앱에서 로그인하면 바로 쓸 수 있어요.'],
    off: ['지금은 초대장을 받지 않아요', '나중에 다시 열어 주세요.'],
    before: ['아직 쓸 수 없는 초대장이에요', '초대장은 개강일부터 쓸 수 있어요.'],
  };
  REASONS.after = REASONS.expired;
  REASONS.not_set = REASONS.off;
  REASONS.cancelled = REASONS.canceled;
  REASONS.revoked = REASONS.canceled;

  function pane(id) { for (const p of ['loading', 'good', 'bad']) $(p).hidden = p !== id; }

  function bad(reason) {
    const [title, text] = Object.hasOwn(REASONS, reason) ? REASONS[reason] : ['쓸 수 없는 초대장이에요', '친구에게 새 초대장을 부탁해 보세요.'];
    $('badTitle').textContent = title;
    $('badText').textContent = text;
    $('retry').hidden = true;
    pane('bad');
  }

  /** 서버 설정에 적힌 앱 받는 주소. 웹 주소일 때만 단추를 보인다 */
  function appUrl(v) {
    try { const u = new URL(v); return u.protocol === 'https:' ? u.href : ''; } catch (_) { return ''; }
  }
  function showApps(links) {
    const ua = navigator.userAgent;
    const ios = /iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1); // 아이패드는 맥이라고 말한다
    const android = /Android/.test(ua);
    const set = (id, url, on) => { $(id).hidden = !(url && on); if (url && on) $(id).href = url; };
    set('getAndroid', appUrl(links?.androidApp), !ios);
    set('getIos', appUrl(links?.iosApp), !android);
  }

  async function load() {
    pane('loading');
    $('acts').hidden = true;
    if (!code) { bad('invalid'); return; }
    let data;
    try {
      const res = await fetch(`/api/invites/code/${encodeURIComponent(code)}`, { cache: 'no-store' });
      try { data = await res.json(); } catch (_) { data = null; }
      if (res.status === 404 && data) data = { valid: false, reason: data.code || 'invalid' };
      else if (!res.ok || !data) throw new Error('server');
    } catch (_) {
      $('badTitle').textContent = '초대장을 확인하지 못했어요';
      $('badText').textContent = '인터넷 연결을 확인하고 다시 시도해 주세요.';
      $('retry').hidden = false;
      pane('bad');
      return;
    }
    showApps(data.links);
    $('open').href = `solvit://invite/${encodeURIComponent(code)}`;
    if (data.valid !== true) {
      bad(data.reason);
      // 전체 무료일 때는 앱을 열면 바로 쓸 수 있다
      $('acts').hidden = data.reason !== 'free_for_all';
      return;
    }
    const months = Number.isInteger(data.months) && data.months > 0 ? data.months : 0;
    $('from').textContent = data.from ? `${data.from} 님이 초대했어요` : '친구가 초대했어요';
    $('months').textContent = months ? (months === 1 ? '한 달 동안' : `${months}개월 동안`) : '과목 하나를';
    $('code').textContent = code;
    $('copy').classList.toggle('long', code.length > 14);
    $('acts').hidden = false;
    pane('good');
  }

  async function copy() {
    let done = false;
    try { await navigator.clipboard.writeText(code); done = true; } catch (_) {
      // 카카오톡 안 브라우저나 http 주소에서는 위 기능이 막혀 있다
      const range = document.createRange();
      range.selectNodeContents($('code'));
      const sel = getSelection();
      sel.removeAllRanges();
      sel.addRange(range);
      try { done = document.execCommand('copy'); } catch (__) { /* 아래에서 알린다 */ }
    }
    $('copyState').textContent = done ? '복사했어요' : '복사하지 못했어요. 코드를 길게 눌러 복사해 주세요';
  }
  $('copy').addEventListener('click', copy);
  $('retry').addEventListener('click', load);

  let timer = 0;
  $('open').addEventListener('click', () => {
    clearTimeout(timer);
    // 앱이 열렸으면 이 화면은 가려진다. 그대로 보이면 앱이 없는 것이다
    timer = setTimeout(() => {
      if (document.visibilityState !== 'visible') return;
      const store = !$('getAndroid').hidden || !$('getIos').hidden;
      $('openHint').textContent = store ? '앱이 열리지 않으면 먼저 앱을 받은 뒤 이 화면으로 돌아와 다시 눌러 주세요.' : '앱이 열리지 않으면 앱을 설치했는지 확인해 주세요. 앱에서 초대 코드를 직접 넣어도 돼요.';
      $('openHint').hidden = false;
    }, 1500);
  });

  load();
})();
