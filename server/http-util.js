'use strict';
/** 커뮤니티·순위 API 가 함께 쓰는 HTTP 도우미 (JSON 응답, 본문 읽기, CORS, 글자 수) */

const net = require('net');

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, X-Admin-Key, Authorization',
  'Access-Control-Max-Age': '600',
};

class HttpError extends Error {
  /** code: 앱이 구분해 쓰는 영문 코드, field: 잘못된 칸 (둘 다 없어도 된다) */
  constructor(status, message, code, field) {
    super(message);
    this.status = status;
    if (code) this.code = code;
    if (field) this.field = field;
  }
}

function sendJson(res, status, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(status, Object.assign({
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'Content-Length': Buffer.byteLength(body),
  }, CORS));
  res.end(body);
}

function sendError(res, e, log) {
  if (e && typeof e.status === 'number' && e.status >= 400 && e.status < 600) {
    sendJson(res, e.status, Object.assign({ error: e.message }, e.code ? { code: e.code } : {}, e.field ? { field: e.field } : {}));
  } else {
    (log || console.error)(`API 오류: ${e && e.stack ? e.stack : e}`);
    sendJson(res, 500, { error: '서버 오류가 났습니다. 잠시 뒤 다시 시도하세요.' });
  }
}

/** JSON 본문 → 객체 (비어 있으면 {}) */
function readJson(req, maxBytes) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    let done = false;
    req.on('data', (c) => {
      if (done) return;
      size += c.length;
      if (size > maxBytes) {
        done = true;
        reject(new HttpError(413, `보낸 내용이 너무 큽니다 (최대 ${Math.round(maxBytes / 1024)}KB)`));
        req.resume();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => {
      if (done) return;
      done = true;
      const text = Buffer.concat(chunks).toString('utf8').replace(/^\uFEFF/, '');
      if (!text.trim()) { resolve({}); return; }
      let obj;
      try { obj = JSON.parse(text); } catch (_) { reject(new HttpError(400, 'JSON 형식이 잘못되었습니다')); return; }
      if (!obj || typeof obj !== 'object' || Array.isArray(obj)) { reject(new HttpError(400, '{ … } 형태의 JSON 을 보내세요')); return; }
      resolve(obj);
    });
    req.on('error', (e) => { if (!done) { done = true; reject(e); } });
  });
}

/** 경로 → 조각 배열 (각 조각 디코드) */
function pathParts(pathname) {
  return pathname.split('/').filter(Boolean).map((s) => { try { return decodeURIComponent(s); } catch (_) { return s; } });
}

function isLoopback(ip) { return ip === '::1' || /^(::ffff:)?127\./.test(ip); }
/** 인터넷에 여는 통로마다 진짜 접속자 주소를 적어 주는 머리말. 두 통로 모두 밖에서 꾸며 보낸 값을 덮어쓴다 */
const PROXIES = { cloudflare: 'cf-connecting-ip', tailscale: 'x-forwarded-for' };
const proxyHeader = () => PROXIES[process.env.TRUST_PROXY] || '';
/**
 * 횟수 제한에 쓰는 접속자 주소. 통로(Cloudflare Tunnel, Tailscale Funnel) 뒤에서는 모든 접속이 이 컴퓨터(루프백)에서 온 것으로 보이므로,
 * 접속이 정말 루프백일 때만 TRUST_PROXY 로 정한 통로의 머리말을 믿는다 (밖에서 직접 온 요청의 머리말은 누구나 꾸밀 수 있다).
 */
function clientIp(req) {
  const direct = (req.socket && req.socket.remoteAddress) || '';
  const name = proxyHeader();
  if (name && isLoopback(direct)) {
    const given = String(req.headers[name] || '').split(',').pop().trim(); // 여럿이면 통로가 마지막에 붙인 것
    if (net.isIP(given)) return groupIp(given);
  }
  return groupIp(direct);
}

/** 한 사람이 통째로 받는 IPv6 /64 는 한 주소로 센다. IPv4 를 IPv6 로 적은 것은 IPv4 로 되돌린다 */
function groupIp(ip) {
  if (net.isIP(ip) !== 6) return ip;
  let host;
  try { host = new URL(`http://[${ip.split('%')[0]}]/`).hostname.slice(1, -1); } catch (_) { return ip; } // 줄인 모양으로 통일
  const v4 = /^::ffff:([0-9a-f]+):([0-9a-f]+)$/.exec(host);
  if (v4) return [v4[1], v4[2]].flatMap((h) => { const n = parseInt(h, 16); return [n >> 8, n & 255]; }).join('.');
  if (host === '::1') return host;
  const [head, tail = ''] = host.split('::');
  const left = head ? head.split(':') : [];
  const right = tail ? tail.split(':') : [];
  const all = host.includes('::') ? [...left, ...Array(8 - left.length - right.length).fill('0'), ...right] : left;
  return `${all.slice(0, 4).join(':')}::/64`;
}

let unread = false;
/** 통로를 거쳐 온 요청인가 */
const viaProxy = (req) => Object.values(PROXIES).some((h) => req.headers[h]);
/** 통로를 거쳐 왔는데 TRUST_PROXY 가 그 통로가 아니면 모두 한 사람으로 세게 된다. 처음 한 번 알린다 */
function noteProxy(req, log) {
  if (unread || !viaProxy(req) || req.headers[proxyHeader()]) return;
  unread = true;
  log(`★ ${PROXY_WARNING}`);
}
const PROXY_WARNING = '인터넷 통로를 거쳐 접속이 들어오는데 TRUST_PROXY 설정(cloudflare 또는 tailscale)이 그 통로와 다릅니다. 모든 접속자를 한 사람으로 세어 횟수 제한에 함께 걸립니다. 환경변수를 넣고 서버를 다시 켜세요.';
const proxyWarning = () => (unread ? PROXY_WARNING : null);

/** 글자 수 (코드 포인트 기준 — 한글 한 글자 = 1) */
function charLen(s) {
  return Array.from(s).length;
}
function charSlice(s, n) {
  const a = Array.from(s);
  return a.length <= n ? s : a.slice(0, n).join('');
}

const segmenter = typeof Intl === 'object' && Intl.Segmenter ? new Intl.Segmenter('ko', { granularity: 'grapheme' }) : null;
/** 첫 글자(자소 결합·이모지까지 한 덩어리) */
function firstGrapheme(s) {
  if (!s) return '';
  if (segmenter) {
    for (const seg of segmenter.segment(s)) return seg.segment;
    return '';
  }
  return Array.from(s)[0] || '';
}

/** 대학생이 고르는 학교 — 학교 이름이 곧 학년 값. lib/core/problem.dart 의 kUniversities 와 같아야 한다. */
const UNIVERSITIES = [
  '한양대', '서울대', '연세대', '고려대', '서강대', '성균관대', '중앙대', '경희대', '한국외대', '서울시립대',
  '건국대', '동국대', '홍익대', '국민대', '숭실대', '세종대', '단국대', '광운대', '명지대', '상명대',
  '가톨릭대', '이화여대', '숙명여대', '서울과기대', '한국항공대', '인하대', '인천대', '아주대', '가천대', '한국공학대',
  '한국기술교육대', 'KAIST', 'POSTECH', 'UNIST', 'GIST', 'DGIST', '부산대', '경북대', '전남대', '충남대',
  '충북대', '전북대', '강원대', '경상국립대', '부경대', '울산대',
];
/** 모든 대학 공통 (목록에 없는 학교 학생의 학년 값이기도 하다) */
const UNIV_GENERIC = '대학생';

/** 고등·N수는 예전 가입자용 (새 가입은 받지 않는다) */
const GRADES = ['고1', '고2', '고3', 'N수', '취준', UNIV_GENERIC, ...UNIVERSITIES, '편입'];

/** 커뮤니티 글·댓글 옆에 보이는 신분 (가입할 때 고른 과정에서 만든다): 인하대생, 취준생, 편입생 … 여러 개면 " · " 로 잇는다. */
const IDENTITIES = ['고1', '고2', '고3', 'N수생', '취준생', UNIV_GENERIC, ...UNIVERSITIES.map((u) => `${u}생`), '편입생', '선생님'];

module.exports = { CORS, HttpError, sendJson, sendError, readJson, pathParts, clientIp, viaProxy, noteProxy, proxyWarning, charLen, charSlice, firstGrapheme, GRADES, IDENTITIES, UNIVERSITIES, UNIV_GENERIC };
