'use strict';
/**
 * 작은 JSON 파일 저장소 (계정 · 공부 기록 · 교재 · 커뮤니티 · 순위 · 질문 · 요금제가 함께 쓴다)
 *
 *  - 데이터는 메모리에 들고, save() 로 파일에 쓴다. 바뀐 것이 없으면 쓰지 않는다.
 *  - 쓰기는 하나의 대기열로 직렬화하고, 아직 시작하지 않은 저장이 있으면 그것과 합친다(연속 변경 → 한 번 쓰기).
 *  - 임시 파일에 쓰고 디스크에 내린(fsync) 뒤 rename 으로 바꿔 끼운다. 직전 정상본은 <파일>.bak 으로 남긴다.
 *
 * 읽기: 파일이 없을 때만 새로 시작한다. 잠겨 있으면 잠깐 기다려 보고, 깨졌으면 .bak 으로 되살린다.
 *   둘 다 안 되면 STORE_UNREADABLE 을 던진다(서버를 켜지 않는다). 빈 자료로 시작하면 첫 저장이 원본을 덮기 때문이다.
 *
 * 저장 실패: 메모리에 이미 반영한 변경은 되돌리지 않고, 저장될 때까지 뒤에서 이어 간다.
 *   스토어에서 확인한 결제나 이미 보낸 답은 되돌릴 수 없고, 여러 요청의 변경이 한 번의 저장에 섞여 하나만 되돌릴 수도 없다.
 *   대신 막혀 있는 동안(stuck)에는 새 변경을 받기 전에 거절한다(refuseWhileStuck). 잃을 수 있는 것은 막히던 순간의 요청뿐이다.
 */

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const READ_WAITS = [50, 100, 200, 300, 400, 500, 700, 1000]; // 백신·백업 프로그램이 잠깐 잡고 있는 파일
const RENAME_WAITS = [20, 50, 100, 200, 400, 800];
const RETRY_MIN = 1000;
const RETRY_MAX = 30000;
const BUSY = ['EPERM', 'EBUSY', 'EACCES'];

const stuckStores = new Set();
const sleep = (ms) => new Promise((r) => { setTimeout(r, ms); });
const sleepSync = (ms) => { Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms); };
const sha1 = (s) => crypto.createHash('sha1').update(s).digest('hex');

/** 자료를 잃지 않으려고 서버를 켜지 않아야 하는 상황 */
function unreadable(message) { return Object.assign(new Error(message), { code: 'STORE_UNREADABLE' }); }

/** 파일 글. 없으면 null, 끝내 못 읽으면 STORE_UNREADABLE */
function readText(file) {
  for (let i = 0; ; i++) {
    try { return fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''); } catch (e) {
      if (e.code === 'ENOENT') return null;
      if (e.code === 'EISDIR' || i >= READ_WAITS.length) throw unreadable(`${file} 을(를) 읽을 수 없습니다 (${e.code || e.message}). 다른 프로그램이 잡고 있지 않은지 확인한 뒤 다시 켜세요.`);
      sleepSync(READ_WAITS[i]);
    }
  }
}
function parseObject(raw) {
  try {
    const data = JSON.parse(raw);
    return data && typeof data === 'object' && !Array.isArray(data) ? data : null;
  } catch (_) { return null; }
}

class JsonStore {
  /**
   * mark/written: 저장한 내용과 짝을 이루는 뒷일이 있을 때(billing/ledger.js). 쓰는 순간의 mark() 값을 디스크에 내린 뒤 written 에 넘긴다.
   * @param {{file: string, empty: () => any, log?: (m: string) => void, mark?: () => any, written?: (mark: any) => Promise<void>}} opts
   */
  constructor(opts) {
    this.file = path.resolve(opts.file);
    this.name = path.basename(this.file);
    this.empty = opts.empty;
    this.log = opts.log || ((m) => console.warn(m));
    this.mark = opts.mark || (() => null);
    this.written = opts.written || null;
    this.data = this.empty();
    this.chain = Promise.resolve();
    this.queued = null;
    this.dirty = false;
    this.writing = false;
    this.stuck = false;
    this.fresh = false; // 파일이 없어 새로 시작했다
    this.recovered = false; // .bak 으로 되살렸다
    this.savedHash = '';
    this.turn = 0;
    this.timer = null;
    this.wait = RETRY_MIN;
  }

  load() {
    const raw = readText(this.file);
    let data = raw === null ? null : parseObject(raw);
    if (data) this.savedHash = sha1(raw);
    else {
      const back = readText(`${this.file}.bak`);
      data = back === null ? null : parseObject(back);
      if (data) this.recover(raw);
      else if (raw !== null || back !== null) {
        throw unreadable(`${this.file} 이(가) 깨졌고 직전 정상본(.bak)으로도 되살릴 수 없습니다. 파일은 그대로 두었습니다. 백업에서 되살린 뒤 다시 켜세요.`);
      } else this.fresh = true;
    }
    this.data = Object.assign(this.empty(), data);
    return this;
  }

  recover(raw) {
    try {
      if (raw !== null) fs.renameSync(this.file, `${this.file}.broken-${Date.now()}`);
      fs.copyFileSync(`${this.file}.bak`, this.file);
    } catch (e) { throw unreadable(`${this.file} 을(를) .bak 으로 되살리지 못했습니다 (${e.code}).`); }
    this.recovered = true;
    this.log(`★ ${this.name} 이(가) ${raw === null ? '없어져' : '깨져'} 직전 정상본(.bak)으로 되살렸습니다. 마지막 저장 한 번이 빠졌을 수 있습니다.`);
  }

  /** 지금 메모리 내용을 파일에 쓴다 (직렬화 + 합치기). true = 디스크에 있음, false = 막혀서 뒤에서 이어 가는 중. 던지지 않는다 */
  save() {
    this.dirty = true;
    if (this.queued) return this.queued;
    const p = this.chain.then(async () => {
      this.queued = null; // 이제부터 바뀐 내용은 다음 저장에 들어간다
      try {
        await this.writeNow();
        this.setStuck(false);
        return true;
      } catch (e) {
        this.dirty = true;
        this.log(`${this.name} 저장 실패, 저장될 때까지 다시 시도합니다: ${e.message}`);
        this.setStuck(true);
        return false;
      }
    });
    this.queued = p;
    this.chain = p;
    return p;
  }

  /** 급하지 않은 변경(다시 확인할 때 같은 것): 다음 저장이나 끌 때 함께 쓴다 */
  touch() { this.dirty = true; }

  setStuck(on) {
    if (this.stuck && !on) this.log(`${this.name} 저장이 다시 됩니다`);
    this.stuck = on;
    if (!on) { stuckStores.delete(this); this.wait = RETRY_MIN; return; }
    stuckStores.add(this);
    if (this.timer) return;
    this.timer = setTimeout(() => { this.timer = null; this.save(); }, this.wait);
    this.timer.unref();
    this.wait = Math.min(RETRY_MAX, this.wait * 2);
  }

  async writeNow() {
    this.dirty = false;
    const mark = this.mark();
    const body = `${JSON.stringify(this.data)}\n`;
    const hash = sha1(body);
    if (hash !== this.savedHash) {
      const turn = ++this.turn;
      const dir = path.dirname(this.file);
      const tmp = path.join(dir, `.${this.name}.${process.pid}.${crypto.randomBytes(3).toString('hex')}.tmp`);
      this.writing = true;
      try {
        await fs.promises.mkdir(dir, { recursive: true });
        const fh = await fs.promises.open(tmp, 'w');
        try { await fh.writeFile(body, 'utf8'); await fh.sync(); } finally { await fh.close(); }
        if (turn === this.turn) this.keepLast();
        for (let i = 0; turn === this.turn; i++) { // 그사이 saveSync 가 더 새 내용을 썼으면 덮지 않는다
          try { await fs.promises.rename(tmp, this.file); this.savedHash = hash; break; } catch (e) {
            if (!BUSY.includes(e.code) || i >= RENAME_WAITS.length) throw e;
            await sleep(RENAME_WAITS[i]);
          }
        }
        if (turn !== this.turn) await fs.promises.unlink(tmp).catch(() => {});
      } catch (e) {
        await fs.promises.unlink(tmp).catch(() => {});
        throw e;
      } finally { this.writing = false; }
    }
    if (this.written) await this.written(mark);
  }

  /** 지금 파일을 .bak 으로 남긴다. 파일 이름만 하나 더 붙이므로 크기와 상관없이 바로 끝나고, 도중에 꺼져도 원래 파일은 그대로다 */
  keepLast() {
    const tmp = `${this.file}.bak.tmp`;
    try {
      fs.rmSync(tmp, { force: true });
      try { fs.linkSync(this.file, tmp); } catch (e) { if (e.code === 'ENOENT') return; fs.copyFileSync(this.file, tmp); }
      fs.renameSync(tmp, `${this.file}.bak`);
    } catch (e) { this.log(`${this.name}.bak 을 남기지 못했습니다: ${e.code || e.message}`); }
  }

  /** 종료 직전 동기 저장 (아직 쓰지 않은 변경이 있을 때만). 디스크에 있으면 true */
  saveSync() {
    if (!this.dirty && !this.writing) return true;
    this.turn++; // 쓰던 중인 옛 내용이 나중에 덮지 못하게
    this.dirty = false;
    const tmp = `${this.file}.${process.pid}.tmp`;
    const body = `${JSON.stringify(this.data)}\n`;
    try {
      fs.mkdirSync(path.dirname(this.file), { recursive: true });
      const fd = fs.openSync(tmp, 'w');
      try { fs.writeFileSync(fd, body, 'utf8'); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
      this.keepLast();
      for (let i = 0; ; i++) {
        try { fs.renameSync(tmp, this.file); break; } catch (e) {
          if (!BUSY.includes(e.code) || i >= RENAME_WAITS.length) throw e;
          sleepSync(RENAME_WAITS[i]);
        }
      }
      this.savedHash = sha1(body);
      return true;
    } catch (e) {
      this.dirty = true;
      this.log(`${this.name} 저장 실패: ${e.message}`);
      return false;
    }
  }
}

/** 저장이 막혀 있으면 새 변경을 받기 전에 거절할 오류. 읽기는 그대로 된다 */
function refuseWhileStuck(req) {
  if (!stuckStores.size || ['GET', 'HEAD', 'OPTIONS'].includes(req.method)) return null;
  return Object.assign(new Error('지금은 저장할 수 없어요. 잠시 뒤에 다시 시도해 주세요'), { status: 503, code: 'save_failed' });
}
const stuckNames = () => [...stuckStores].map((s) => s.name);

module.exports = { JsonStore, readText, unreadable, refuseWhileStuck, stuckNames };
