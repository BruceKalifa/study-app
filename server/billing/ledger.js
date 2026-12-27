'use strict';
/**
 * 원장 파일 (DATA_DIR/billing-ledger.jsonl) — 한 줄에 기록 하나, 뒤에 붙이기만 한다.
 *
 * 상태 파일(billing.json)이 기준이다. 새 기록은 먼저 상태 파일의 ledger 칸에 상태와 함께 한 번에 저장하고,
 * 그것이 디스크에 내려간 뒤에 원장 파일에 붙인다. 붙인 기록은 다음 변경 때 상태 파일에서 뺀다.
 *
 * 켤 때 어긋나 있으면
 *   1. 반만 적힌 마지막 줄은 잘라 낸다 (그 기록은 상태 파일에 아직 있다).
 *   2. 원장에 없는 기록이 상태 파일에 있으면 붙인다 (붙이기 전에 꺼진 경우).
 *   3. 원장이 상태보다 앞서 있으면(.bak 으로 되살린 경우) 지우지 않고 rollback 한 줄로 "이 구간은 상태에 없다"고 적는다.
 *   4. 그래도 비는 번호가 있으면(원장을 잃은 경우) gap 한 줄로 적는다. 이용 권한은 상태 파일로 정하므로 서비스는 계속한다.
 */

const fs = require('fs');
const { readText, unreadable } = require('../json-store');

function parse(raw) {
  const rows = [];
  for (const line of raw.split('\n')) {
    if (!line) continue;
    try {
      const x = JSON.parse(line);
      if (x && x.seq > (rows.length ? rows[rows.length - 1].seq : 0)) rows.push(x); // 붙이다 실패해 다시 붙인 줄은 한 번만
    } catch (_) { /* 깨진 줄은 건너뛴다 */ }
  }
  return rows;
}

function openLedger({ file, log }) {
  let last = 0; // 파일에 적힌 마지막 번호
  let torn = false; // 붙이다 실패해 반쪽 줄이 남았을 수 있다

  /** 상태와 맞춘다. 상태가 바뀌었으면(rollback·gap) true */
  function reconcile(data, now) {
    let raw = readText(file);
    if (raw && !raw.endsWith('\n')) {
      raw = raw.slice(0, raw.lastIndexOf('\n') + 1);
      try { fs.truncateSync(file, Buffer.byteLength(raw)); } catch (e) { throw unreadable(`${file} 을(를) 고칠 수 없습니다 (${e.code}).`); }
      log('원장의 반만 적힌 마지막 줄을 잘라 냈습니다');
    }
    last = parse(raw || '').reduce((n, x) => Math.max(n, x.seq), 0);
    const note = (type, from, to) => { data.ledger.push({ seq: ++data.seq, t: now, type, from, to }); log(`★ 원장과 상태가 어긋나 적어 둡니다: ${type} ${from}~${to}`); };
    if (last > data.seq) {
      const from = data.seq + 1;
      data.seq = last;
      data.ledger = [];
      note('rollback', from, last);
      return true;
    }
    data.ledger = data.ledger.filter((x) => x.seq > last);
    const next = data.ledger.length ? data.ledger[0].seq : data.seq + 1;
    if (next === last + 1) return false;
    note('gap', last + 1, next - 1);
    return true;
  }

  /** 디스크에 저장된 상태(upTo 번까지)에 들어 있는 기록을 붙인다 */
  async function append(rows, upTo) {
    const add = rows.filter((x) => x.seq > last && x.seq <= upTo);
    if (!add.length) return;
    const fh = await fs.promises.open(file, 'a');
    try {
      const text = (torn ? '\n' : '') + add.map((x) => `${JSON.stringify(x)}\n`).join('');
      torn = true;
      await fh.appendFile(text, 'utf8');
      await fh.sync();
      torn = false;
    } finally { await fh.close(); }
    last = add[add.length - 1].seq;
  }

  /** 모든 기록 (아직 파일에 붙이지 못한 것까지) */
  async function read(pending) {
    let raw = '';
    try { raw = await fs.promises.readFile(file, 'utf8'); } catch (e) { if (e.code !== 'ENOENT') throw e; }
    const rows = parse(raw);
    const end = rows.reduce((n, x) => Math.max(n, x.seq), 0);
    return [...rows, ...pending.filter((x) => x.seq > end)];
  }

  return { reconcile, append, read, last: () => last, exists: () => fs.existsSync(file) };
}

module.exports = { openLedger };
