"""공개 손글씨 자료 → 기호 하나씩의 획 목록 (symbols.jsonl).

  python -I prepare.py --hwrt data.tar --pendigits p.zip --uji u.zip --out work/symbols.jsonl

받은 자료는 믿지 않는 데이터로 다룬다: 압축을 디스크에 풀지 않고 필요한 파일만 이름으로 꺼내 읽고,
csv·json·숫자만 해석한다 (pickle 은 열지 않는다).
'C'(큰 c)는 모델에서는 c 와 한 기호이고, 'ι' 는 i 의 몸통을 합성할 때만 쓴다 (synth.py).
한 줄 = {"l": 기호, "w": 쓴 사람, "src": 자료, "split": train|val|test, "s": [[x,y,x,y,…], …]}  (y 는 아래로)
쓴 사람 한 명은 한 묶음에만 들어간다 (HWRT_POOL 만 학습·검증에 나뉜다).
"""
import argparse, collections, csv, hashlib, io, json, subprocess, sys, tarfile, zipfile

csv.field_size_limit(10 ** 9)

HWRT = {**{d: d for d in '0123456789'}, '+': '+', '-': '-', '/': '/', '\\cdot': '.', '\\pi': 'π', '\\sqrt{}': '√',
        '\\pm': '±', 'i': 'i', 'e': 'e', 'x': 'x', 'y': 'y', 't': 't', 'n': 'n',
        '|': '1', '\\mid': '1', '\\times': 'x',
        # 함수 이름(ln log sin cos tan sinh cosh tanh arctan)의 글자, 전기과목의 j, 자주 나오는 문자와 그리스 문자
        **{c: c for c in 'lscoaghrpjz'}, '\\ell': 'l', 'C': 'C', '\\iota': 'ι',
        '\\theta': 'θ', '\\vartheta': 'θ', '\\omega': 'ω', '\\lambda': 'λ', '\\mu': 'μ', '\\alpha': 'α', '\\beta': 'β',
        '\\phi': 'φ', '\\varphi': 'φ'}
# 읽을 기호가 아닌 것 (이런 모양은 "기호 아님" 이어야 한다)
JUNK = set('ABDEFGHJKLMNPQRTUVWYbdfkmquvw') | {
    '\\sum', '\\int', '\\leq', '\\geq', '\\neq', '\\approx', '\\in', '\\partial', '\\checkmark',
    '\\infty', '\\triangle', '\\square', '\\sigma', '\\%', '\\forall', '\\exists', '\\Rightarrow', '\\rightarrow'}
UJI = {**{d: d for d in '0123456789'}, 'i': 'i', 'e': 'e', 'x': 'x', 'y': 'y', 't': 't', 'n': 'n',
       '.': '.', ',': ',', '(': '(', ')': ')', '-': '-', **{c: c for c in 'lscoaghrpjz'}, 'C': 'C'}
UJI_JUNK = set('ABDEFGHJKLMNPQRTUVWYbdfkmquvw?@$%;:"')
MAX_STROKES = 3


def frac(s):
    return int(hashlib.md5(s.encode()).hexdigest()[:8], 16) / 0xFFFFFFFF


# HWRT 의 사용자 16925 는 전체의 92% (다른 곳에서 모은 자료를 한 번호로 넣은 것으로 보인다: 여러 사람이 섞였는지
# 알 수 없다). 시험 묶음에 넣으면 사람이 겹치는지 알 수 없으므로 학습(과 일부 검증)에만 쓴다.
HWRT_POOL = '16925'


def split_hwrt(user, key):
    if user == HWRT_POOL:
        return 'val' if frac('pool' + key) < 0.08 else 'train'
    f = frac('solvit-split-' + user)
    return 'test' if f < 0.5 else 'val' if f < 0.65 else 'train'


def bbox(st):
    xs = [v for s in st for v in s[0::2]]
    ys = [v for s in st for v in s[1::2]]
    return min(xs), min(ys), max(xs), max(ys)


def from_hwrt(path, emit):
    t = tarfile.open(path, 'r|bz2')
    names = {}
    for m in t:
        if m.name not in ('symbols.csv', 'train-data.csv', 'test-data.csv') or not m.isreg():
            continue
        rows = csv.reader((l.decode('utf8') for l in t.extractfile(m)), delimiter=';', quotechar="'")
        head = next(rows)
        for row in rows:
            d = dict(zip(head, row))
            if m.name == 'symbols.csv':
                names[d['symbol_id']] = d['latex']
                continue
            sym = names[d['symbol_id']]
            lab = HWRT.get(sym) or ('junk' if sym in JUNK else None)
            if lab is None:
                continue
            sp = split_hwrt(d['user_id'], d['data'][:400])
            st = [[v for p in k for v in (p['x'], p['y'])] for k in json.loads(d['data']) if k]
            w = 'hwrt-' + d['user_id']
            emit(lab, w, 'hwrt' + ('-times' if sym == '\\times' else '-bar' if sym in ('|', '\\mid') else ''), sp, st)
            if sym == '\\pm' and len(st) == 3:  # ± = + 와 − 로도 쓴다 (맨 아래 납작한 획이 −)
                b = [bbox([s]) for s in st]
                low = max(range(3), key=lambda k: b[k][1] + b[k][3])
                rest = [st[k] for k in range(3) if k != low]
                rb = bbox(rest)
                if b[low][3] - b[low][1] < 0.35 * (b[low][2] - b[low][0]) and b[low][1] > rb[1] + 0.6 * (rb[3] - rb[1]):
                    emit('+', w, 'hwrt-pm', sp, rest)
                    emit('-', w, 'hwrt-pm', sp, [st[low]])


def from_pendigits(path, emit):
    z = zipfile.ZipFile(path)
    for name, test in (('pendigits-orig.tra.Z', False), ('pendigits-orig.tes.Z', True)):
        raw = subprocess.run(['gzip', '-dc'], input=z.read(name), stdout=subprocess.PIPE, check=True).stdout.decode('latin1')
        lab, w, st, cur = None, None, [], None

        def flush():
            if lab is not None and st:
                sp = 'test' if test else ('val' if frac('v' + w) < 0.17 else 'train')
                emit(lab, w, 'pendigits', sp, st)
        for line in raw.splitlines():
            line = line.strip()
            if line.startswith('.SEGMENT'):
                flush()
                lab, w, st, cur = line.split('"')[1], None, [], None
            elif line.startswith('.COMMENT') and lab is not None:
                w = ('pen-tes-' if test else 'pen-tra-') + line.split()[2]
            elif line == '.PEN_DOWN':
                cur = []
                st.append(cur)
            elif line == '.PEN_UP':
                cur = None
            elif cur is not None and line and line[0] in '-0123456789':
                a, b = line.split()[:2]
                cur += [int(a), -int(b)]
        flush()


def from_uji(path, emit):
    txt = zipfile.ZipFile(path).read('ujipenchars2.txt').decode('utf8')
    lab, w, sp, st = None, None, None, []

    def flush():
        if lab is not None and st:
            emit(lab, w, 'uji', sp, st)
    for line in txt.splitlines():
        p = line.split()
        if not p or p[0].startswith('//'):
            continue
        if p[0] == 'WORD':
            flush()
            lab = UJI.get(p[1]) or ('junk' if p[1] in UJI_JUNK else None)
            who = p[2].rsplit('-', 1)[0]
            w, st = 'uji-' + who, []
            sp = 'test' if who.startswith('tst') else ('val' if frac('v' + who) < 0.17 else 'train')
        elif p[0] == 'POINTS':
            st.append([int(v) for v in p[3:]])
    flush()


def main():
    a = argparse.ArgumentParser()
    a.add_argument('--hwrt'), a.add_argument('--pendigits'), a.add_argument('--uji'), a.add_argument('--out')
    a = a.parse_args()
    out = open(a.out, 'w', encoding='utf8')
    n, dropped, writers = collections.Counter(), collections.Counter(), collections.defaultdict(set)

    def emit(lab, w, src, sp, st):
        st = [s for s in st if len(s) >= 2]
        if not st or len(st) > MAX_STROKES:
            dropped[lab] += 1
            return
        x0, y0, x1, y1 = bbox(st)
        size = max(x1 - x0, y1 - y0)
        if size <= 0 and lab != '.':
            dropped[lab] += 1
            return
        k = 1000 / size if size > 0 else 1
        out.write(json.dumps({'l': lab, 'w': w, 'src': src, 'split': sp, 's': [
            [round((v - (x0, y0)[i % 2]) * k) for i, v in enumerate(s)] for s in st]}, ensure_ascii=False,
            separators=(',', ':')) + '\n')
        n[(lab, sp)] += 1
        writers[sp].add(w)
    if a.uji: from_uji(a.uji, emit)
    if a.pendigits: from_pendigits(a.pendigits, emit)
    if a.hwrt: from_hwrt(a.hwrt, emit)
    out.close()
    pool = {'hwrt-' + HWRT_POOL}
    assert not (writers['train'] & writers['test'] or writers['val'] & writers['test'] or (writers['train'] & writers['val']) - pool)
    print('writers', {k: len(v) for k, v in writers.items()})
    for lab in sorted({k[0] for k in n}):
        print(lab, {s: n[(lab, s)] for s in ('train', 'val', 'test')}, 'dropped', dropped[lab])


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf8')
    main()
