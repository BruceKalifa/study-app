'use strict';
/**
 * 문자 업체를 갈아 끼우는 틀. 아직 정한 업체가 없어 목록이 비어 있고, 그동안 휴대폰 인증은 503 sms_off 로 닫혀 있다.
 *
 * 업체를 붙이는 법: PROVIDERS 에 이름과 함수를 넣고, DATA_DIR/billing-keys/sms.json 의 "provider" 에 그 이름을 적는다.
 *   이름: { needs: ['apiKey', …], create: (conf) => ({ send: async ({ to, text }) => {} }) }
 *   send 는 문자가 업체에 접수되면 끝나고, 아니면 오류를 던진다. 오류 글에 번호나 키를 넣지 않는다.
 * 시험용 가짜 문자는 여기에 넣지 않는다 (시험 코드가 직접 넘긴다).
 */

const path = require('path');
const { readJsonFile } = require('./keys');

const PROVIDERS = {};

function loadSms(dir) {
  const conf = readJsonFile(path.join(dir, 'sms.json')) || {};
  const provider = typeof conf.provider === 'string' && Object.hasOwn(PROVIDERS, conf.provider) ? PROVIDERS[conf.provider] : null;
  if (!provider) return { sender: null, missing: ['문자 업체 선택과 연결 (sms.json 의 provider)'] };
  const missing = provider.needs.filter((k) => !conf[k]).map((k) => `문자 업체 설정 (sms.json 의 ${k})`);
  return missing.length ? { sender: null, missing } : { sender: provider.create(conf), missing: [] };
}

module.exports = { loadSms };
