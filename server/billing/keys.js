'use strict';
/**
 * 비밀값 읽기 — DATA_DIR/billing-keys/ 에만 둔다 (저장소·로그·응답에 나오면 안 된다). 준비 방법: docs/billing-setup.md
 *
 *   server-secret.txt             서버가 처음 켤 때 스스로 만든다. 전화번호 HMAC 과 결제 계정 표시에 쓴다.
 *                                 지우면 "무료 이용은 한 번" 기록과 결제 주인 확인이 어긋나니 data 폴더와 함께 백업한다.
 *   google-service-account.json   구글 클라우드에서 받은 서비스 계정 키 파일 그대로
 *   google.json                   { "packageName", "rtdnAudience", "rtdnServiceAccount" }
 *   apple.p8                      App Store Connect 에서 받은 앱 내 구입 키 그대로
 *   apple.json                    { "keyId", "issuerId", "bundleId", "appAppleId" }
 *   sms.json                      { "provider": "…", … }
 */

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

function readJsonFile(file) {
  try {
    const j = JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
    return j && typeof j === 'object' && !Array.isArray(j) ? j : null;
  } catch (_) { return null; }
}
const text = (v) => (typeof v === 'string' ? v.trim() : typeof v === 'number' ? String(v) : '');

/**
 * 비밀값. 파일에 남기지 못하면 persisted=false → 결제와 휴대폰 인증을 닫아 둔다.
 * needed: 예전 비밀값으로 만든 기록이 있다 → 파일이 없어졌어도 새로 만들지 않는다 (기록과 어긋난다)
 */
function loadSecret(dir, log, needed) {
  const file = path.join(dir, 'server-secret.txt');
  let raw = null;
  try { raw = fs.readFileSync(file, 'utf8').trim(); } catch (e) {
    if (e.code !== 'ENOENT') { log(`결제 비밀값 파일을 읽지 못했습니다: ${e.code}`); return { secret: crypto.randomBytes(32).toString('hex'), persisted: false }; }
  }
  if (raw !== null) {
    if (/^[0-9a-f]{64}$/.test(raw)) return { secret: raw, persisted: true };
    log('결제 비밀값 파일이 깨졌습니다. 백업에서 되살리세요. 그때까지 결제와 휴대폰 인증을 닫아 둡니다.');
    return { secret: crypto.randomBytes(32).toString('hex'), persisted: false };
  }
  const secret = crypto.randomBytes(32).toString('hex');
  if (needed) {
    log('★ 결제 비밀값 파일(server-secret.txt)이 없어졌습니다. 백업에서 되살리세요. 그때까지 결제와 휴대폰 인증을 닫아 둡니다.');
    return { secret, persisted: false };
  }
  try {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    fs.writeFileSync(file, `${secret}\n`, { mode: 0o600, flag: 'wx' });
    return { secret, persisted: true };
  } catch (e) {
    log(`결제 비밀값을 저장하지 못했습니다: ${e.code}`);
    return { secret, persisted: false };
  }
}

function loadGoogle(dir) {
  const missing = [];
  const sa = readJsonFile(path.join(dir, 'google-service-account.json')) || {};
  const conf = readJsonFile(path.join(dir, 'google.json')) || {};
  let keyOk = false;
  try { keyOk = crypto.createPrivateKey(text(sa.private_key)).asymmetricKeyType === 'rsa'; } catch (_) { /* 없음 */ }
  if (!keyOk || !text(sa.client_email)) missing.push('구글 서비스 계정 키 (google-service-account.json)');
  if (!text(conf.packageName)) missing.push('앱 패키지 이름 (google.json 의 packageName)');
  const ready = missing.length === 0;
  const push = text(conf.rtdnAudience) && text(conf.rtdnServiceAccount)
    ? { audience: text(conf.rtdnAudience), email: text(conf.rtdnServiceAccount) } : null;
  if (!push) missing.push('실시간 알림 설정 (google.json 의 rtdnAudience, rtdnServiceAccount)');
  return { ready, missing, config: ready ? { clientEmail: text(sa.client_email), privateKey: text(sa.private_key), packageName: text(conf.packageName), push } : null };
}

function loadApple(dir) {
  const missing = [];
  const conf = readJsonFile(path.join(dir, 'apple.json')) || {};
  let pem = '';
  try { pem = fs.readFileSync(path.join(dir, 'apple.p8'), 'utf8').trim(); } catch (_) { /* 없음 */ }
  let keyOk = false;
  try { keyOk = crypto.createPrivateKey(pem).asymmetricKeyType === 'ec'; } catch (_) { /* 없음 */ }
  if (!keyOk) missing.push('앱 내 구입 키 (apple.p8)');
  for (const [k, label] of [['keyId', '키 ID'], ['issuerId', 'Issuer ID'], ['bundleId', '번들 ID'], ['appAppleId', '앱의 Apple ID 숫자']]) {
    if (!text(conf[k])) missing.push(`${label} (apple.json 의 ${k})`);
  }
  const ready = missing.length === 0;
  return { ready, missing, config: ready ? { privateKey: pem, keyId: text(conf.keyId), issuerId: text(conf.issuerId), bundleId: text(conf.bundleId), appAppleId: text(conf.appAppleId) } : null };
}

const hasSecret = (dir) => fs.existsSync(path.join(dir, 'server-secret.txt'));

module.exports = { loadSecret, hasSecret, loadGoogle, loadApple, readJsonFile };
