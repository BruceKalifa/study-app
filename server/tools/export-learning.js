#!/usr/bin/env node
'use strict';
/**
 * AI 학습용으로 내보내기 — "AI 학습에 활용" 을 켜 둔 학생 것만, 이름 없이 (문서: docs/learning-api.md)
 *
 *   node tools/export-learning.js --out <파일.jsonl> [--data <DATA_DIR>]
 *
 * 서버 PC 에서 직접 돌린다. 인터넷으로 내보내는 길은 일부러 만들지 않았다. 서버가 켜져 있어도 된다 (읽기만 한다).
 *
 * 사람은 내보낼 때마다 새로 뽑은 번호(who)로만 구분한다. 계정 id·아이디·이름·학교, 풀이 id, 시각은 넣지 않는다.
 * 날짜 대신 그 사람의 첫 줄에서 며칠째인지(day)만 적고, 사람의 순서도 섞는다.
 */

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { readText } = require('../json-store');
const { learningOf } = require('../accounts');
const { readRows } = require('../learning');

const DAY = 86400000;
const PUBLIC_DIR = path.join(__dirname, '..', 'public'); // 여기 두면 누구나 받아 간다
/** 직접 만든 문제: 과목·유형 이름을 학생이 쓰므로 무엇이 적혀 있을지 모른다 */
const isOwn = (sub, pid) => sub === 'custom' || /^my-/.test(pid);

function shuffled(list) {
  const a = [...list];
  for (let i = a.length - 1; i > 0; i--) { const j = crypto.randomInt(i + 1); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}

/** @returns {{ rows: object[], people: number, attempts: number, answers: number }} */
function collect(dataDir) {
  const load = (name) => {
    const raw = readText(path.join(dataDir, name));
    if (raw === null) throw new Error(`${path.join(dataDir, name)} 이(가) 없습니다`);
    return JSON.parse(raw);
  };
  const users = load('accounts.json').users || [];
  const students = readText(path.join(dataDir, 'study.json')) === null ? {} : load('study.json').students || {};
  const rows = [];
  let people = 0, attempts = 0, answers = 0;
  for (const u of shuffled(users)) {
    const record = students[u.id];
    const agreed = learningOf(u, record);
    if (!agreed) continue;
    const solved = ((record && record.attempts) || []).filter((a) => a.at >= agreed.since && !isOwn(a.sub, a.pid)).sort((a, b) => a.at - b.at);
    const inks = readRows(readText(path.join(dataDir, 'learning', `${u.id}.jsonl`)) || '').filter((x) => x.at >= agreed.since && !isOwn(x.sub, x.pid)).sort((a, b) => a.at - b.at); // 지우다 못 지운 옛것도 빠진다
    if (!solved.length && !inks.length) continue;
    const who = `p${crypto.randomBytes(6).toString('hex')}`;
    const first = Math.min(...[solved[0], inks[0]].filter(Boolean).map((x) => x.at));
    const day = (at) => Math.floor((at - first) / DAY);
    const numberOf = new Map(solved.map((a, i) => [a.id, i + 1])); // 풀이 id 대신 그 사람의 몇 번째 풀이인가
    for (const a of solved) {
      rows.push({ kind: 'attempt', who, n: numberOf.get(a.id), day: day(a.at), pid: a.pid, sub: a.sub, unit: a.unit, topic: a.topic, ok: a.ok, ms: a.ms, mode: a.mode });
    }
    for (const x of inks) {
      rows.push({ kind: 'answer', who, n: numberOf.get(x.id) || null, day: day(x.at), pid: x.pid, sub: x.sub, unit: x.unit, topic: x.topic, mode: x.mode,
        box: x.box, strokes: x.strokes, cands: x.cands, answer: x.answer, how: x.how, ok: x.ok, build: x.build });
    }
    people++;
    attempts += solved.length;
    answers += inks.length;
  }
  return { rows, people, attempts, answers };
}

function main() {
  const arg = (name) => { const i = process.argv.indexOf(name); return i > 0 ? process.argv[i + 1] : undefined; };
  const out = arg('--out');
  if (!out) { console.error('쓸 파일을 정해 주세요: node tools/export-learning.js --out <파일.jsonl> [--data <DATA_DIR>]'); process.exit(2); }
  const file = path.resolve(out);
  const rel = path.relative(PUBLIC_DIR, file);
  if (!rel.startsWith('..') && !path.isAbsolute(rel)) { console.error('웹으로 열려 있는 폴더(server/public)에는 쓰지 않습니다'); process.exit(2); }
  const dataDir = path.resolve(arg('--data') || process.env.DATA_DIR || path.join(__dirname, '..', 'data'));
  const { rows, people, attempts, answers } = collect(dataDir);
  const fd = fs.openSync(file, 'wx', 0o600); // 이미 있는 파일은 덮지 않는다
  try { for (const r of rows) fs.writeSync(fd, `${JSON.stringify(r)}\n`); } finally { fs.closeSync(fd); }
  console.log(`${people}명 · 풀이 기록 ${attempts}줄 · 손글씨 답 ${answers}줄 → ${file}`);
}

if (require.main === module) {
  try { main(); } catch (e) { console.error(e.message); process.exit(1); }
}
module.exports = { collect };
