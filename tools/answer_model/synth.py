"""기호를 붙여 답 하나를 합성한다: 크기·기울기·간격·떨림을 바꾸고, 어느 획이 어느 기호인지도 함께 낸다."""
import collections, json, math, random, re
import numpy as np

LABELS = ['junk'] + list('0123456789') + ['+', '-', 'bar', '=', '/', '.', ',', '(', ')', '√', 'π', '±', 'i', 'e', 'x', 'y', 't', 'n']
L2I = {l: k for k, l in enumerate(LABELS)}

# 기호의 키와 가운데 높이 (숫자 키 = 1, 밑선 = 0, 위가 −)
SIZE = {**{d: (1, -.5) for d in '0123456789'}, '+': (.6, -.45), '/': (1.2, -.5), '(': (1.25, -.5), ')': (1.25, -.5),
        ',': (.28, .02), 'π': (.65, -.33), '±': (.8, -.45), 'i': (.85, -.42), 'e': (.6, -.3), 'x': (.65, -.33),
        'y': (.95, -.15), 't': (.9, -.45), 'n': (.6, -.3), 'junk': (.9, -.45)}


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
        k, w = self.w[l]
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


class Writer:
    """답 하나를 쓰는 사람의 버릇 (답마다 새로 뽑는다)."""

    def __init__(self, bank, seed):
        self.bank, self.rng = bank, random.Random(seed)
        r = self.rng
        self.slant = r.gauss(0, .1)
        self.gap = max(.02, r.gauss(.2, .1))
        self.cls = {l: math.exp(r.gauss(0, .1)) for l in LABELS}
        grow = r.choice([1, 1, 1.15, 1.4])
        for l in 'πiexn':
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
        if l == '7' and r.random() < .25:
            st = seven_tick(st, r)
        if l == 'i' and len(st) == 2 and r.random() < .35:  # 톡 찍은 점
            d = min(range(2), key=lambda j: st[j][:, 1].mean())
            st[d] = st[d][:1]
        h0, cy = SIZE[l]
        h = h0 * self.cls[l] * math.exp(r.gauss(0, self.var))
        if l not in '+/±,()':
            cy *= h / h0  # 크게 써도 밑선은 그대로
        few = l in 'iexytn(),'  # 견본이 적은 기호는 더 많이 휘게
        return self._place(self._fit(st, h=h, bend=1.7 if few else 1), k, cy + r.gauss(0, .05))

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
        if kind == 'row':
            x, out, drift = 0.0, [], 0.0
            prev = None
            for ch in node[1]:
                part = self.lay(ch, k)
                b = box([s for _, st in part for s in st])
                g = self.gap * math.exp(r.gauss(0, .5))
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


def text(node):
    """배치 트리 → 채점기가 읽는 글자 (answer_reader.dart 의 규칙과 같다)."""
    k = node[0]
    if k == 's':
        return node[1]
    if k == 'row':
        s = ''
        for c in node[1]:
            t = text(c)
            if c[0] == 'frac' and re.search(r'[0-9πa-z).]$', s):
                t = f'({t})'
            s += t
        return s
    if k == 'frac':
        a, b = text(node[1]), text(node[2])
        if re.search(r'[+\-/±,=]', a): a = f'({a})'
        if not re.fullmatch(r'√?[0-9.]+|√?[πa-z]', b): b = f'({b})'
        return f'{a}/{b}'
    if k == 'sqrt':
        a = text(node[1])
        return '√' + (a if re.fullmatch(r'[0-9.]+|[πa-z]', a) else f'({a})')
    if k == 'sup':
        a = text(node[2])
        return text(node[1]) + '^' + (a if re.fullmatch(r'[0-9]+|[πa-z]', a) else f'({a})')


KINDS = ['정수', '음수', '소수', '분수', '루트', 'π', '복소수', '여러 값', '수식']
WEIGHT = [20, 9, 9, 18, 12, 9, 16, 9, 14]


def make(kind, r):
    """(트리, 답 모양 numeric|complex|formula, 여러 값인지)"""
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
