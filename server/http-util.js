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
  '충북대', '전북대', '강원대', '경상국립대', '부경대', '울산대', '가야대', '가톨릭관동대', '가톨릭꽃동네대', '가톨릭상지대',
  '감리교신학대', '강남대', '강동대', '강릉영동대', '강릉원주대', '강서대', '강원도립대', '거제대', '건양대', '건양사이버대',
  '경국대', '경기과기대', '경기대', '경남대', '경남도립거창대', '경남도립남해대', '경남정보대', '경동대', '경민대', '경복대',
  '경북과학대', '경북보건대', '경북전문대', '경성대', '경운대', '경인교대', '경인여대', '경일대', '경찰대', '경희사이버대',
  '계명대', '계명문화대', '계원예대', '고려사이버대', '고신대', '공군사관학교', '공주교대', '공주대', '광신대', '광양보건대',
  '광주가톨릭대', '광주교대', '광주대', '광주보건대', '광주여대', '구미대', '구세군사관학교', '국군간호사관학교', '국제대', '국제사이버대',
  '군산간호대', '군산대', '군장대', '극동대', '글로벌사이버대', '금강대', '금오공대', '기독간호대', '김천대', '김포대',
  '김해대', '나사렛대', '나주대', '남부대', '남서울대', '농협대', '대경대', '대구가톨릭대', '대구공업대', '대구과학대',
  '대구교대', '대구대', '대구보건대', '대구사이버대', '대구예대', '대구한의대', '대덕대', '대동대', '대림대', '대신대',
  '대원대', '대전가톨릭대', '대전과기대', '대전대', '대전보건대', '대전신학대', '대진대', '덕성여대', '동강대', '동남보건대',
  '동덕여대', '동명대', '동서대', '동서울대', '동신대', '동아대', '동아방송예대', '동아보건대', '동양대', '동양미래대',
  '동원과기대', '동원대', '동의과학대', '동의대', '두원공대', '디지털서울문화예대', '루터대', '마산대', '명지전문대', '목원대',
  '목포가톨릭대', '목포과학대', '목포대', '목포해양대', '문경대', '배재대', '배화여대', '백석대', '백석문화대', '백제예대',
  '부산가톨릭대', '부산경상대', '부산과기대', '부산교대', '부산디지털대', '부산보건대', '부산여대', '부산예대', '부산외대', '부산장신대',
  '부천대', '사이버한국외대', '삼육대', '삼육보건대', '상지대', '서경대', '서영대', '서울교대', '서울기독대', '서울디지털대',
  '서울사이버대', '서울신학대', '서울여대', '서울여자간호대', '서울예대', '서울장신대', '서울한영대', '서원대', '서일대', '서정대',
  '선린대', '선문대', '성결대', '성공회대', '성신여대', '성운대', '세경대', '세명대', '세종사이버대', '세한대',
  '송곡대', '송원대', '송호대', '수성대', '수원가톨릭대', '수원과학대', '수원대', '수원여대', '순복음총회신학교', '순천대',
  '순천제일대', '순천향대', '숭실사이버대', '숭의여대', '신경주대', '신구대', '신라대', '신성대', '신안산대', '신한대',
  '아신대', '아주자동차대', '안동과학대', '안산대', '안양대', '여주대', '연성대', '연암공대', '연암대', '영남대',
  '영남신학대', '영남외대', '영남이공대', '영산대', '영산선학대', '영진사이버대', '영진전문대', '예수대', '예원예대', '오산대',
  '용인대', '용인예술과학대', '우석대', '우송대', '우송정보대', '울산과학대', '웅지세무대', '원광대', '원광디지털대', '원광보건대',
  '위덕대', '유원대', '유한대', '육군사관학교', '을지대', '인덕대', '인제대', '인천가톨릭대', '인하공전', '장로회신학대',
  '장안대', '재능대', '전남과학대', '전남도립대', '전북과학대', '전주교대', '전주기전대', '전주대', '전주비전대', '정석대',
  '제주관광대', '제주국제대', '제주대', '제주한라대', '조선간호대', '조선대', '조선이공대', '중부대', '중앙승가대', '중원대',
  '진주교대', '진주보건대', '차의과학대', '창신대', '창원대', '창원문성대', '청강문화산업대', '청암대', '청운대', '청주교대',
  '청주대', '초당대', '총신대', '추계예대', '춘천교대', '춘해보건대', '충남도립대', '충북도립대', '충북보건과학대', '충청대',
  '칼빈대', '태재대', '평택대', '포항대', '한경국립대', '한국골프과기대', '한국관광대', '한국교원대', '한국교통대', '한국농수산대',
  '한국방송통신대', '한국복지사이버대', '한국성서대', '한국승강기대', '한국에너지공대', '한국열린사이버대', '한국영상대', '한국예술종합학교', '한국전통문화대', '한국체대',
  '한국침례신학대', '한국폴리텍대', '한국해양대', '한남대', '한동대', '한라대', '한림대', '한림성심대', '한밭대', '한서대',
  '한성대', '한세대', '한신대', '한양사이버대', '한양여대', '한영대', '한일장신대', '해군사관학교', '협성대', '혜전대',
  '호남대', '호남신학대', '호산대', '호서대', '호원대', '화성의과학대', '화신사이버대',
];
/** 모든 대학 공통 (목록에 없는 학교 학생의 학년 값이기도 하다) */
const UNIV_GENERIC = '대학생';

/** 고등·N수는 예전 가입자용 (새 가입은 받지 않는다) */
const GRADES = ['고1', '고2', '고3', 'N수', '취준', UNIV_GENERIC, ...UNIVERSITIES, '편입'];

/** 커뮤니티 글·댓글 옆에 보이는 신분 (가입할 때 고른 과정에서 만든다): 인하대생, 취준생, 편입생 … 여러 개면 " · " 로 잇는다. */
const IDENTITIES = ['고1', '고2', '고3', 'N수생', '취준생', UNIV_GENERIC, ...UNIVERSITIES.map((u) => `${u}생`), '편입생', '선생님'];

module.exports = { CORS, HttpError, sendJson, sendError, readJson, pathParts, clientIp, viaProxy, noteProxy, proxyWarning, charLen, charSlice, firstGrapheme, GRADES, IDENTITIES, UNIVERSITIES, UNIV_GENERIC };
