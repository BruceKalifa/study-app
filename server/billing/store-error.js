'use strict';
/**
 * 스토어 통신 오류. 주소에는 결제 토큰이 들어 있으므로 메시지에 주소나 본문을 넣지 않는다.
 *  kind: 'not_found'   그런 결제가 없다
 *        'refused'     스토어가 분명히 거절했다 (다시 해도 같다)
 *        'invalid'     서명이나 내용이 잘못됐다
 *        'unavailable' 지금은 알 수 없다 (연결 실패·시간 초과·5xx·권한 설정 오류) — 나중에 다시
 */
class StoreError extends Error {
  constructor(kind, detail, status) {
    super(`${kind}${status ? ` ${status}` : ''}${detail ? ` ${detail}` : ''}`);
    this.kind = kind;
    this.httpStatus = status || 0;
  }
}

const TIMEOUT_MS = 15000;

/** JSON 요청 한 번. 응답 { status, json } — 연결이 안 되면 StoreError('unavailable') */
async function requestJson(fetchImpl, url, opts, what) {
  let res;
  let text;
  try {
    res = await fetchImpl(url, Object.assign({ redirect: 'error', signal: AbortSignal.timeout(TIMEOUT_MS) }, opts));
    text = await res.text();
  } catch (e) {
    throw new StoreError('unavailable', `${what} (${(e && e.name) || 'Error'})`);
  }
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch (_) { /* 본문이 JSON 이 아니면 null */ }
  return { status: res.status, json };
}

const b64u = (v) => Buffer.from(typeof v === 'string' ? v : JSON.stringify(v)).toString('base64url');

module.exports = { StoreError, requestJson, b64u };
