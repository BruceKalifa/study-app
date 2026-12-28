'use strict';
/**
 * 개인정보처리방침 · 이용약관 · 도움말 · 계정 삭제 화면 (스토어 심사와 법이 요구하는 공개 주소)
 *
 *   GET /privacy · /terms · /support     웹 화면
 *   GET /delete-account                  앱 없이 계정 지우기 (public/delete-account)
 *   GET /api/legal/privacy · terms       앱이 보여 줄 글 { title, text }
 *
 * 글: server/legal/*.txt. 앱에도 같은 글이 들어 있다(assets/legal, 인터넷이 없을 때) — 둘이 같아야 한다 (test/legal_test.dart).
 * 운영자 이름과 연락처는 저장소가 공개라 여기에 적지 않는다. DATA_DIR/legal.json 에 둔다:
 *   { "operator": "운영자", "officer": "개인정보 보호책임자", "contact": "이메일", "publicBase": "https://…" }
 */

const fs = require('fs');
const path = require('path');
const { CORS, HttpError, sendJson, sendError } = require('./http-util');

const DOCS = ['privacy', 'terms', 'support'];
const HTML_HEADERS = {
  'Content-Type': 'text/html; charset=utf-8',
  'Cache-Control': 'no-cache',
  'X-Content-Type-Options': 'nosniff',
  'X-Frame-Options': 'DENY',
  'Referrer-Policy': 'no-referrer',
};
const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

function createLegalApi({ dataDir, log }) {
  log = log || ((m) => console.warn(m));
  const file = path.join(dataDir, 'legal.json');
  let warned = false;
  function owner() {
    let j = {};
    try { j = JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '')); } catch (e) {
      if (e.code !== 'ENOENT') log(`legal.json 을 읽지 못했습니다: ${e.message}`);
    }
    const s = (k) => (typeof j[k] === 'string' ? j[k].trim() : '');
    if (!warned && !(s('operator') && s('officer') && s('contact'))) {
      warned = true;
      log('★ 개인정보처리방침에 운영자·책임자·연락처가 비어 있습니다. DATA_DIR/legal.json 에 operator, officer, contact 를 적으세요. 스토어 심사 전에 꼭 필요합니다.');
    }
    return { operator: s('operator') || '솔빗 운영팀', officer: s('officer') || s('operator') || '솔빗 운영팀', contact: s('contact') || '앱의 설정에서 버그·불편 신고', base: s('publicBase').replace(/\/+$/, '') };
  }

  function read(doc, req) {
    const o = owner();
    const host = String(req.headers.host || '');
    const base = o.base || (/^[A-Za-z0-9.:[\]-]+$/.test(host) ? `https://${host}` : '');
    const raw = fs.readFileSync(path.join(__dirname, 'legal', `${doc}.txt`), 'utf8').replace(/\r\n/g, '\n').trim()
      .replaceAll('{{운영자}}', () => o.operator).replaceAll('{{책임자}}', () => o.officer).replaceAll('{{연락처}}', () => o.contact).replaceAll('{{주소}}', () => base);
    const [title, ...rest] = raw.split('\n');
    return { title, text: rest.join('\n').trim() };
  }

  /** 제목(## ), 목록(- ), 문단만 있는 글 → HTML */
  function toHtml({ title, text }) {
    const out = [];
    let list = false;
    for (const line of text.split('\n')) {
      const item = line.startsWith('- ');
      if (list && !item) { out.push('</ul>'); list = false; }
      if (item && !list) { out.push('<ul>'); list = true; }
      if (item) out.push(`<li>${esc(line.slice(2))}</li>`);
      else if (line.startsWith('## ')) out.push(`<h2>${esc(line.slice(3))}</h2>`);
      else if (line.trim()) out.push(`<p>${esc(line)}</p>`);
    }
    if (list) out.push('</ul>');
    return `<!doctype html><html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title>
<style>
body{margin:0;background:#fff;color:#1f2329;font:16px/1.75 -apple-system,"Apple SD Gothic Neo","Malgun Gothic","Noto Sans KR",sans-serif;word-break:keep-all;overflow-wrap:anywhere}
main{max-width:680px;margin:0 auto;padding:48px 24px 80px}
h1{font-size:28px;line-height:1.35;margin:0 0 24px}
h2{font-size:19px;margin:40px 0 8px}
p{margin:10px 0}ul{margin:10px 0;padding-left:20px}li{margin:6px 0}
footer{margin-top:56px;padding-top:20px;border-top:1px solid #e6e8eb;font-size:14px}
footer a{color:#5b636d;margin-right:18px}
</style></head><body><main><h1>${esc(title)}</h1>
${out.join('\n')}
<footer><a href="/privacy">개인정보처리방침</a><a href="/terms">이용약관</a><a href="/support">도움말</a><a href="/delete-account">계정 삭제</a></footer>
</main></body></html>`;
  }

  /** @returns {boolean} 처리했으면 true */
  function handle(req, res, url) {
    const p = url.pathname.replace(/\/$/, '');
    const api = /^\/api\/legal\/([a-z]+)$/.exec(p);
    const doc = api ? api[1] : p.slice(1);
    if (!api && p !== '/delete-account' && !DOCS.includes(doc)) return false;
    if (req.method === 'OPTIONS') { res.writeHead(204, CORS).end(); return true; }
    try {
      if (req.method !== 'GET' && req.method !== 'HEAD') throw new HttpError(405, '지원하지 않는 방식입니다');
      if (api) {
        if (!DOCS.includes(doc)) throw new HttpError(404, '없는 글입니다');
        sendJson(res, 200, read(doc, req));
        return true;
      }
      const page = Buffer.from(p === '/delete-account' ? fs.readFileSync(path.join(__dirname, 'public', 'delete-account', 'index.html')) : toHtml(read(doc, req)));
      res.writeHead(200, Object.assign({}, HTML_HEADERS, { 'Content-Length': page.length }));
      res.end(req.method === 'HEAD' ? undefined : page);
    } catch (e) { sendError(res, e, log); }
    return true;
  }

  return { handle };
}

module.exports = { createLegalApi };
