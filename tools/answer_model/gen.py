"""합성한 답 → 획 묶음마다의 (그림, 숫자, 기호) 묶음 파일들.

  python gen.py --symbols work/symbols.jsonl --split train --out work/train --shards 12 --answers 9000
"""
import argparse, json, os, random
from multiprocessing import Pool
import numpy as np
import features, synth

_bank = None


def init(path, split):
    global _bank
    _bank = synth.Bank(path, split)


def shard(job):
    out, seed, count = job
    X, S, Y = [], [], []
    r = random.Random(seed)
    for k in range(count):
        a = synth.loose(_bank, seed * 1000003 + k) if r.random() < .05 else synth.answer(_bank, seed * 1000003 + k)
        pg = features.Page(a['strokes'])
        true = {g: synth.L2I[l] for l, g in a['groups']}
        neg = [c for c in pg.candidates() if c not in true]
        r.shuffle(neg)
        neg = neg[:max(3, int(1.6 * len(true)))]
        for g, y in [*true.items(), *((g, 0) for g in neg)]:
            if len(g) > features.MAX_GROUP:
                continue
            im, sc = pg.features(g)
            X.append(np.round(im * 255).astype(np.uint8)), S.append(sc.astype(np.float32)), Y.append(y)
    p = np.random.default_rng(seed).permutation(len(Y))
    # 그림은 거의 빈칸이라 압축해 둔다 (압축하지 않으면 파일 하나가 400 MB)
    np.savez_compressed(out + '.npz', x=np.stack(X)[p], s=np.stack(S)[p], y=np.array(Y, np.int64)[p])
    return len(Y)


if __name__ == '__main__':
    a = argparse.ArgumentParser()
    a.add_argument('--symbols'), a.add_argument('--split'), a.add_argument('--out')
    a.add_argument('--shards', type=int, default=1), a.add_argument('--answers', type=int, default=9000)
    a.add_argument('--seed', type=int, default=1), a.add_argument('--procs', type=int, default=6)
    a = a.parse_args()
    os.makedirs(os.path.dirname(a.out) or '.', exist_ok=True)
    jobs = [(f'{a.out}{k}', a.seed * 1000 + k, a.answers) for k in range(a.shards)]
    with Pool(min(a.procs, a.shards), init, (a.symbols, a.split)) as p:
        for n in p.imap_unordered(shard, jobs):
            print('groups', n, flush=True)
