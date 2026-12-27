"""기호를 붙여 답 하나를 합성한다: 크기·기울기·간격·떨림을 바꾸고, 어느 획이 어느 기호인지도 함께 낸다."""
import collections, json, math, random, re
import numpy as np

LABELS = ['junk'] + list('0123456789') + ['+', '-', 'bar', '=', '/', '.', ',', '(', ')', '√', 'π', '±', 'i', 'e', 'x', 'y', 't', 'n',
                                             *'lscoaghrpjz', *'θωλμαβφ']
L2I = {l: k for k, l in enumerate(LABELS)}
L2I |= {'C': L2I['c'], '×': L2I['x']}  # 모양이 같아 크기와 앞뒤로 가린다 (answer_reader.dart)

# 기호의 키와 가운데 높이 (숫자 키 = 1, 밑선 = 0, 위가 −)
SIZE = {**{d: (1, -.5) for d in '0123456789'}, '+': (.6, -.45), '/': (1.2, -.5), '(': (1.25, -.5), ')': (1.25, -.5),
        ',': (.28, .02), 'π': (.65, -.33), '±': (.8, -.45), 'i': (.85, -.42), 'e': (.6, -.3), 'x': (.65, -.33),
        'y': (.95, -.15), 't': (.9, -.45), 'n': (.6, -.3), 'junk': (.9, -.45),
        'l': (1, -.5), 's': (.6, -.3), 'c': (.58, -.29), 'C': (.95, -.48), 'o': (.55, -.28), 'a': (.6, -.3), 'g': (.9, -.12),
        'h': (.98, -.49), 'r': (.58, -.29), 'p': (.9, -.12), 'j': (1.05, -.33), 'z': (.65, -.33), '×': (.55, -.42),
        'θ': (.95, -.48), 'ω': (.55, -.28), 'λ': (.95, -.48), 'μ': (.8, -.2), 'α': (.6, -.3), 'β': (1.1, -.42), 'φ': (1, -.3)}
FEW = 'iexytn(),lscCoaghrpjzθωλμαβφ'  # 견본이 적은 기호는 더 많이 휘게


class Bank:
    def __init__(self, path, split):
        self.by = collections.defaultdict(lambda: collections.defaultdict(list))
        for line in open(path, encoding='utf8'):
            d = json.loads(line)
            if d['split'] == split:
                src = d['src']
                self.by[d['l']][src].append([np.array(s, float).reshape(-1, 2) for s in d['s']])
        # 자료마다 고르게: 양이 적은 자료도 자주 나오게 √개수 로 뽑는다
        self.w = {l: ([k for k in v], [math.sqrt(len(x)) * (0.3 if 'times' in k else 0.5 if k.endswith('-bar') else 1) for k, x in v.items()]) for l, v in self.by.items()}

    def get(self, l, rng):
        if l == '(' and rng.random() < .3 or l == ')' and rng.random() < .3:
            s = self.get0(')' if l == '(' else '(', rng)
            return [p * [-1, 1] for p in s]
        return self.get0(l, rng)

    def get0(self, l, rng):
        k, w = self.w['x' if l == '×' else l]
        l = 'x' if l == '×' else l
        src = rng.choices(k, w)[0]
        return [p.copy() for p in rng.choice(self.by[l][src])]


def box(st):
    a = np.concatenate(st)
    return a[:, 0].min(), a[:, 1].min(), a[:, 0].max(), a[:, 1].max()


def seven_tick(st, rng):
    """7 의 첫머리를 아래로 꺾어 내린 것 (ㄱ 앞의 짧은 세로획)."""
    x0, y0, x1, y1 = box(st)
    h = y1 - y0
    p = st[0]
    if abs(p[0, 0] - x0) > .3 * (x1 - x0) or p[0, 1] > y0 + .35 * h:
        return st
    n = 6
    up = p[0] + np.stack([rng.uniform(-.06, .06) * h * np.linspace(1, 0, n), rng.uniform(.15, .38) * h * np.linspace(1, 0, n)], 1)
    return [np.concatenate([up[:-1], p])] + st[1:]


def plain_one(rng):
    n = 12
    t = np.linspace(0, 1, n)
    return [np.stack([rng.uniform(-.18, .1) * t + rng.uniform(-.03, .03) * np.sin(t * math.pi), t], 1)]


def dotted_i(bank, r):
    """i 를 몸통과 점으로 나눠 쓴 것: 점의 자리 · 크기 · 모양(톡 찍음, 짧은 줄, 동그라미)과 몸통을 따로 바꾼다. 키 ≈ 1, 밑선 0."""
    c = r.random()
    h = r.uniform(.45, .8)
    if c < .35:
        two = [s for s in (bank.get('i', r) for _ in range(6)) if len(s) == 2]
        stem = max(two[0], key=lambda p: np.ptp(p[:, 1])) if two else plain_one(r)[0]
    elif c < .55 and 'ι' in bank.w:
        stem = np.concatenate(bank.get('ι', r)[:1])
    elif c < .8:
        stem = plain_one(r)[0]
    else:  # 밑을 오른쪽으로 감아올린 것
        t = np.linspace(0, 1, 14)
        hook = r.uniform(.05, .35)
        stem = np.stack([r.uniform(-.08, .08) * t + hook * np.clip(t - .7, 0, 1) ** 1.5 * 6, t - .5 * hook * np.clip(t - .85, 0, 1) * 6], 1)
    y0, y1 = stem[:, 1].min(), stem[:, 1].max()
    stem = (stem - [stem[0, 0], y1]) * (h / max(y1 - y0, 1e-9)) * [r.uniform(.8, 1.15), 1]
    top = stem[stem[:, 1].argmin()]
    at = top + [max(-.3, min(.42, r.gauss(.05, .13))), -max(.04, r.gauss(.22, .13))]
    c = r.random()
    if c < .45:  # 톡
        dot = np.cumsum(np.array([[r.gauss(0, .012), r.gauss(.006, .012)] for _ in range(r.choice([1, 1, 2, 3, 5]))]), 0)
    elif c < .8:  # 짧은 줄 (어느 쪽으로든)
        a, ln = r.choice([r.gauss(1.3, .4), r.gauss(2.2, .4), r.gauss(0, .3), r.uniform(0, 6.3)]), r.uniform(.04, .24)
        dot = np.linspace(0, 1, 5)[:, None] * [math.cos(a) * ln, math.sin(a) * ln]
    else:  # 작은 동그라미
        a, q = np.linspace(0, r.uniform(4.5, 7), 14) + r.uniform(0, 6), r.uniform(.03, .1)
        dot = np.stack([np.cos(a) * q, np.sin(a) * q * r.uniform(.7, 1.2)], 1)
    dot = dot - dot.mean(0) + at
    if r.random() < .06:  # 점까지 이어 쓴 것
        return [np.concatenate([stem[::-1], dot]) if r.random() < .5 else np.concatenate([dot, stem])]
    return [stem, dot] if r.random() < .85 else [dot, stem]


class Writer:
    """답 하나를 쓰는 사람의 버릇 (답마다 새로 뽑는다)."""

    def __init__(self, bank, seed):
        self.bank, self.rng = bank, random.Random(seed)
        r = self.rng
        self.slant = r.gauss(0, .1)
        self.gap = max(.02, r.gauss(.2, .1))
        self.cls = {l: math.exp(r.gauss(0, .1)) for l in [*LABELS, 'C', '×']}
        grow = r.choice([1, 1, 1.15, 1.4])
        for l in 'πiexnscoarzωα':
            self.cls[l] *= grow
        self.var = r.uniform(.03, .13)

    def sym(self, l, k=1.0):
        """기호 하나: 왼쪽 끝 x=0, 밑선 y=0 에 놓은 획들."""
        r = self.rng
        if l == '.':
            if r.random() < .45:  # 톡 찍은 점
                n = r.choice([1, 2, 4])
                st = [np.cumsum(np.array([[r.gauss(0, .02), r.gauss(.01, .02)] for _ in range(n)]), 0)]
            else:
                st = self._fit(self.bank.get('.', r), max_side=r.uniform(.04, .16))
            return self._place(st, k, -.05 + r.gauss(0, .04))
        if l in ('-', 'bar'):
            st = self.bank.get('-', r)
            x0, y0, x1, y1 = box(st)
            if (y1 - y0) > .35 * (x1 - x0):
                st = [np.array([[0, 0], [1., r.gauss(0, .05)]])]
            w = r.uniform(.3, .8) * self.cls['-']
            return self._place(self._fit(st, w=w), k, SIZE['+'][1] + r.gauss(0, .07))
        if l == '=':
            w, g = r.uniform(.4, .75), r.uniform(.16, .36)
            a = self._fit(self.bank.get('-', r), w=w)
            b = self._fit(self.bank.get('-', r), w=w * r.uniform(.85, 1.15))
            b = [p + [r.gauss(0, .05), g] for p in b]
            return self._place(a + b, k, -.45 + r.gauss(0, .05))
        if l == '1' and r.random() < .3:
            st = plain_one(r)
        else:
            st = self.bank.get(l, r)
        if l == 'i' and r.random() < .5:
            z = self.cls['i'] * math.exp(r.gauss(0, self.var))
            st = [np.stack([p[:, 0] - self.slant * p[:, 1], p[:, 1]], 1) * z for p in dotted_i(self.bank, r)]
            return [(p + [-box(st)[0], r.gauss(0, .05)]) * k for p in st]
        if l == '7' and r.random() < .25:
            st = seven_tick(st, r)
        if l == 'i' and len(st) == 2 and r.random() < .35:  # 톡 찍은 점
            d = min(range(2), key=lambda j: st[j][:, 1].mean())
            st[d] = st[d][:1]
        h0, cy = SIZE[l]
        h = h0 * self.cls[l] * math.exp(r.gauss(0, self.var))
        if l not in '+/±,()':
            cy *= h / h0  # 크게 써도 밑선은 그대로
        return self._place(self._fit(st, h=h, bend=1.7 if l in FEW else 1), k, cy + r.gauss(0, .05))

    def _fit(self, st, h=None, w=None, max_side=None, bend=1):
        r = self.rng
        x0, y0, x1, y1 = box(st)
        W, H = max(x1 - x0, 1e-9), max(y1 - y0, 1e-9)
        s = h / H if h else w / W if w else max_side / max(W, H)
        if h and W * s > 1.9 * h:
            s = 1.9 * h / W
        a = math.exp(r.gauss(0, .12 * bend)) if h else 1
        th = r.gauss(0, .06)
        c, d = math.cos(th), math.sin(th)
        size = max(W, H) * s
        amp, ph, fr = r.gauss(0, .015 * bend) * size, r.uniform(0, 6.3), r.uniform(1, 2.5)
        out = []
        for p in st:
            q = (p - [(x0 + x1) / 2, (y0 + y1) / 2]) * s
            q = q * [a, 1]
            q = np.stack([q[:, 0] * c - q[:, 1] * d - self.slant * q[:, 1], q[:, 0] * d + q[:, 1] * c], 1)
            u = q / size
            q = q + amp * np.stack([np.sin(ph + fr * 3 * u[:, 1]), np.cos(ph * 2 + fr * 3 * u[:, 0])], 1)
            out.append(q)
        return out

    def _place(self, st, k, cy):
        x0, y0, x1, y1 = box(st)
        return [(p + [-x0, cy - (y0 + y1) / 2]) * k for p in st]

    # ---- 배치: 노드 → (글자, [ (label, strokes) ])
    def lay(self, node, k=1.0):
        kind = node[0]
        r = self.rng
        if kind in ('row', 'word'):
            x, out, drift = 0.0, [], 0.0
            prev = None
            for ch in node[1]:
                part = self.lay(ch, k)
                b = box([s for _, st in part for s in st])
                g = self.gap * math.exp(r.gauss(0, .5)) * (.6 if kind == 'word' else 1)
                one = ch[1] if ch[0] == 's' else ''
                if one in ('+', '-', '=', '±') or prev in ('+', '-', '=', '±'):
                    g += r.uniform(0, .25)
                if prev in ('.', ','):
                    g += r.uniform(0, .25)
                if ch[0] == 'sup':
                    g *= .7
                if prev is None:
                    g = 0
                if r.random() < .04:
                    g = -r.uniform(0, .06)
                drift = .85 * drift + r.gauss(0, .03)
                dx = x + g * k - b[0]
                out += [(l, [p + [dx, drift * k] for p in st]) for l, st in part]
                x = dx + b[2]
                prev = one or ch[0]
            return out
        if kind == 's':
            return [(node[1], self.sym(node[1], k))]
        if kind == 'frac':
            q = k * r.uniform(.68, 1.0)
            a, d = self.lay(node[1], q), self.lay(node[2], q)
            ba, bd = box([s for _, st in a for s in st]), box([s for _, st in d for s in st])
            w = max(ba[2] - ba[0], bd[2] - bd[0], .3 * k)
            W = w * r.uniform(.95, 1.35) + r.uniform(0, .35) * k
            bar = self.bank.get('-', r)
            x0, y0, x1, y1 = box(bar)
            if (y1 - y0) > .35 * (x1 - x0):
                bar = [np.array([[0, 0], [1., r.gauss(0, .05)]])]
                x0, y0, x1, y1 = box(bar)
            yk = min(W / (x1 - x0), .12 * k / max(y1 - y0, 1e-9))
            ym = (y0 + y1) / 2
            mid = -.45 * k + r.gauss(0, .06) * k
            bar = [np.stack([(p[:, 0] - x0) / (x1 - x0) * W, (p[:, 1] - ym) * yk + mid], 1) for p in bar]
            g1, g2 = max(.03, r.gauss(.17, .08)) * k, max(.03, r.gauss(.17, .08)) * k
            j1, j2 = r.gauss(0, .08) * W, r.gauss(0, .08) * W
            A = [(l, [p + [W / 2 - (ba[0] + ba[2]) / 2 + j1, mid - g1 - ba[3]] for p in st]) for l, st in a]
            D = [(l, [p + [W / 2 - (bd[0] + bd[2]) / 2 + j2, mid + g2 - bd[1]] for p in st]) for l, st in d]
            return A + [('bar', bar)] + D
        if kind == 'sqrt':
            c = self.lay(node[1], k * r.uniform(.8, 1))
            b = box([s for _, st in c for s in st])
            cw, chh = b[2] - b[0], b[3] - b[1]
            for _ in range(20):
                st = self.bank.get('√', r)
                x0, y0, x1, y1 = box(st)
                pts = np.concatenate(st)
                low = pts[pts[:, 1].argmax()]
                top = pts[(pts[:, 1] < y0 + .25 * (y1 - y0)) & (pts[:, 0] > low[0])]
                if len(top) and x1 - top[:, 0].min() > .25 * (y1 - y0) and top[:, 0].min() - x0 < 1.3 * (y1 - y0):
                    break
            else:
                st = [np.array([[0, .6], [.15, .55], [.35, 1], [.6, 0], [1.6, 0]])]
                x0, y0, x1, y1 = box(st)
                top = np.array([[.6, 0]])
            xa = top[:, 0].min()
            H = max(chh * r.uniform(1.12, 1.45), .5 * k)
            s = H / (y1 - y0)
            padl, padr = r.uniform(-.02, .2) * k, r.uniform(-.12, .25) * k
            if r.random() < .06:
                padr = -r.uniform(.3, .8) * cw  # 지붕이 짧은 것
            kx = max((cw + padl + padr) / (x1 - xa), .1 * s)
            fx = lambda x: np.where(x <= xa, (x - x0) * s, (xa - x0) * s + (x - xa) * kx)
            top_y = b[3] + r.uniform(-.05, .1) * k - H
            st = [np.stack([fx(p[:, 0]), (p[:, 1] - y0) * s + top_y], 1) for p in st]
            dx = (xa - x0) * s + padl - b[0]
            return [('√', st)] + [(l, [p + [dx, 0] for p in q]) for l, q in c]
        if kind == 'sup':
            a = self.lay(node[1], k)
            e = self.lay(node[2], k * r.uniform(.45, .72))
            ba, be = box([s for _, st in a for s in st]), box([s for _, st in e for s in st])
            dx = ba[2] + max(-.03, r.gauss(.08, .06)) * k - be[0]
            dy = ba[1] + r.uniform(.05, .42) * (ba[3] - ba[1]) - be[3]
            return a + [(l, [p + [dx, dy] for p in q]) for l, q in e]
        if kind == 'sub':
            a = self.lay(node[1], k)
            e = self.lay(node[2], k * r.uniform(.4, .6))
            ba, be = box([s for _, st in a for s in st]), box([s for _, st in e for s in st])
            dx, dy = ba[2] + max(-.03, r.gauss(.05, .04)) * k - be[0], r.uniform(.12, .32) * k - be[3]
            return a + [(l, [p + [dx, dy] for p in q]) for l, q in e]
        if kind == 'fn':  # (이름, 지수 또는 None, 속, 괄호를 쓰는지)
            name = ('word', S(node[1]))
            head = self.lay(('sup', name, node[2]) if node[2] else name, k)
            arg = self.lay(('row', S('(') + node[3][1] + S(')')) if node[4] else node[3], k)
            bh, ba = box([s for _, st in head for s in st]), box([s for _, st in arg for s in st])
            dx = bh[2] + max(.03, r.gauss(.1 if node[4] else .24, .08)) * k - ba[0]
            return head + [(l, [p + [dx, 0] for p in q]) for l, q in arg]
        if kind == 'croot':
            c = self.lay(('sqrt', node[2]), k)
            st = next(st for l, st in c if l == '√')
            x0, y0, x1, y1 = box(st)
            pts = np.concatenate(st)
            low = pts[pts[:, 1].argmax()]
            e = self.lay(node[1], k * r.uniform(.3, .45))
            be = box([s for _, q in e for s in q])
            dx = low[0] - r.uniform(-.02, .1) * k - be[2]
            dy = y0 + r.uniform(.3, .5) * (y1 - y0) - be[3]
            return [(l, [p + [dx, dy] for p in q]) for l, q in e] + c
        raise ValueError(kind)

    def finish(self, items):
        """전체 기울기·크기·점 간격·떨림 → 앱 좌표의 획들과 기호별 획 번호 (쓴 순서로)."""
        r = self.rng
        H = math.exp(r.uniform(math.log(26), math.log(85)))
        th = r.gauss(0, .035)
        c, d = math.cos(th), math.sin(th)
        space, jit = r.uniform(.8, 5), r.choice([0, .1, .2, .4])
        strokes, groups = [], []
        ox, oy = r.uniform(5, 60), r.uniform(5, 40)
        nr = np.random.default_rng(r.getrandbits(32))
        x0, y0, _, _ = box([s for _, st in items for s in st])
        for l, st in items:
            ids = []
            for p in st:
                q = (p - [x0, y0]) * H
                q = np.stack([q[:, 0] * c - q[:, 1] * d, q[:, 0] * d + q[:, 1] * c], 1)
                if len(q) > 1:
                    L = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(q, axis=0).T))])
                    n = max(1, int(L[-1] / space))
                    t = np.linspace(0, L[-1], n + 1)
                    q = np.stack([np.interp(t, L, q[:, 0]), np.interp(t, L, q[:, 1])], 1)
                if jit:
                    e = nr.normal(0, jit, (len(q) + 2, 2))
                    q = q + (e[:-2] + e[1:-1] + e[2:]) / 1.7
                ids.append(len(strokes))
                strokes.append(np.round(q + [ox, oy], 1))
            groups.append((l, tuple(ids)))
        if len(items) > 1 and r.random() < .25:  # 쓴 순서가 다른 것
            perm = list(range(len(strokes)))
            i, j = r.randrange(len(perm)), r.randrange(len(perm))
            perm.insert(j, perm.pop(i))
            strokes = [strokes[p] for p in perm]
            inv = {p: q for q, p in enumerate(perm)}
            groups = [(l, tuple(sorted(inv[i] for i in g))) for l, g in groups]
        return strokes, groups


# ---------------------------------------------------------------- 답의 글자
S = lambda t: [('s', c) for c in t]
V = 'πa-zCθωλμαβφ'  # 글자 하나짜리 이름 (answer_reader.dart 의 _v)


def text(node):
    """배치 트리 → 채점기가 읽는 글자 (answer_reader.dart 의 규칙과 같다)."""
    k = node[0]
    if k == 's':
        return node[1]
    if k in ('row', 'word'):
        s = ''
        for c in node[1]:
            t = text(c)
            if c[0] == 'frac' and re.search(rf'[0-9{V}).]$', s):
                t = f'({t})'
            s += t
        return s
    if k == 'frac':
        a, b = text(node[1]), text(node[2])
        if re.search(r'[+\-/±,=]', a): a = f'({a})'
        if not re.fullmatch(rf'√?[0-9.]+|√?[{V}]', b): b = f'({b})'
        return f'{a}/{b}'
    if k == 'sqrt':
        a = text(node[1])
        return '√' + (a if re.fullmatch(rf'[0-9.]+|[{V}]', a) else f'({a})')
    if k == 'sup':
        a = text(node[2])
        return text(node[1]) + '^' + (a if re.fullmatch(rf'[0-9]+|[{V}]', a) else f'({a})')
    if k == 'sub':
        return text(node[1]) + '_' + text(node[2])
    if k == 'fn':
        p = text(node[2]) if node[2] else ''
        return f'{node[1]}({text(node[3])})' + ('' if not p else '^' + (p if re.fullmatch('[0-9]+', p) else f'({p})'))
    if k == 'croot':
        return f'({text(node[2])})^(1/{text(node[1])})'


KINDS = ['정수', '음수', '소수', '분수', '루트', 'π', '복소수', '여러 값', '수식',
         '허수', '함수', '지수', '그리스', '변수', '겹친 꼴', '과학 표기']
WEIGHT = [20, 9, 9, 18, 12, 9, 12, 8, 10, 18, 18, 10, 9, 9, 7, 4]


def make(kind, r):
    """(트리, 답 모양 (answer_reader.dart 의 AnswerSymbols 이름), 여러 값인지)"""
    row = lambda *a: ('row', [y for x in a for y in (x if isinstance(x, list) else [x])])

    def nat(hi=3):
        n = r.choices(range(1, hi + 1), [5, 4, 2, 1][:hi])[0]
        return S(str(r.randint(1 if n == 1 else 10 ** (n - 1), 10 ** n - 1)))

    def small():
        return S(str(r.randint(2, 9) if r.random() < .75 else r.randint(10, 30)))

    def sq():
        return ('sqrt', row(small()))

    def sign(p=.3):
        return S('-') if r.random() < p else []

    def frac(p=.3):
        c = r.random()
        if c < .55: a = nat(2)
        elif c < .68: a = [sq()]
        elif c < .76: a = small() + [sq()]
        elif c < .86: a = (small() if r.random() < .5 else []) + S('π')
        elif c < .95: a = nat(1) + S(r.choice('+-')) + [sq()]
        else: a = S('-') + nat(1)
        b = nat(2) if r.random() < .9 else [sq()]
        return sign(p) + [('frac', row(a), row(b))]

    if kind == '정수':
        if r.random() < .1: return row(S('0') if r.random() < .5 else S('=') + nat()), 'numeric', False
        return row(nat(4)), 'numeric', False
    if kind == '음수':
        return row(S('-'), nat(3)), 'numeric', False
    if kind == '소수':
        a = S('0') if r.random() < .45 else nat(2)
        return row(sign(.2), a, S('.'), S(''.join(r.choice('0123456789') for _ in range(r.choice([1, 1, 2, 2, 3]))))), 'numeric', False
    if kind == '분수':
        if r.random() < .15:
            return row(sign(), nat(2), S('/'), nat(2)), 'numeric', False
        return row(*[frac()]), 'numeric', False
    if kind == '루트':
        c = r.random()
        if c < .35: t = row(sign(.2), sq())
        elif c < .7: t = row(sign(.2), small(), sq())
        elif c < .9: t = row(sign(.1), nat(1), S(r.choice('+-±')), small() if r.random() < .4 else [], sq())
        elif c < .95: t = row(S('±'), sq() if r.random() < .5 else small())
        else: t = row(sq(), S(r.choice('+-')), sq())
        return t, 'numeric', False
    if kind == 'π':
        c = r.random()
        if c < .45: t = row(sign(.2), small() if r.random() < .8 else [], S('π'))
        elif c < .85: t = row(sign(.2), ('frac', row(small() if r.random() < .5 else [], S('π')), row(small())))
        else: t = row(nat(1), S(r.choice('+-')), S('π'))
        return t, 'numeric', False
    if kind == '복소수':
        im = lambda: (small() if r.random() < .7 else []) + S('i')
        c = r.random()
        if c < .55: t = row(sign(.25), nat(2), S(r.choice('+-')), im())
        elif c < .72: t = row(sign(.4), im())
        elif c < .8: t = row(sign(.4), im(), S(r.choice('+-')), nat(2))
        elif c < .88: t = row(nat(1), S(r.choice('+-')), sq(), S('i'))
        elif c < .95: t = row(('frac', row(nat(1), S(r.choice('+-')), im()), row(small())))
        else: t = row(S('('), nat(1), S(r.choice('+-')), im(), S(')'), S('/'), small())
        return t, 'complex', False
    if kind == '여러 값':
        def one():
            c = r.random()
            return sign(.35) + nat(2) if c < .8 else frac(.3) if c < .92 else sign(.3) + [sq()]
        t = one()
        for _ in range(r.choice([1, 1, 1, 2])):
            t = t + S(',') + one()
        return ('row', t), 'numeric', True
    if kind == '수식':
        v = r.choice('xytnexx')
        c = r.random()
        if c < .15: t = row(S(v))
        elif c < .4: t = row(sign(.2), small() if r.random() < .8 else [], S(v), S(r.choice('+-')), nat(1))
        elif c < .6: t = row(small() if r.random() < .4 else [], ('sup', ('s', v), row(S(str(r.randint(2, 4))))), (S(r.choice('+-')) + nat(1)) if r.random() < .5 else [])
        elif c < .75: t = row(small() if r.random() < .3 else [], ('sup', ('s', 'e'), row(sign(.4), small() if r.random() < .5 else [], S(r.choice('xtn')))))
        elif c < .85: t = row(('sup', ('s', 'e'), row(sign(.3), S(str(r.randint(2, 4))))))
        elif c < .93: t = row(('frac', row(S(v)), row(small())))
        else: t = row(S('('), S(v), S(r.choice('+-')), nat(1), S(')'), S('('), S(v), S(r.choice('+-')), nat(1), S(')'))
        return t, 'formula', False
    F = lambda a, b: ('frac', a, b)
    sup = lambda a, *b: ('sup', a if isinstance(a, tuple) else ('s', a), row(*b))
    pm = lambda: S(r.choice('+-'))
    pick = lambda *w: r.choices(range(len(w)), w)[0]
    opt = lambda p, a: a if r.random() < p else []

    def pi_part():  # π 가 든 덩어리: π, 2π, π/3, 3π/2
        c = pick(3, 4, 5)
        if c == 0: return S('π')
        if c == 1: return small() + S('π')
        return [F(row(opt(.5, small()), S('π')), row(small()))]

    def fn(names='ln ln ln ln sin cos sin cos tan log sinh cosh tanh arctan'):
        name = r.choice(names.split())
        c = pick(9, 2, 2, 2, 2)
        if c == 0: a = row(small())
        elif c == 1: a = row(sq())
        elif c == 2: a = row(*([S('π')] if r.random() < .5 or name == 'ln' else [[F(row(S('π')), row(small()))]]))
        elif c == 3: a = row(nat(1), pm(), sq())
        else: a = row([F(row(nat(1)), row(small()))])
        paren = c == 3 or r.random() < .45
        return ('fn', name, row(S('2')) if r.random() < .06 and name != 'ln' else None, a, paren)

    def e_pow(imag=False):
        i = S('i') if imag else []
        c = pick(4, 3, 2, 3)
        if c == 0: b = [sign(.4), i, small() if not imag or r.random() < .5 else S('π')]
        elif c == 1: b = [sign(.3), F(row(opt(.4, small()), S('π'), i), row(small()))] if imag or r.random() < .6 else [sign(.3), F(row(nat(1)), row(small()))]
        elif c == 2: b = [sign(.3), i, opt(.4, small()), S('π'), S('/'), small()]
        else: b = [sign(.3), opt(.5, small()), S('π'), i]
        return sup('e', *b)

    if kind == '허수':
        I = S('j') if r.random() < .07 else S('i')
        c = pick(3, 3, 3, 2, 3, 4, 3, 2, 2, 2, 4, 2, 1)
        if c == 0: return row(sign(.4), I), 'complex', False
        if c == 1: return row(sign(.3), opt(.8, small()), S('π'), I), 'complex', False
        if c == 2: return row(sign(.4), F(row(opt(.5, small()), S('π'), I), row(small()))), 'complex', False
        if c == 3: return row(sign(.3), pi_part(), I), 'complex', False
        if c == 4: return row(F(row(sign(.2), nat(1), pm(), opt(.3, small()), I), row(sq() if r.random() < .6 else small()))), 'complex', False
        if c == 5: return row(sign(.2), sq() if r.random() < .6 else nat(1), pm(), opt(.3, small()), sq(), I), 'complex', False
        if c == 6: return row(sign(.2), F(row(sq() if r.random() < .5 else nat(1)), row(small())), pm(),
                              F(row(sq() if r.random() < .5 else nat(1)), row(small())), I), 'complex', False
        if c == 7: return row(nat(1), pm(), I, sq()), 'complex', False
        if c == 8: return row(S('±'), opt(.6, small()), I), 'complex', False
        if c == 9: return row(sign(.3), opt(.6, small()), I, S(','), sign(.3), nat(1), opt(.4, pm() + I)), 'complex', True
        if c == 10: return row(opt(.3, small()), e_pow(True)), 'complexConstant', False
        if c == 11: return row(sup(('row', S('(') + nat(1) + pm() + opt(.3, small()) + I + S(')')), small())), 'complex', False
        return row(small(), S('π'), I, S('('), S('e'), pm(), nat(1), S(')')), 'complexConstant', False
    if kind == '함수':
        im = r.random() < .3
        c = pick(4, 3, 3, 3, 2, 2)
        if im:
            t = [[fn('ln'), pm(), pi_part(), S('i')], [sign(.3), F(row(fn('ln')), row(small())), pm(), F(row(opt(.5, small()), S('π'), S('i')), row(small()))],
                 [pi_part(), pm(), S('i'), fn('ln')], [S('i'), fn()], [fn('cos'), pm(), S('i'), fn('sin')]][pick(4, 4, 2, 1, 2)]
            return row(*t), 'complexConstant', False
        if c == 0: t = row(sign(.2), opt(.5, small()), fn())
        elif c == 1: t = row(nat(1), pm(), opt(.4, small()), fn())
        elif c == 2: t = row(fn(), pm(), pi_part() if r.random() < .3 else nat(1))
        elif c == 3: t = row(sign(.2), F(row(opt(.5, nat(1) + pm()), fn()), row(small())))
        elif c == 4: t = row(S('π') if r.random() < .6 else small(), S('('), nat(1), pm(), fn(), S(')'), opt(.5, S('/') + small()))
        else: t = row(fn(), pm(), F(row(fn('ln')), row(small())))
        return t, 'constant', False
    if kind == '지수':
        c = pick(4, 3, 3, 2, 3, 2, 1)
        if c == 0: return row(sign(.2), opt(.3, small()), e_pow()), 'constant', False
        if c == 1: return row(nat(1) if r.random() < .7 else pi_part(), pm(), F(row(nat(1)), row(opt(.3, small()), S('e') if r.random() < .6 else sup('e', small())))), 'constant', False
        if c == 2: return row(F(row(e_pow() if r.random() < .4 else sup('e', S(str(r.randint(2, 4)))), pm(), nat(1)), row(small()))), 'constant', False
        if c == 3: return row(sign(.2), opt(.6, small()), sup('π', S(str(r.randint(2, 4))))), 'numeric', False
        if c == 4: return row(opt(.4, nat(1) + pm()), F(row(opt(.4, small()), sup('π', S(str(r.randint(2, 3))))), row(small()))), 'numeric', False
        if c == 5: return row(opt(.5, small()), S('e'), opt(.6, pm() + nat(1))), 'constant', False
        return row(sup(('row', S('(') + nat(1) + pm() + [sq()] + S(')')), S(str(r.randint(2, 4))))), 'numeric', False
    if kind == '그리스':
        g = S(r.choice('θθωωλλμαβφ'))
        c = pick(2, 4, 3, 3, 3, 2, 2)
        if c == 0: t = row(g)
        elif c == 1: t = row(sign(.2), small(), g, opt(.4, pm() + nat(1)))
        elif c == 2: t = row(F(row(g), row(small())))
        elif c == 3: t = row(opt(.3, small()), sup(g[0], S(str(r.randint(2, 3)))), opt(.4, pm() + nat(1)))
        elif c == 4: t = row(sup('e', sign(.6), g, S('t')))
        elif c == 5: t = row(S('ω'), S('t'), pm(), S('φ'))
        else: t = row(F(row(small(), S('π')), row(g)))
        return t, 'formula', False
    if kind == '변수':
        v = r.choice('xtyrzs')
        c = pick(3, 3, 3, 2, 3, 2, 2)
        if c == 0: t = row(('sub', ('s', 'c'), ('s', '1')), sup('e', sign(.4), opt(.5, small()), S(r.choice('xt'))), pm(), ('sub', ('s', 'c'), ('s', '2')), sup('e', sign(.4), opt(.5, small()), S(r.choice('xt'))))
        elif c == 1: t = row(F(row(sup(v, S(str(r.randint(2, 4))))), row(small())), S('+'), S('C'))
        elif c == 2: t = row(F(row(nat(1)), row(S(v), pm(), nat(1))))
        elif c == 3: t = row(small(), S('π'), sup('r', S(str(r.randint(2, 3)))))
        elif c == 4: t = row(opt(.4, small()), S(r.choice(['xy', 'xt', 'yz', 'rt', 'xz'])), opt(.3, pm() + nat(1)))
        elif c == 5: t = row(sup(v, F(row(nat(1)), row(small()))))
        else: t = row(S('C'), sup('e', sign(.5), opt(.5, small()), S('x' if r.random() < .5 else 't')))
        return t, 'formula', False
    if kind == '겹친 꼴':
        c = pick(3, 3, 3, 2, 2, 3)
        if c == 0: t = row(('sqrt', row(F(row(nat(1)), row(small())))))
        elif c == 1: t = row(F(row(F(row(nat(1)), row(small()))), row(small())) if r.random() < .5 else F(row(nat(1)), row(nat(1), pm(), F(row(nat(1)), row(small())))))
        elif c == 2: t = row(small(), F(row(nat(1)), row(small())))
        elif c == 3: t = row(opt(.3, small()), ('croot', row(S('3') if r.random() < .8 else S('4')), row(small())))
        elif c == 4: t = row(('sqrt', row(nat(1), pm(), sq())))
        else:
            a = [y for k in range(r.choice([2, 3])) for y in (S(',') if k else []) + sign(.3) + nat(1)]
            return row(S('('), a, S(')')), 'numeric', True
        return t, 'numeric', False
    if kind == '과학 표기':
        a = S(str(r.randint(1, 9))) + opt(.85, S('.') + S(''.join(r.choice('0123456789') for _ in range(r.choice([1, 2, 2])))))
        return row(a, S('×'), S('1'), sup('0', sign(.6), S(str(r.randint(2, 12))))), 'numeric', False
    raise ValueError(kind)


def answer(bank, seed, kind=None):
    r = random.Random(seed)
    kind = kind or r.choices(KINDS, WEIGHT)[0]
    tree, shape, lst = make(kind, r)
    w = Writer(bank, r.getrandbits(48))
    strokes, groups = w.finish(w.lay(tree))
    return {'kind': kind, 'shape': shape, 'list': lst, 'text': text(tree), 'strokes': strokes, 'groups': groups}


def loose(bank, seed):
    """엉뚱한 기호가 섞인 줄 (학습용 '기호 아님')."""
    r = random.Random(seed)
    t = [('s', r.choice(['junk', 'junk', r.choice(LABELS[1:11] + list('+-xi'))])) for _ in range(r.randint(1, 3))]
    w = Writer(bank, r.getrandbits(48))
    strokes, groups = w.finish(w.lay(('row', t)))
    return {'strokes': strokes, 'groups': groups}
