"""획 묶음 → 작은 그림 (8 × 24 × 24) + 숫자 4개.  lib/services/answer_reader.dart 의 _Page / features 와 똑같이 계산한다."""
import math
import numpy as np

N = 24
CH = 8
MAX_GROUP = 3


def ref_height(boxes):
    """boxes: (n,4) x0,y0,x1,y1 → 글자 높이 어림."""
    h = np.sort(boxes[:, 3] - boxes[:, 1])
    m = np.sort(np.maximum(boxes[:, 3] - boxes[:, 1], boxes[:, 2] - boxes[:, 0]))
    k = min(len(h) - 1, int(math.floor(len(h) * 0.75)))
    return max(h[k], 0.35 * m[k], 1e-3)


def resample(p, step):
    d = np.hypot(np.diff(p[:, 0]), np.diff(p[:, 1]))
    c = np.concatenate([[0.0], np.cumsum(d)])
    total = c[-1]
    if total < 1e-6:
        return p[:1].astype(np.float64)
    n = min(400, max(1, int(math.ceil(total / step - 1e-9))))
    t = total * np.arange(n + 1) / n
    q = np.stack([np.interp(t, c, p[:, 0]), np.interp(t, c, p[:, 1])], 1)
    if n >= 3:
        r = q.copy()
        r[1:-1] = 0.25 * q[:-2] + 0.5 * q[1:-1] + 0.25 * q[2:]
        q = r
    return q


class Page:
    """답 하나의 획들."""

    def __init__(self, strokes):
        self.strokes = [np.asarray(s, np.float64).reshape(-1, 2) for s in strokes]
        self.box = np.array([[s[:, 0].min(), s[:, 1].min(), s[:, 0].max(), s[:, 1].max()] for s in self.strokes])
        self.ref = ref_height(self.box)
        self.pts = [resample(s, 0.04 * self.ref) for s in self.strokes]
        a, v, o, w, ends, eo = [], [], [], [], [], []
        for k, p in enumerate(self.pts):
            ends.append(p[[0, -1]])
            eo += [k, k]
            n = len(p)
            if n < 2:
                continue
            i = np.arange(n - 1)
            dirv = p[np.minimum(i + 2, n - 1)] - p[np.maximum(i - 1, 0)]
            a.append(p[:-1]), v.append(p[1:] - p[:-1]), o.append(np.full(n - 1, k)), w.append(dirv)
        self.a = np.concatenate(a) if a else np.zeros((0, 2))
        self.v = np.concatenate(v) if v else np.zeros((0, 2))
        self.o = np.concatenate(o) if o else np.zeros(0, int)
        d = np.concatenate(w) if w else np.zeros((0, 2))
        self.th = np.mod(np.arctan2(d[:, 1], d[:, 0]) / math.pi * 4 + 8, 4)
        self.len = np.hypot(self.v[:, 0], self.v[:, 1])
        self.ends = np.concatenate(ends)
        self.eo = np.array(eo)

    def candidates(self, cap=160):
        n = len(self.strokes)
        b, r = self.box, self.ref
        gx = np.maximum(b[:, None, 0], b[None, :, 0]) - np.minimum(b[:, None, 2], b[None, :, 2])
        gy = np.maximum(b[:, None, 1], b[None, :, 1]) - np.minimum(b[:, None, 3], b[None, :, 3])
        dot = np.maximum(b[:, 2] - b[:, 0], b[:, 3] - b[:, 1]) < 0.3 * r  # i 의 점은 멀리 찍히기도 한다
        far = dot[:, None] | dot[None, :]
        adj = (gx <= np.where(far, 0.35, 0.2) * r) & (gy <= np.where(far, 1.1, 0.5) * r)
        out = [(i,) for i in range(n)]
        pairs = [(i, j) for i in range(n) for j in range(i + 1, n) if adj[i, j]]
        out += pairs
        for i in range(n):
            for j in range(i + 1, n):
                for k in range(j + 1, n):
                    if int(adj[i, j]) + int(adj[j, k]) + int(adj[i, k]) >= 2:
                        out.append((i, j, k))
        return out[:cap]

    def features(self, group):
        r = self.ref
        b = self.box[list(group)]
        x0, y0, x1, y1 = b[:, 0].min(), b[:, 1].min(), b[:, 2].max(), b[:, 3].max()
        w, h, cx, cy = x1 - x0, y1 - y0, (x0 + x1) / 2, (y0 + y1) / 2
        side = max(w, h, 0.28 * r)
        img = np.zeros((CH, N, N))
        mine = np.isin(self.o, group)
        s1 = 18 / side
        self._ink(img, cx, cy, s1, mine, True)
        self._ink(img, cx, cy, s1, ~mine, False, 5)
        em = np.isin(self.eo, group)
        e = self.ends[em]
        self._splat(img[4], (e[:, 0] - cx) * s1 + 11.5, (e[:, 1] - cy) * s1 + 11.5, np.ones(len(e)))
        s2 = 24 / max(2.4 * side, 2.6 * r)
        self._ink(img, cx, cy, s2, mine, False, 6)
        self._ink(img, cx, cy, s2, ~mine, False, 7)
        # 점만 찍은 획은 선이 없으니 끝점으로 남긴다
        eo = self.ends[~em]
        self._splat(img[5], (eo[:, 0] - cx) * s1 + 11.5, (eo[:, 1] - cy) * s1 + 11.5, np.full(len(eo), 0.5))
        self._splat(img[6], (e[:, 0] - cx) * s2 + 11.5, (e[:, 1] - cy) * s2 + 11.5, np.full(len(e), 0.5))
        self._splat(img[7], (eo[:, 0] - cx) * s2 + 11.5, (eo[:, 1] - cy) * s2 + 11.5, np.full(len(eo), 0.5))
        lg = math.log2
        sc = np.array([lg(w / r + 0.05), lg(h / r + 0.05), lg((w + 0.05 * r) / (h + 0.05 * r)), len(group) / 3])
        return np.minimum(img, 1), sc

    def _ink(self, img, cx, cy, s, mask, oriented, ch=0):
        a, v, th, ln = self.a[mask], self.v[mask], self.th[mask], self.len[mask] * s
        if len(a) == 0:
            return
        m = np.maximum(1, np.ceil(ln / 0.6 - 1e-9)).astype(int)
        k = np.repeat(np.arange(len(a)), m)
        j = np.arange(len(k)) - np.repeat(np.cumsum(m) - m, m)
        t = (j + 0.5) / m[k]
        x = (a[k, 0] + v[k, 0] * t - cx) * s + 11.5
        y = (a[k, 1] + v[k, 1] * t - cy) * s + 11.5
        wt = ln[k] / m[k] * 1.3
        if oriented:
            b = np.floor(th).astype(int)
            f = th - b
            self._splat(img[0:4], x, y, wt * (1 - f[k]), (b % 4)[k])
            self._splat(img[0:4], x, y, wt * f[k], ((b + 1) % 4)[k])
        else:
            self._splat(img[ch], x, y, wt)

    @staticmethod
    def _splat(im, x, y, w, c=None):
        xi, yi = np.floor(x).astype(int), np.floor(y).astype(int)
        fx, fy = x - xi, y - yi
        for dx, dy, ww in ((0, 0, (1 - fx) * (1 - fy)), (1, 0, fx * (1 - fy)), (0, 1, (1 - fx) * fy), (1, 1, fx * fy)):
            X, Y = xi + dx, yi + dy
            ok = (X >= 0) & (X < N) & (Y >= 0) & (Y < N)
            idx = Y[ok] * N + X[ok]
            if c is not None:
                idx = idx + c[ok] * N * N
            im += np.bincount(idx, (w * ww)[ok], minlength=im.size).reshape(im.shape)
