import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'ink_model.dart';

/// 손으로 그린 획을 알아보는 도형.
enum ShapeKind {
  line,
  circle,
  ellipse,
  triangle,
  rectangle,
  quadrilateral,
  arc,
  pentagon,
  hexagon,
  arrow,
  polyline,
  parabola,
  sine,
  curve,
}

String shapeName(ShapeKind k) => switch (k) {
      ShapeKind.line => '직선',
      ShapeKind.circle => '원',
      ShapeKind.ellipse => '타원',
      ShapeKind.triangle => '삼각형',
      ShapeKind.rectangle => '사각형',
      ShapeKind.quadrilateral => '사각형',
      ShapeKind.arc => '호',
      ShapeKind.pentagon => '오각형',
      ShapeKind.hexagon => '육각형',
      ShapeKind.arrow => '화살표',
      ShapeKind.polyline => '꺾은선',
      ShapeKind.parabola => '포물선',
      ShapeKind.sine => '사인 곡선',
      ShapeKind.curve => '매끈한 곡선',
    };

/// "원으로", "호로", "화살표로" — 받침에 맞는 토씨까지.
String shapeNameTo(ShapeKind k) {
  final name = shapeName(k);
  final jong = (name.codeUnitAt(name.length - 1) - 0xAC00) % 28;
  return jong == 0 || jong == 8 ? '$name로' : '$name으로';
}

const _deg = math.pi / 180;

/// 맞춘 도형. [points] 는 도형을 이루는 점만 담는다 (다각형이면 꼭짓점, 곡선이면 고른 간격의 점).
class SnappedShape {
  final ShapeKind kind;
  final List<InkPoint> points;
  const SnappedShape(this.kind, this.points);

  /// 닫힌 도형인가.
  bool get closed => switch (kind) {
        ShapeKind.circle ||
        ShapeKind.ellipse ||
        ShapeKind.triangle ||
        ShapeKind.rectangle ||
        ShapeKind.quadrilateral ||
        ShapeKind.pentagon ||
        ShapeKind.hexagon =>
          true,
        _ => false,
      };

  /// 점이 곧 꼭짓점인 도형인가 (모서리가 뾰족해야 한다).
  bool get cornered => switch (kind) {
        ShapeKind.triangle ||
        ShapeKind.rectangle ||
        ShapeKind.quadrilateral ||
        ShapeKind.pentagon ||
        ShapeKind.hexagon ||
        ShapeKind.arrow ||
        ShapeKind.polyline =>
          true,
        _ => false,
      };

  /// 종이에 남길 점. 획은 점 사이를 곡선으로 잇기 때문에 꼭짓점만 넣으면 변이 불룩해진다 —
  /// 꼭짓점에 가까울수록 촘촘히 점을 넣어 변은 곧고 모서리는 뾰족하게 남긴다.
  List<InkPoint> get ink {
    if (!cornered) return points;
    final out = <InkPoint>[points.first];
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final len = (b.offset - a.offset).distance;
      if (len < 1e-6) continue;
      final near = <double>[];
      for (var d = 0.5, step = 1.0; d < len / 2; d += step, step = math.min(step * 2, 30)) {
        near.add(d / len);
      }
      for (final f in [...near, for (final f in near.reversed) 1 - f, 1.0]) {
        out.add(InkPoint(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, a.p, (a.t + (b.t - a.t) * f).round()));
      }
    }
    return out;
  }

  Rect get _box => _boundsOf([for (final p in points) p.offset]);

  /// 맞춘 뒤 펜을 떼지 않고 [from] 에서 [to] 로 끌었을 때의 모양.
  ///
  /// 직선·화살표는 끝이 펜을 따라오며 수평·수직·45° 에 부드럽게 붙고, 닫힌 도형은 가운데를,
  /// 열린 곡선은 시작점을 붙잡고 커지거나 작아진다.
  SnappedShape dragged(Offset from, Offset to) {
    if (kind == ShapeKind.line) {
      final a = points.first, b = points.last;
      final e = a.offset + _magnet(to - a.offset);
      return SnappedShape(kind, [a, InkPoint(e.dx, e.dy, b.p, b.t)]);
    }
    if (kind == ShapeKind.arrow) {
      final a = points.first.offset, tip = points[1].offset;
      final v0 = tip - a, v1 = _magnet(tip + (to - from) - a);
      if (v1.distance < 1) return this;
      final turn = v1.direction - v0.direction;
      Offset move(int i) => i == 0 ? a : a + v1 + _rot(points[i].offset - tip, turn);
      return SnappedShape(kind, [
        for (var i = 0; i < points.length; i++) _at(points[i], move(i)),
      ]);
    }
    final box = _box;
    var pivot = closed ? box.center : points.first.offset;
    if (!closed && (from - pivot).distance < box.longestSide * 0.35) pivot = box.center;
    final d0 = (from - pivot).distance;
    if (d0 < 1) return this;
    final k = ((to - pivot).distance / d0).clamp(0.2, 8.0);
    return SnappedShape(kind, [for (final p in points) _at(p, pivot + (p.offset - pivot) * k)]);
  }

  static InkPoint _at(InkPoint p, Offset o) => InkPoint(o.dx, o.dy, p.p, p.t);
}

/// 수평·수직·45° 근처에서 부드럽게 달라붙는 방향 (끌 때 쓴다). 가까우면 딱 붙고,
/// 조금 벗어나면 서서히 놓아 주어 선이 튀지 않는다.
Offset _magnet(Offset v) {
  if (v.distance < 1e-6) return v;
  final a = v.direction;
  final k = (a / (math.pi / 4)).round();
  final target = k * math.pi / 4;
  final d = a - target;
  final hold = (k.isEven ? 3.0 : 2.0) * _deg, free = (k.isEven ? 7.0 : 5.0) * _deg;
  if (d.abs() >= free) return v;
  final out = d.abs() <= hold ? 0.0 : d.sign * (d.abs() - hold) * free / (free - hold);
  final u = Offset(math.cos(target + out), math.sin(target + out));
  return u * (v.dx * u.dx + v.dy * u.dy);
}

// ───────────────────────── 글씨와 도형 가르기 ─────────────────────────

/// 펜을 이만큼 멈추면 도형으로 맞춘다.
const kHoldMs = 650;

/// 글씨만큼 작은 획은 이만큼 더 오래 멈춰야 일부러 멈춘 것으로 본다.
const kLongHoldMs = 1250;

/// 펜을 [heldMs] 동안 멈춘 획 [pts] 을 도형으로 맞출지 정한다 (아니면 null).
///
/// 글씨는 종이에서의 크기가 아니라 **화면에서의 크기**(손의 크기)로 가른다: [viewScale] 은 종이 1
/// 단위의 화면 픽셀 수. 손글씨 한 획은 대개 화면에서 100px 을 넘지 않는다. 글씨만 한 획은 길게
/// 멈춘 때만, 그것도 분수 줄처럼 헷갈릴 것이 없는 모양만 맞춘다.
/// 큰 근호·괄호·적분 기호처럼 커도 글씨인 모양은 끝까지 두고, [shapes] 가 false 면 직선만 맞춘다.
SnappedShape? snapHeld(List<InkPoint> pts,
    {double viewScale = 1, int heldMs = kHoldMs, bool shapes = true, bool writing = true}) {
  final px = viewScale <= 0 ? 1.0 : viewScale;
  if (pts.length < 2) return null;
  // 손의 떨림은 화면에서 일정하므로 화면 픽셀로 옮겨 놓고 본다
  final onScreen = snapShape([for (final p in pts) InkPoint(p.x * px, p.y * px, p.p, p.t)], minSize: _minLinePx);
  if (onScreen == null || (!shapes && onScreen.kind != ShapeKind.line)) return null;
  final s = SnappedShape(onScreen.kind, [for (final p in onScreen.points) InkPoint(p.x / px, p.y / px, p.p, p.t)]);
  if (!writing) return s; // 형광펜으로는 글씨를 쓰지 않는다
  final long = heldMs >= kLongHoldMs;
  final box = s._box;
  final size = box.longestSide * px;
  bool from(double normal, double held) => size >= (long ? held : normal);

  switch (s.kind) {
    case ShapeKind.line:
      final d = s.points.last.offset - s.points.first.offset;
      final flat = d.dy.abs() <= d.dx.abs() * 0.36; // 20° 안쪽 — 분수 줄
      return (flat ? from(90, _minLinePx) : from(110, 90)) ? s : null;
    case ShapeKind.arrow:
      return from(100, 70) ? s : null;
    case ShapeKind.circle || ShapeKind.ellipse || ShapeKind.triangle:
    case ShapeKind.rectangle || ShapeKind.quadrilateral:
      return from(115, 90) ? s : null;
    case ShapeKind.pentagon || ShapeKind.hexagon:
      return from(115, 115) ? s : null; // 크게 쓴 D·0
    case ShapeKind.arc || ShapeKind.polyline || ShapeKind.parabola || ShapeKind.sine || ShapeKind.curve:
      // ( ) { } ∫ : 세로로 길쭉하다
      if (box.width < box.height * 0.62 && size < 340) return null;
      if (_looksLikeRoot(s) || _writtenRoot(pts)) return null;
      return from(170, 125) ? s : null;
  }
}

const _minLinePx = 40.0;

/// 근호 √ — 가파르게 올라가서 오른쪽으로 길게 긋고 끝나는 꺾은선.
bool _looksLikeRoot(SnappedShape s) {
  if (s.kind != ShapeKind.polyline) return false;
  final n = s.points.length;
  final bar = s.points[n - 1].offset - s.points[n - 2].offset;
  final up = s.points[n - 2].offset - s.points[n - 3].offset;
  return bar.dx > 0 && bar.dy.abs() < bar.dx * 0.27 && up.dx > 0 && -up.dy > up.dx * 0.8;
}

/// 매끈하게 이어 쓴 근호: 짧게 내려간 뒤 왼쪽에서 솟아 위쪽을 길게 긋는다.
bool _writtenRoot(List<InkPoint> pts) {
  final b = _boundsOf([for (final p in pts) p.offset]);
  var low = pts.first;
  for (final p in pts) {
    if (p.y > low.y) low = p;
  }
  if (low.x > b.left + b.width * 0.42 || pts.first.x > low.x || pts.first.y > low.y - b.height * 0.12) return false;
  if (pts.last.x < b.right - b.width * 0.05) return false;
  final bar = [for (final p in pts) if (p.x > b.right - b.width * 0.4) p.y];
  return bar.isNotEmpty && bar.reduce(math.max) < b.top + b.height * 0.4;
}

// ───────────────────────── 알아보기 ─────────────────────────

/// 손으로 그린 획 [pts] 을 도형으로 맞춘다. 애매하면 null — 잘못 바꾸느니 그대로 둔다.
///
/// 모든 도형은 획 전체에 최소제곱으로 맞춘다 (양 끝점이나 경계 상자로 정하지 않는다).
/// 크기 말고는 글씨인지 보지 않는다 — 화면에서 쓸 때는 [snapHeld] 를 부른다.
SnappedShape? snapShape(List<InkPoint> pts, {double minSize = 26}) {
  if (pts.length < 4) return null;
  final box = _boundsOf([for (final p in pts) p.offset]);
  if (box.longestSide < minSize) return null;
  final path = _clean(pts, box);
  if (path.length < 3) return null;
  final len = _length(path);
  if (len < minSize) return null;

  final avgP = pts.fold<double>(0, (a, p) => a + p.p) / pts.length;
  final tEnd = pts.last.t;
  SnappedShape make(ShapeKind k, List<Offset> os, {bool close = false}) {
    final all = close ? [...os, os.first] : os;
    return SnappedShape(k, [
      for (var i = 0; i < all.length; i++)
        InkPoint(all[i].dx, all[i].dy, avgP, (tEnd * i / math.max(1, all.length - 1)).round()),
    ]);
  }

  final p = _resample(path, 96);
  final diag = math.sqrt(box.width * box.width + box.height * box.height);

  final line = _fitLine(p, len);
  if (line != null) return make(ShapeKind.line, line);

  final loop = _loopOf(p, len);
  if (loop != null) {
    final r = _closedShape(p, loop, diag);
    return r == null ? null : make(r.$1, r.$2, close: true);
  }

  final arrow = _fitArrow(_resample(path, 144));
  if (arrow != null) return make(ShapeKind.arrow, arrow);
  final open = _unhook(path, len);
  final r = _openShape(_resample(open, 96), _length(open), diag);
  return r == null ? null : make(r.$1, r.$2);
}

// ── 직선 ──

/// 전체 점에 맞춘 직선 (시작·끝의 갈고리는 빼고). 직선이 아니면 null.
List<Offset>? _fitLine(List<Offset> p, double pathLen) {
  final n = p.length;
  final cut = (n * 0.1).round();
  var f = _Tls.of(p, cut, n - 1 - cut);
  var u = f.dir;
  if (_dot(p[n - 1 - cut] - p[cut], u) < 0) u = -u;
  double off(Offset q) => _cross(u, q - f.c);
  double along(Offset q) => _dot(q - f.c, u);

  // 갈고리가 아닌 양 끝은 다시 넣어 한 번 더 맞춘다
  final span0 = along(p[n - 1 - cut]) - along(p[cut]);
  if (span0 < pathLen * 0.55) return null;
  final near = math.max(3 * f.rms, span0 * 0.015);
  var a = cut, b = n - 1 - cut;
  while (a > 0 && off(p[a - 1]).abs() < near && along(p[a - 1]) < along(p[a])) {
    a--;
  }
  while (b < n - 1 && off(p[b + 1]).abs() < near && along(p[b + 1]) > along(p[b])) {
    b++;
  }
  f = _Tls.of(p, a, b);
  u = _dot(f.dir, u) < 0 ? -f.dir : f.dir;

  final t0 = along(p[a]), t1 = along(p[b]);
  final len = t1 - t0;
  if (len < pathLen * 0.8) return null;
  var worst = 0.0, back = 0.0;
  // 활처럼 휘었는지: 가운데가 한쪽으로 치우친 정도
  var bow = 0.0, bowW = 0.0;
  for (var i = a; i <= b; i++) {
    final d = off(p[i]);
    worst = math.max(worst, d.abs());
    if (i > a) back += math.max(0, along(p[i - 1]) - along(p[i]));
    final x = 2 * (along(p[i]) - t0) / len - 1, w = 1 / 3 - x * x;
    bow += d * w;
    bowW += w * w;
  }
  bow = (bow / bowW).abs();
  if (worst > len * 0.045 + 0.6 || f.rms > len * 0.018 + 0.4 || bow > len * 0.036 + 0.3 || back > len * 0.03) return null;
  // 끝에 붙은 것이 갈고리보다 크면 직선이 아니다
  for (var i = 0; i < n; i++) {
    if ((i < a || i > b) && off(p[i]).abs() > len * 0.1 + 1) return null;
  }

  final ang = u.direction;
  final k = (ang / (math.pi / 4)).round();
  final d = ang - k * math.pi / 4;
  if (d.abs() < (k.isEven ? 4 : 2.5) * _deg) u = Offset.fromDirection(k * math.pi / 4);
  // 무게중심을 지나게 두고 방향만 바꾼다. 끝은 선에서 크게 벗어나지 않은 점 가운데 가장 먼 곳까지
  final side = math.max(near, len * 0.035 + 1);
  var lo = _dot(p[a] - f.c, u), hi = _dot(p[b] - f.c, u);
  for (var i = 0; i < n; i++) {
    if ((i >= a && i <= b) || _cross(u, p[i] - f.c).abs() > side) continue;
    lo = math.min(lo, _dot(p[i] - f.c, u));
    hi = math.max(hi, _dot(p[i] - f.c, u));
  }
  return [f.c + u * lo, f.c + u * hi];
}

// ── 닫힌 도형 ──

/// 시작과 끝이 만나는 획이면 한 바퀴에 해당하는 구간 (덧그린 꼬리는 뺀다).
(int, int)? _loopOf(List<Offset> p, double len) {
  final n = p.length;
  final reach = (n * 0.22).round();
  final step = len / (n - 1);
  var best = double.infinity;
  var bi = 0, bj = n - 1;
  for (var i = 0; i <= reach; i++) {
    for (var j = n - 1; j >= n - 1 - reach; j--) {
      final cost = (p[i] - p[j]).distance + 0.12 * step * (i + n - 1 - j);
      if (cost < best) {
        best = cost;
        bi = i;
        bj = j;
      }
    }
  }
  final gap = (p[bi] - p[bj]).distance;
  if (gap > len * 0.1) return null;
  // 갔던 길을 되짚어 온 것은 고리가 아니다
  var area = 0.0;
  for (var i = bi; i < bj; i++) {
    area += _cross(p[i] - p[bi], p[i + 1] - p[bi]);
  }
  final per = step * (bj - bi);
  if (area.abs() / 2 < per * per * 0.018) return null;
  return (bi, bj);
}

(ShapeKind, List<Offset>)? _closedShape(List<Offset> all, (int, int) loop, double diag) {
  final ring = _resample(all.sublist(loop.$1, loop.$2 + 1), 73)..removeLast();
  final ell = _fitEllipse(all);
  final eE = ell == null ? double.infinity : ell.rms / diag;

  _Poly? poly;
  var bestCost = double.infinity;
  for (final q in _fitPolygons(ring)) {
    if (q.rms > diag * 0.03) continue;
    final cost = math.max(q.rms, diag * 0.004) * math.pow(1.25, q.v.length - 3);
    if (cost < bestCost) {
      bestCost = cost;
      poly = q;
    }
  }
  final eP = poly == null ? double.infinity : poly.rms / diag;

  // 모서리가 있는 쪽인가 둥근 쪽인가 — 둘 다 그럴듯하면 바꾸지 않는다
  if (poly != null && poly.sharp > 0.74 && eP < eE * 0.95) {
    final v = poly.v;
    // 고르지 않은 오각형·육각형은 글자 D 나 찌그러진 동그라미일 때가 많다
    if (v.length > 4) {
      final sure = _isRegular(v) ? poly.sharp > 0.78 && eP < eE * 0.75 : poly.sharp > 0.88 && eP < eE * 0.6;
      if (!sure) return null;
    }
    return switch (v.length) {
      3 => (ShapeKind.triangle, _tidyTriangle(v)),
      4 => _tidyQuad(v),
      5 => (ShapeKind.pentagon, _tidyRegular(v)),
      _ => (ShapeKind.hexagon, _tidyRegular(v)),
    };
  }
  if (ell == null || eE > 0.032 || ell.worst > diag * 0.095) return null;
  if (eP < eE * 0.8 && poly!.sharp > 0.6) return null;
  if (ell.b >= ell.a * 0.86) {
    final c = _fitCircle(all);
    if (c != null) return (ShapeKind.circle, _ellipsePoints(c.c, c.r, c.r, 0));
  }
  if (ell.b < ell.a * 0.12) return null;
  var th = ell.angle;
  final k = (th / (math.pi / 2)).round();
  if ((th - k * math.pi / 2).abs() < 6 * _deg) th = k * math.pi / 2;
  return (ShapeKind.ellipse, _ellipsePoints(ell.c, ell.a, ell.b, th));
}

class _Poly {
  _Poly(this.v, this.rms, this.sharp);
  final List<Offset> v;
  final double rms;

  /// 꺾임이 꼭짓점에 몰려 있는 정도 (1 = 뾰족한 모서리, 원을 다각형으로 본 것이면 0.5 아래).
  final double sharp;
}

/// 고리 [ring] 을 3~6 각형으로 맞춘 후보들. 변마다 최소제곱 직선을 맞추고 이웃한 직선이 만나는
/// 곳을 꼭짓점으로 삼는다 (둥글려진 모서리·시작 자리에 흔들리지 않는다).
List<_Poly> _fitPolygons(List<Offset> ring) {
  final n = ring.length;
  // 무게중심에서 가장 먼 점은 언제나 꼭짓점이다
  final c = _mean(ring);
  var far = 0;
  for (var i = 1; i < n; i++) {
    if ((ring[i] - c).distance > (ring[far] - c).distance) far = i;
  }
  final p = [for (var i = 0; i <= n; i++) ring[(far + i) % n]];
  final cuts = _segment(p, 6, minLen: 5);
  final out = <_Poly>[];
  for (var k = 3; k <= 6; k++) {
    final cut = cuts[k];
    if (cut == null) continue;
    final q = _refinePolygon(ring, [for (var i = 0; i < k; i++) (cut[i] + far) % n]);
    if (q != null) out.add(q);
  }
  return out;
}

_Poly? _refinePolygon(List<Offset> ring, List<int> cut0) {
  final n = ring.length, k = cut0.length;
  var cut = cut0;
  var v = <Offset>[];
  var lines = <_Tls>[];
  for (var round = 0; round < 3; round++) {
    lines = [];
    for (var i = 0; i < k; i++) {
      final a = cut[i];
      var m = (cut[(i + 1) % k] - a) % n;
      if (m < 0) m += n;
      if (m < 4) return null;
      final skip = math.max(1, (m * 0.14).round());
      lines.add(_Tls.of([for (var j = skip; j <= m - skip; j++) ring[(a + j) % n]]));
    }
    v = [];
    for (var i = 0; i < k; i++) {
      final x = _meet(lines[(i + k - 1) % k], lines[i]);
      if (x == null) return null;
      v.add(x);
    }
    // 새 꼭짓점에 가장 가까운 점으로 자른 자리를 옮긴다
    final next = <int>[];
    for (var i = 0; i < k; i++) {
      var best = cut[i];
      for (var d = -6; d <= 6; d++) {
        final j = (cut[i] + d + n) % n;
        if ((ring[j] - v[i]).distance < (ring[best] - v[i]).distance) best = j;
      }
      next.add(best);
    }
    cut = next;
  }

  // 볼록하고, 변이 너무 짧지 않고, 꺾임이 또렷해야 한다
  var per = 0.0;
  for (var i = 0; i < k; i++) {
    per += (v[(i + 1) % k] - v[i]).distance;
  }
  var sign = 0.0, total = 0.0, sharp = 0.0, dull = 1.0;
  for (var i = 0; i < k; i++) {
    final e0 = v[i] - v[(i + k - 1) % k], e1 = v[(i + 1) % k] - v[i];
    if (e1.distance < per * (k <= 4 ? 0.07 : 0.08)) return null;
    final turn = _angle(e0, e1);
    if (sign == 0) sign = turn.sign;
    if (turn * sign < (k <= 4 ? 22 : 28) * _deg) return null;
    total += turn;
    // 꼭짓점 앞뒤 3% 사이에서 실제로 꺾인 각
    final j = cut[i];
    Offset at(int d) => ring[(j + d + 2 * n) % n];
    final real = _angle(at(-2) - at(-6), at(6) - at(2));
    final s = math.min(1.0, real / turn);
    sharp += s;
    dull = math.min(dull, s);
  }
  if ((total.abs() - 2 * math.pi).abs() > 0.2) return null;

  var ss = 0.0, worst = 0.0;
  for (final q in ring) {
    final d = _distToRing(q, v);
    ss += d * d;
    worst = math.max(worst, d);
  }
  if (worst > per * 0.04 + 1) return null;
  // 시작·끝이 겹친 모서리 하나는 뭉개질 수 있어 가장 무딘 것은 뺀다
  return _Poly(v, math.sqrt(ss / n), (sharp - dull) / (k - 1));
}

// ── 다각형 다듬기 ──

List<Offset> _tidyTriangle(List<Offset> t) {
  var v = t;
  // 한 각이 직각에 가까우면 직각으로
  for (var i = 0; i < 3; i++) {
    final p = v[i], a = v[(i + 2) % 3] - p, b = v[(i + 1) % 3] - p;
    final ang = _angle(a, b);
    final d = ang.abs() - math.pi / 2;
    if (d.abs() > 5.5 * _deg) continue;
    // 두 변을 반씩 돌리고, 가운데 자리는 그대로
    final half = d / 2 * ang.sign;
    final out = [...v];
    out[(i + 2) % 3] = p + _rot(a, half);
    out[(i + 1) % 3] = p + _rot(b, -half);
    final shift = _mean(v) - _mean(out);
    return _level([for (final o in out) o + shift]);
  }
  final s = [for (var i = 0; i < 3; i++) (v[(i + 1) % 3] - v[i]).distance];
  final lo = s.reduce(math.min), hi = s.reduce(math.max);
  if (hi - lo < hi * 0.09) return _level(_regular(v));
  // 이등변: 밑변의 수직이등분선 위로 꼭대기를 옮긴다
  for (var i = 0; i < 3; i++) {
    final l = s[(i + 2) % 3], r = s[i]; // 꼭짓점 i 의 양옆 변
    if ((l - r).abs() > math.max(l, r) * 0.05) continue;
    final a = v[(i + 1) % 3], b = v[(i + 2) % 3];
    final u = (b - a) / (b - a).distance;
    final m = (a + b) / 2;
    v = [...v];
    v[i] = v[i] - u * _dot(v[i] - m, u);
    break;
  }
  return _level(v);
}

(ShapeKind, List<Offset>) _tidyQuad(List<Offset> v) {
  final e = [for (var i = 0; i < 4; i++) v[(i + 1) % 4] - v[i]];
  // 직각에서 벗어난 정도를 평행사변형 꼴(+-+-)과 사다리꼴 꼴(++--)로 나눠 본다.
  // 네모를 삐뚤게 그린 것은 어느 쪽으로도 크게 쏠리지 않는다.
  final sg = _angle(e[0], e[1]).sign;
  final d = [for (var i = 0; i < 4; i++) _angle(e[(i + 3) % 4], e[i]) * sg - math.pi / 2];
  final skew = (d[0] - d[1] + d[2] - d[3]).abs() / 4;
  final trapA = (d[0] + d[1] - d[2] - d[3]).abs() / 4, trapB = (d[0] - d[1] - d[2] + d[3]).abs() / 4;
  final worst = d.fold<double>(0, (a, x) => math.max(a, x.abs()));
  if (skew < 7.5 * _deg && trapA < 7.5 * _deg && trapB < 7.5 * _deg && worst < 18 * _deg) {
    return (ShapeKind.rectangle, _rectangle(v, e));
  }

  final p0 = _angle(e[0], -e[2]).abs(), p1 = _angle(e[1], -e[3]).abs(); // 마주 보는 변의 각
  if (p0 < 11 * _deg && p1 < 11 * _deg) {
    // 평행사변형: 마주 보는 변을 평균 낸다
    var a = (e[0] - e[2]) / 2, b = (e[1] - e[3]) / 2;
    final la = a.distance, lb = b.distance;
    if ((la - lb).abs() < math.max(la, lb) * 0.08) {
      a = a / la * ((la + lb) / 2); // 마름모
      b = b / lb * ((la + lb) / 2);
    }
    final c = _mean(v);
    return (ShapeKind.quadrilateral, _level([c - (a + b) / 2, c + (a - b) / 2, c + (a + b) / 2, c + (b - a) / 2]));
  }
  if (math.min(p0, p1) < 8 * _deg) {
    // 사다리꼴: 평행한 두 변을 같은 방향으로 (각 변의 가운데는 그대로)
    final i = p0 < p1 ? 0 : 1;
    final dir = e[i] - e[i + 2];
    final u = dir / dir.distance;
    final m0 = (v[i] + v[i + 1]) / 2, m1 = (v[i + 2] + v[(i + 3) % 4]) / 2;
    final h0 = e[i].distance / 2, h1 = e[i + 2].distance / 2;
    var out = [m0 - u * h0, m0 + u * h0, m1 + u * h1, m1 - u * h1];
    final slip = _dot(m1 - m0, u);
    if (slip.abs() < (h0 + h1) * 0.06) {
      out = [out[0] + u * (slip / 2), out[1] + u * (slip / 2), out[2] - u * (slip / 2), out[3] - u * (slip / 2)];
    }
    return (ShapeKind.quadrilateral, _level(out, base: 0));
  }
  return (ShapeKind.quadrilateral, _level(v));
}

List<Offset> _rectangle(List<Offset> v, List<Offset> e) {
  // 변 방향의 평균 (직각이라 90° 단위로 겹쳐 놓고 평균)
  var s = 0.0, c = 0.0;
  for (final x in e) {
    s += math.sin(4 * x.direction) * x.distance;
    c += math.cos(4 * x.direction) * x.distance;
  }
  var th = math.atan2(s, c) / 4;
  if (th.abs() < 6 * _deg) th = 0;
  final m = _mean(v);
  var u = Offset(math.cos(th), math.sin(th)), w = Offset(-math.sin(th), math.cos(th));
  if (_dot(e[0], u).abs() < _dot(e[0], w).abs()) (u, w) = (w, u);
  var hu = (_dot(e[0], u).abs() + _dot(e[2], u).abs()) / 4, hw = (_dot(e[1], w).abs() + _dot(e[3], w).abs()) / 4;
  if ((hu - hw).abs() <= math.max(hu, hw) * 0.09) hu = hw = (hu + hw) / 2;
  // 손으로 그린 순서와 방향을 지킨다
  if (_dot(e[0], u) < 0) u = -u;
  if (_dot(e[1], w) < 0) w = -w;
  return [m - u * hu - w * hw, m + u * hu - w * hw, m + u * hu + w * hw, m - u * hu + w * hw];
}

/// 변과 각이 고른가 (정오각형·정육각형을 그리려던 것인가).
bool _isRegular(List<Offset> v) {
  final k = v.length;
  final e = [for (var i = 0; i < k; i++) v[(i + 1) % k] - v[i]];
  final mean = e.fold<double>(0, (a, x) => a + x.distance) / k;
  for (var i = 0; i < k; i++) {
    if ((e[i].distance - mean).abs() > mean * 0.24) return false;
    if ((_angle(e[(i + k - 1) % k], e[i]).abs() - 2 * math.pi / k).abs() > 15 * _deg) return false;
  }
  return true;
}

List<Offset> _tidyRegular(List<Offset> v) => _level(_isRegular(v) ? _regular(v) : v);

/// 꼭짓점들에 가장 잘 맞는 정다각형 (중심·반지름·방향을 최소제곱으로).
List<Offset> _regular(List<Offset> v) {
  final k = v.length;
  final c = _mean(v);
  final sg = _cross(v[1] - v[0], v[2] - v[1]).sign;
  var z = Offset.zero;
  for (var i = 0; i < k; i++) {
    z += _rot(v[i] - c, -sg * 2 * math.pi * i / k);
  }
  z = z / k.toDouble();
  return [for (var i = 0; i < k; i++) c + _rot(z, sg * 2 * math.pi * i / k)];
}

/// 한 변(정하지 않으면 가장 긴 쪽부터)이 수평·수직에서 5° 안쪽이면 도형 전체를 돌려 반듯하게 놓는다.
List<Offset> _level(List<Offset> v, {int? base}) {
  final order = [for (var i = 0; i < v.length; i++) i]
    ..sort((a, b) => (v[(b + 1) % v.length] - v[b]).distance.compareTo((v[(a + 1) % v.length] - v[a]).distance));
  for (final i in base != null ? [base] : order) {
    final a = (v[(i + 1) % v.length] - v[i]).direction;
    final r = a - (a / (math.pi / 2)).round() * math.pi / 2;
    if (r.abs() > 5 * _deg) continue;
    final c = _mean(v);
    return [for (final p in v) c + _rot(p - c, -r)];
  }
  return v;
}

// ── 화살표 ──

/// 한 획으로 그린 화살표: 곧은 자루 끝에서 되돌아 양쪽 날개. [꼬리, 끝, 날개, 끝, 날개].
List<Offset>? _fitArrow(List<Offset> p) {
  final n = p.length;
  // 자루가 끝나는 곳: 처음으로 크게 되꺾이는 자리
  var tip = -1;
  for (var i = (n * 0.28).round(); i < n - 5; i++) {
    final a = p[i] - p[i - 5], b = p[i + 4] - p[i];
    if (_angle(a, b).abs() > 95 * _deg) {
      tip = i;
      break;
    }
  }
  if (tip < 0) return null;
  // 꺾임이 가장 날카로운 곳으로 조금 옮긴다
  final u0 = p[tip] - p[tip ~/ 3];
  for (var i = tip; i < math.min(n - 1, tip + 6); i++) {
    if (_dot(p[i] - p[tip], u0) > 0) tip = i;
  }
  final skip = math.max(1, (tip * 0.05).round());
  final f = _Tls.of(p, skip, tip - skip);
  var u = f.dir;
  if (_dot(p[tip] - p[0], u) < 0) u = -u;
  final shaft = _dot(p[tip] - p[0], u);
  if (shaft < 1) return null;
  for (var i = skip; i <= tip - skip; i++) {
    if (_cross(u, p[i] - f.c).abs() > shaft * 0.05 + 0.6) return null;
  }
  final end = f.c + u * _dot(p[tip] - f.c, u);

  // 날개: 끝에서 뒤쪽으로 양옆에 하나씩
  Offset? one, two;
  var left = 0.0, right = 0.0, walk = 0.0;
  for (var i = tip; i < n; i++) {
    final q = p[i] - end;
    final s = _cross(u, q);
    if (s > left) {
      left = s;
      one = q;
    }
    if (-s > right) {
      right = -s;
      two = q;
    }
    if (i > tip) walk += (p[i] - p[i - 1]).distance;
  }
  if (one == null || two == null) return null;
  final l1 = one.distance, l2 = two.distance;
  final a1 = _angle(-u, one).abs(), a2 = _angle(-u, two).abs();
  if (math.max(l1, l2) > shaft * 0.55 || math.min(l1, l2) < shaft * 0.05) return null;
  if (math.max(l1, l2) > math.min(l1, l2) * 2.4) return null;
  if (math.min(a1, a2) < 10 * _deg || math.max(a1, a2) > 78 * _deg) return null;
  // 날개를 잇는 길이가 맞아야 한다: 되돌아왔다 가거나(l1·2+l2), 곧장 건너가거나
  final first = (p[tip + (n - tip) ~/ 3] - end);
  final f1 = _cross(u, first) > 0 ? l1 : l2;
  final back = f1 + l1 + l2, across = f1 + (one - two).distance;
  bool fits(double w) => walk > w * 0.72 && walk < w * 1.3;
  if (!fits(back) && !fits(across)) return null;
  // 끝난 자리가 두 번째 날개여야 한다
  final last = p[n - 1] - end;
  if (math.min((last - one).distance, (last - two).distance) > math.max(l1, l2) * 0.45) return null;

  final k = (u.direction / (math.pi / 4)).round();
  final d = u.direction - k * math.pi / 4;
  if (d.abs() < (k.isEven ? 4 : 2.5) * _deg) u = Offset.fromDirection(k * math.pi / 4);
  final tail = f.c + u * _dot(p[0] - f.c, u), t = f.c + u * _dot(p[tip] - f.c, u);
  final wing = ((a1 + a2) / 2).clamp(20 * _deg, 45 * _deg), l = (l1 + l2) / 2;
  return [tail, t, t + _rot(-u, wing) * l, t, t + _rot(-u, -wing) * l];
}

// ── 열린 모양: 꺾은선·호·포물선·사인·곡선 ──

(ShapeKind, List<Offset>)? _openShape(List<Offset> p, double len, double diag) {
  final smooth = List<double>.filled(16, double.infinity); // 조절점 수마다 곡선이 벗어난 정도
  final sp = _fitSpline(p, diag, smooth);
  final poly = _fitPolyline(p, len, diag);
  // 자유도가 비슷한 곡선보다 꺾은선이 더 잘 맞아야 꺾은선이다 (사인·포물선을 꺾지 않는다)
  final arc = _fitArc(p, diag);
  final par = _fitParabola(p, diag);
  final sin = _fitSine(p, diag);
  if (poly != null) {
    bool rounder(_Fit? f) => f != null && f.rms < math.max(poly.rms * 1.25, diag * 0.009);
    if (poly.rms < smooth[poly.pts.length + 2] && !rounder(arc) && !rounder(par) && !rounder(sin)) {
      return (ShapeKind.polyline, _tidyPolyline(poly.pts));
    }
  }
  if (sin != null) return (ShapeKind.sine, sin.pts);
  if (sp == null) return null;
  // 이름 있는 곡선은 매끈한 곡선만큼 잘 맞을 때만 (비슷한 것을 억지로 바꾸지 않는다)
  final cap = math.min(math.max(diag * 0.0045, smooth[6] * 1.5), diag * 0.02);
  // 반 바퀴쯤 돈 호는 다른 곡선과 헷갈리지 않으니 조금 찌그러져도 호로 본다
  if (arc != null && arc.sweep > 150 * _deg && arc.rms < diag * 0.013 && (par == null || arc.rms < par.rms * 0.7)) {
    return (ShapeKind.arc, arc.pts);
  }
  if (arc != null && arc.rms <= cap && (par == null || arc.rms <= par.rms)) return (ShapeKind.arc, arc.pts);
  if (par != null && par.rms <= cap) return (ShapeKind.parabola, par.pts);
  // 곡선이 따라가지 못한 모서리가 있으면 매끈한 곡선이 아니다
  for (var i = 8; i + 8 < p.length; i++) {
    double turn(List<Offset> q) {
      Offset o(int d) => _along(q, (i + d) / (p.length - 1) * (q.length - 1));
      return _angle(o(-1) - o(-5), o(5) - o(1));
    }

    if ((turn(p) - turn(sp.pts)).abs() > 30 * _deg) return null;
  }
  return (ShapeKind.curve, sp.pts);
}

class _Fit {
  _Fit(this.pts, this.rms, {this.sweep = 0});
  final List<Offset> pts;
  final double rms;

  /// 호가 돌아간 각.
  final double sweep;
}

_Fit? _fitPolyline(List<Offset> p, double len, double diag) {
  final n = p.length;
  final cuts = _segment(p, 6, minLen: 5);
  _Fit? best;
  var bestCost = double.infinity;
  for (var k = 2; k <= 6; k++) {
    var cut = cuts[k];
    if (cut == null) continue;
    var v = <Offset>[];
    var ok = true;
    for (var round = 0; round < 3 && ok; round++) {
      final lines = <_Tls>[];
      for (var i = 0; i < k; i++) {
        final m = cut![i + 1] - cut[i];
        if (m < 4) {
          ok = false;
          break;
        }
        final skip = math.max(1, (m * 0.14).round());
        lines.add(_Tls.of(p, cut[i] + skip, cut[i + 1] - skip));
      }
      if (!ok) break;
      v = [lines.first.project(p.first)];
      for (var i = 1; i < k; i++) {
        final x = _meet(lines[i - 1], lines[i]);
        if (x == null || (x - p[cut![i]]).distance > (round < 2 ? diag * 0.12 : diag * 0.028 + 1)) {
          ok = false;
          break;
        }
        v.add(x);
      }
      if (!ok) break;
      v.add(lines.last.project(p.last));
      final next = [...cut!];
      for (var i = 1; i < k; i++) {
        for (var j = math.max(1, cut[i] - 5); j <= math.min(n - 2, cut[i] + 5); j++) {
          if ((p[j] - v[i]).distance < (p[next[i]] - v[i]).distance) next[i] = j;
        }
      }
      cut = next;
    }
    if (!ok) continue;
    var sharp = 1.0;
    for (var i = 0; i < k && ok; i++) {
      if ((v[i + 1] - v[i]).distance < len * 0.07) ok = false;
      if (i == 0) continue;
      final turn = _angle(v[i] - v[i - 1], v[i + 1] - v[i]);
      if (turn.abs() < 20 * _deg) ok = false;
      // 짧은 쪽 변의 3할 안에서 꺾임이 거의 끝나야 모서리다 (둥근 봉우리는 서서히 돈다)
      final j = cut![i];
      final h = math.min(j - cut[i - 1], cut[i + 1] - j);
      final lo = math.max(1.0, h * 0.06), hi = math.max(3.5, h * 0.3);
      final real = _angle(_along(p, j - lo) - _along(p, j - hi), _along(p, j + hi) - _along(p, j + lo));
      sharp = math.min(sharp, real / turn);
    }
    if (!ok) continue;
    var ss = 0.0, worst = 0.0;
    for (final q in p) {
      var d = double.infinity;
      for (var i = 0; i < k; i++) {
        d = math.min(d, distToSegment(q, v[i], v[i + 1]));
      }
      ss += d * d;
      worst = math.max(worst, d);
    }
    final rms = math.sqrt(ss / n);
    if (rms > diag * 0.024 || worst > diag * 0.065) continue;
    // 덜 맞을수록 모서리가 더 또렷해야 한다 (가파른 S 자 곡선을 꺾지 않게)
    if (sharp < 0.72 + math.max(0, rms / diag - 0.006) * 22) continue;
    final cost = math.max(rms, diag * 0.004) * math.pow(1.25, k);
    if (cost < bestCost) {
      bestCost = cost;
      best = _Fit(v, rms);
    }
  }
  return best;
}

/// 꺾은선: 거의 수평·수직인 변은 꼭 수평·수직으로, 한 번 꺾은 선이 직각에 가까우면 직각으로.
List<Offset> _tidyPolyline(List<Offset> v) {
  final n = v.length;
  if (n == 3) {
    final a = v[0] - v[1], b = v[2] - v[1];
    final ang = _angle(a, b);
    final d = ang.abs() - math.pi / 2;
    if (d.abs() < 6 * _deg) {
      v = [v[1] + _rot(a, d / 2 * ang.sign), v[1], v[1] + _rot(b, -d / 2 * ang.sign)];
      final r = (v[2] - v[1]).direction;
      final off = r - (r / (math.pi / 2)).round() * math.pi / 2;
      if (off.abs() < 5 * _deg) v = [for (final p in v) v[1] + _rot(p - v[1], -off)];
      return v;
    }
  }
  final xs = [for (final p in v) p.dx], ys = [for (final p in v) p.dy];
  void join(List<double> c, int i) {
    // 이어진 같은 방향의 변끼리는 한 줄로
    c[i] = c[i + 1] = (c[i] + c[i + 1]) / 2;
  }

  for (var i = 0; i + 1 < n; i++) {
    final e = v[i + 1] - v[i];
    if (e.dy.abs() < e.dx.abs() * math.tan(4 * _deg)) join(ys, i);
    if (e.dx.abs() < e.dy.abs() * math.tan(4 * _deg)) join(xs, i);
  }
  return [for (var i = 0; i < n; i++) Offset(xs[i], ys[i])];
}

_Fit? _fitArc(List<Offset> p, double diag) {
  final c = _fitCircle(p);
  if (c == null || c.r > diag * 6) return null;
  // 중심에서 본 각을 이어 붙여 돌아간 만큼을 잰다
  var a0 = (p.first - c.c).direction, prev = a0, sum = 0.0;
  for (final q in p.skip(1)) {
    final a = (q - c.c).direction;
    final d = _wrap(a - prev);
    sum += d;
    prev = a;
  }
  if (sum.abs() < 25 * _deg || sum.abs() > 345 * _deg) return null;
  var sweep = sum;
  if ((sweep.abs() - math.pi).abs() < 6 * _deg) {
    // 반원에 가까우면 꼭 반원으로
    a0 -= (sweep.sign * math.pi - sweep) / 2;
    sweep = sweep.sign * math.pi;
  }
  final steps = (sweep.abs() / (3.75 * _deg)).ceil().clamp(12, 96);
  return _Fit([
    for (var i = 0; i <= steps; i++) c.c + Offset.fromDirection(a0 + sweep * i / steps, c.r),
  ], c.rms, sweep: sweep.abs());
}

/// 축이 세로(y = ax²+bx+c) 또는 가로인 포물선. 꼭짓점이 획 안에 있을 때만.
_Fit? _fitParabola(List<Offset> p, double diag) {
  _Fit? best;
  for (final flip in [false, true]) {
    final q = flip ? [for (final o in p) Offset(o.dy, o.dx)] : p;
    final x0 = q.first.dx, x1 = q.last.dx;
    final dir = (x1 - x0).sign;
    if ((x1 - x0).abs() < diag * 0.15) continue;
    var back = 0.0;
    for (var i = 1; i < q.length; i++) {
      back = math.max(back, (q[i - 1].dx - q[i].dx) * dir);
    }
    if (back > diag * 0.012) continue;
    final m = (x0 + x1) / 2, h = (x1 - x0).abs() / 2;
    var co = [0.0, 0.0, 0.0];
    // 가파른 팔에서는 세로 오차가 부풀므로, 선에 수직인 거리로 보이게 무게를 다시 준다
    for (var round = 0; round < 6; round++) {
      final a = List.generate(3, (_) => Float64List(4));
      for (final o in q) {
        final t = (o.dx - m) / h;
        final s = round == 0 ? 0.0 : (2 * co[2] * t + co[1]) / h;
        final w = 1 / (1 + s * s);
        final row = [1.0, t, t * t];
        for (var i = 0; i < 3; i++) {
          for (var j = 0; j < 3; j++) {
            a[i][j] += w * row[i] * row[j];
          }
          a[i][3] += w * row[i] * o.dy;
        }
      }
      final sol = _solve(a);
      if (sol == null) break;
      co = sol;
    }
    if (co[2].abs() < 1e-6) continue;
    final top = -co[1] / (2 * co[2]);
    if (top.abs() > 0.7) continue; // 꼭짓점이 한쪽 끝이면 포물선이라고 우기지 않는다
    double f(double t) => co[0] + co[1] * t + co[2] * t * t;
    var ss = 0.0;
    for (final o in q) {
      final t = (o.dx - m) / h;
      final s = (2 * co[2] * t + co[1]) / h;
      final d = (o.dy - f(t)) / math.sqrt(1 + s * s);
      ss += d * d;
    }
    final rms = math.sqrt(ss / q.length);
    if (best != null && best.rms <= rms) continue;
    // 긴 팔에도 점이 고르게 놓이도록 길이로 다시 나눈다
    final dense = [
      for (var i = 0; i <= 160; i++) Offset(m + h * dir * (i / 80 - 1), f(dir * (i / 80 - 1))),
    ];
    final even = _resample(dense, 49);
    best = _Fit([for (final o in even) flip ? Offset(o.dy, o.dx) : o], rms);
  }
  return best;
}

/// 가로로 이어지는 사인꼴 (봉우리·골이 둘 이상).
_Fit? _fitSine(List<Offset> p, double diag) {
  final smooth = [
    for (var i = 0; i < p.length; i++)
      () {
        final w = math.min(3, math.min(i, p.length - 1 - i));
        return _mean(p.sublist(i - w, i + w + 1));
      }(),
  ];
  final dir = (p.last.dx - p.first.dx).sign;
  for (var i = 1; i < smooth.length; i++) {
    if ((smooth[i].dx - smooth[i - 1].dx) * dir < -diag * 0.006) return null;
  }
  final ext = <Offset>[];
  for (var i = 1; i < smooth.length - 1; i++) {
    final a = smooth[i].dy - smooth[i - 1].dy, b = smooth[i + 1].dy - smooth[i].dy;
    if (a * b < 0 && (ext.isEmpty || (smooth[i].dy - ext.last.dy).abs() > diag * 0.03)) ext.add(smooth[i]);
  }
  if (ext.length < 2) return null;
  final half = (ext.last.dx - ext.first.dx) / (ext.length - 1);
  if (half.abs() < 1) return null;
  final ys = [for (final e in ext) e.dy];
  final amp = (ys.reduce(math.max) - ys.reduce(math.min)) / 2;
  final sgn = ext[0].dy > ext[1].dy ? 1.0 : -1.0;
  // y = c + A·cos(ω(x - x₀)) , 매개변수 [c, A, 반주기, x₀, 기울기]
  var q = [(ys.reduce(math.max) + ys.reduce(math.min)) / 2, amp * sgn, half.abs(), ext[0].dx, 0.0];
  double y(List<double> q, double x) => q[0] + q[1] * math.cos(math.pi * (x - q[3]) / q[2]) + q[4] * (x - q[3]);
  double res(List<double> q, Offset o) {
    final s = -q[1] * math.pi / q[2] * math.sin(math.pi * (o.dx - q[3]) / q[2]) + q[4];
    return (o.dy - y(q, o.dx)) / math.sqrt(1 + s * s);
  }

  q = _leastSquares(q, p, res, [diag, diag, diag, diag, 1], 14);
  if (q[4].abs() > 0.09) return null; // 기울어진 물결은 사인이 아니라 그린 대로
  q[4] = 0;
  q = _leastSquares(q, p, res, [diag, diag, diag, diag, 0], 10);
  var ss = 0.0, worst = 0.0;
  for (final o in p) {
    final d = res(q, o);
    ss += d * d;
    worst = math.max(worst, d.abs());
  }
  final rms = math.sqrt(ss / p.length);
  final a = q[1].abs();
  if ((p.last.dx - p.first.dx).abs() < q[2] * 1.7) return null; // 한 주기가 안 되면 사인이라 하지 않는다
  // 아주 가파른 물결은 그래프가 아니라 지우려고 그은 지그재그다
  if (a * math.pi / q[2] > 4.5) return null;
  if (rms > math.min(a * 0.16, diag * 0.024) || worst > a * 0.5) return null;
  final x0 = p.first.dx, x1 = p.last.dx;
  final dense = [for (var i = 0; i <= 400; i++) Offset(x0 + (x1 - x0) * i / 400, y(q, x0 + (x1 - x0) * i / 400))];
  final periods = (x1 - x0).abs() / q[2] / 2;
  return _Fit(_resample(dense, (periods * 36).ceil().clamp(48, 200)), rms);
}

/// 손떨림만 없앤 곡선: 3차 스플라인의 마디를 필요한 만큼만 늘려, 그린 선에서 거의 벗어나지 않는
/// 가장 단순한 곡선을 찾는다. 너무 복잡하거나 모서리가 있으면 null.
_Fit? _fitSpline(List<Offset> p, double diag, List<double> rmsOf) {
  final n = p.length;
  // 그래프처럼 한쪽으로만 나아가거나, 크게 감기지 않는 곡선만
  var turn = 0.0;
  for (var i = 6; i + 6 < n; i += 3) {
    turn += _angle(p[i] - p[i - 6], p[i + 6] - p[i]).abs() / 2;
  }
  double backOf(double Function(Offset) f) {
    final dir = (f(p.last) - f(p.first)).sign;
    var top = f(p.first) * dir, back = 0.0;
    for (final o in p) {
      top = math.max(top, f(o) * dir);
      back = math.max(back, top - f(o) * dir);
    }
    return back;
  }

  final graph = math.min(backOf((o) => o.dx), backOf((o) => o.dy)) < diag * 0.03;
  if (!graph && turn > 400 * _deg) return null;
  if (!graph && _crossesItself(p)) return null;

  _Fit? best;
  for (var m = 4; m <= 15; m++) {
    final spans = m - 3;
    final a = List.generate(m, (_) => Float64List(m)), bx = Float64List(m), by = Float64List(m);
    final b = Float64List(4);
    int basis(double s) {
      final x = s * spans;
      final k = math.min(spans - 1, x.floor());
      final t = x - k, r = 1 - t;
      b[0] = r * r * r / 6;
      b[1] = (3 * t * t * t - 6 * t * t + 4) / 6;
      b[2] = (-3 * t * t * t + 3 * t * t + 3 * t + 1) / 6;
      b[3] = t * t * t / 6;
      return k;
    }

    for (var i = 0; i < n; i++) {
      final k = basis(i / (n - 1));
      for (var r = 0; r < 4; r++) {
        for (var c = 0; c < 4; c++) {
          a[k + r][k + c] += b[r] * b[c];
        }
        bx[k + r] += b[r] * p[i].dx;
        by[k + r] += b[r] * p[i].dy;
      }
    }
    List<double>? solve(Float64List rhs) =>
        _solve([for (var i = 0; i < m; i++) Float64List(m + 1)..setRange(0, m, a[i])..[m] = rhs[i]]);
    final cx = solve(bx), cy = solve(by);
    if (cx == null || cy == null) return null;
    Offset at(double s) {
      final k = basis(s);
      var x = 0.0, y = 0.0;
      for (var r = 0; r < 4; r++) {
        x += b[r] * cx[k + r];
        y += b[r] * cy[k + r];
      }
      return Offset(x, y);
    }

    var ss = 0.0, worst = 0.0;
    for (var i = 0; i < n; i++) {
      final d = (at(i / (n - 1)) - p[i]).distance;
      ss += d * d;
      worst = math.max(worst, d);
    }
    final rms = math.sqrt(ss / n);
    rmsOf[m] = rms;
    if (best != null) {
      if (m > 9) break; // 꺾은선과 견줄 만큼은 봤다
      continue;
    }
    if (rms <= diag * 0.0075 + 0.25 && worst <= diag * 0.022 + 0.5) {
      final out = math.max(48, spans * 12);
      best = _Fit([for (var i = 0; i <= out; i++) at(i / out)], rms);
    }
  }
  return best;
}

bool _crossesItself(List<Offset> p) {
  final q = [for (var i = 0; i < p.length; i += 2) p[i]];
  for (var i = 0; i + 1 < q.length; i++) {
    for (var j = i + 2; j + 1 < q.length; j++) {
      final a = q[i], b = q[i + 1], c = q[j], d = q[j + 1];
      if (_cross(b - a, c - a) * _cross(b - a, d - a) < 0 && _cross(d - c, a - c) * _cross(d - c, b - c) < 0) return true;
    }
  }
  return false;
}

// ───────────────────────── 셈 도우미 ─────────────────────────

double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;
double _cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;

/// [a] 에서 [b] 로 도는 각 (−π ~ π).
double _angle(Offset a, Offset b) => math.atan2(_cross(a, b), _dot(a, b));

Offset _rot(Offset v, double a) {
  final c = math.cos(a), s = math.sin(a);
  return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
}

double _wrap(double a) => a - 2 * math.pi * (a / (2 * math.pi)).round();

Offset _mean(List<Offset> v) => v.fold<Offset>(Offset.zero, (a, b) => a + b) / v.length.toDouble();

Rect _boundsOf(List<Offset> os) {
  var l = os.first.dx, r = l, t = os.first.dy, b = t;
  for (final o in os) {
    l = math.min(l, o.dx);
    r = math.max(r, o.dx);
    t = math.min(t, o.dy);
    b = math.max(b, o.dy);
  }
  return Rect.fromLTRB(l, t, r, b);
}

double _length(List<Offset> p) {
  var d = 0.0;
  for (var i = 1; i < p.length; i++) {
    d += (p[i] - p[i - 1]).distance;
  }
  return d;
}

/// 잔떨림과, 멈춘 자리에 몰린 점을 걷어 낸다: 조금씩 나아간 점들을 한 점으로 평균 낸다.
List<Offset> _clean(List<InkPoint> pts, Rect box) {
  final bin = (box.longestSide * 0.012).clamp(1.2, 7.0);
  final hold = (box.longestSide * 0.022).clamp(2.8, 6.0);
  final n = pts.length;
  // 멈춘 자리의 가운데: 마지막 몇 점의 평균을 잡고, 그 둘레에 머문 점들로 다시 평균 낸다
  var rest = _mean([for (var i = math.max(0, n - 4); i < n; i++) pts[i].offset]);
  var b = n - 1;
  for (var round = 0; round < 2; round++) {
    b = n - 1;
    var sum = Offset.zero, miss = 0;
    var count = 0;
    for (var i = n - 1; i > 0 && miss < 3; i--) {
      if ((pts[i].offset - rest).distance < hold) {
        b = i;
        miss = 0;
        sum += pts[i].offset;
        count++;
      } else {
        miss++;
      }
    }
    if (count > 6) rest = sum / count.toDouble();
  }
  final end = n - b > 6 ? rest : pts.last.offset;

  final out = <Offset>[pts.first.offset];
  var from = pts.first.offset;
  var sum = Offset.zero;
  var count = 0;
  for (var i = 1; i < b; i++) {
    final o = pts[i].offset;
    if (count > 0 && (o - from).distance >= bin) {
      out.add(sum / count.toDouble());
      sum = Offset.zero;
      count = 0;
    }
    if (count == 0) from = o;
    sum += o;
    count++;
  }
  if (count > 0) out.add(sum / count.toDouble());
  while (out.length > 2 && (out.last - end).distance < bin) {
    out.removeLast();
  }
  out.add(end);
  return out;
}

/// 펜을 대고 뗄 때 생긴 갈고리를 양 끝에서 잘라 낸다.
List<Offset> _unhook(List<Offset> path, double len) {
  final reach = math.min(len * 0.07, 14.0);
  List<Offset> trim(List<Offset> p) {
    var walked = 0.0;
    var cut = 0;
    for (var i = 1; i + 1 < p.length; i++) {
      walked += (p[i] - p[i - 1]).distance;
      if (walked > reach) break;
      // 이 점 뒤로 가는 방향과 비교해 크게 꺾였으면 앞쪽은 갈고리
      var j = i + 1;
      while (j + 1 < p.length && (p[j] - p[i]).distance < reach * 0.7) {
        j++;
      }
      if (_angle(p[i] - p[0], p[j] - p[i]).abs() > 50 * _deg) cut = i;
    }
    return cut == 0 ? p : p.sublist(cut);
  }

  return trim(trim(path).reversed.toList()).reversed.toList();
}

/// 길이를 고르게 나눈 [n] 개의 점.
List<Offset> _resample(List<Offset> p, int n) {
  final len = _length(p);
  final out = <Offset>[p.first];
  var i = 1;
  var walked = 0.0;
  for (var k = 1; k < n - 1; k++) {
    final want = len * k / (n - 1);
    while (i < p.length - 1 && walked + (p[i] - p[i - 1]).distance < want) {
      walked += (p[i] - p[i - 1]).distance;
      i++;
    }
    final d = (p[i] - p[i - 1]).distance;
    out.add(d < 1e-9 ? p[i] : Offset.lerp(p[i - 1], p[i], ((want - walked) / d).clamp(0.0, 1.0))!);
  }
  out.add(p.last);
  return out;
}

/// [p] 의 [x] 번째 (소수 가능) 점.
Offset _along(List<Offset> p, double x) {
  final t = x.clamp(0.0, p.length - 1.0);
  final k = math.min(p.length - 2, t.floor());
  return Offset.lerp(p[k], p[k + 1], t - k)!;
}

/// 점들에 수직 거리로 맞춘 직선 (전체 최소제곱).
class _Tls {
  _Tls(this.c, this.dir, this.rms);
  final Offset c, dir;
  final double rms;

  static _Tls of(List<Offset> p, [int from = 0, int? to]) {
    final last = to ?? p.length - 1;
    var x = 0.0, y = 0.0;
    for (var i = from; i <= last; i++) {
      x += p[i].dx;
      y += p[i].dy;
    }
    final n = last - from + 1;
    x /= n;
    y /= n;
    var xx = 0.0, yy = 0.0, xy = 0.0;
    for (var i = from; i <= last; i++) {
      final a = p[i].dx - x, b = p[i].dy - y;
      xx += a * a;
      yy += b * b;
      xy += a * b;
    }
    final th = math.atan2(2 * xy, xx - yy) / 2;
    final low = (xx + yy - math.sqrt((xx - yy) * (xx - yy) + 4 * xy * xy)) / 2;
    return _Tls(Offset(x, y), Offset(math.cos(th), math.sin(th)), math.sqrt(math.max(0, low) / n));
  }

  Offset project(Offset p) => c + dir * _dot(p - c, dir);
}

/// 두 직선이 만나는 점 (거의 평행이면 null).
Offset? _meet(_Tls a, _Tls b) {
  final d = _cross(a.dir, b.dir);
  if (d.abs() < 0.17) return null;
  return a.c + a.dir * (_cross(b.c - a.c, b.dir) / d);
}

double _distToRing(Offset p, List<Offset> v) {
  var best = double.infinity;
  for (var i = 0; i < v.length; i++) {
    best = math.min(best, distToSegment(p, v[i], v[(i + 1) % v.length]));
  }
  return best;
}

/// 점들을 곧은 조각 1…[most] 개로 나누는 가장 좋은 자리 (동적 계획법).
/// 돌려주는 목록의 k 번째 = 조각 k 개일 때 자른 자리 (0 과 끝을 포함해 k+1 개).
List<List<int>?> _segment(List<Offset> p, int most, {required int minLen}) {
  final n = p.length;
  final o = p.first;
  final sx = Float64List(n + 1), sy = Float64List(n + 1), sxx = Float64List(n + 1);
  final syy = Float64List(n + 1), sxy = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    final x = p[i].dx - o.dx, y = p[i].dy - o.dy;
    sx[i + 1] = sx[i] + x;
    sy[i + 1] = sy[i] + y;
    sxx[i + 1] = sxx[i] + x * x;
    syy[i + 1] = syy[i] + y * y;
    sxy[i + 1] = sxy[i] + x * y;
  }
  double cost(int i, int j) {
    final m = (j - i + 1).toDouble();
    final x = sx[j + 1] - sx[i], y = sy[j + 1] - sy[i];
    final a = sxx[j + 1] - sxx[i] - x * x / m, b = syy[j + 1] - syy[i] - y * y / m;
    final c = sxy[j + 1] - sxy[i] - x * y / m;
    return math.max(0, (a + b - math.sqrt((a - b) * (a - b) + 4 * c * c)) / 2);
  }

  final best = List.generate(most + 1, (_) => Float64List(n)..fillRange(0, n, double.infinity));
  final from = List.generate(most + 1, (_) => Int32List(n));
  for (var j = minLen; j < n; j++) {
    best[1][j] = cost(0, j);
  }
  for (var i = minLen; i < n; i++) {
    for (var j = i + minLen; j < n; j++) {
      final c = cost(i, j);
      for (var k = 2; k <= most; k++) {
        final t = best[k - 1][i] + c;
        if (t < best[k][j]) {
          best[k][j] = t;
          from[k][j] = i;
        }
      }
    }
  }
  return [
    for (var k = 0; k <= most; k++)
      if (k == 0 || !best[k][n - 1].isFinite)
        null
      else
        () {
          final cut = <int>[n - 1];
          var j = n - 1;
          for (var q = k; q > 1; q--) {
            j = from[q][j];
            cut.add(j);
          }
          cut.add(0);
          return cut.reversed.toList();
        }(),
  ];
}

/// 연립방정식 (마지막 열이 오른쪽 변). 풀 수 없으면 null.
List<double>? _solve(List<Float64List> a) {
  final n = a.length;
  for (var i = 0; i < n; i++) {
    var piv = i;
    for (var r = i + 1; r < n; r++) {
      if (a[r][i].abs() > a[piv][i].abs()) piv = r;
    }
    if (a[piv][i].abs() < 1e-12) return null;
    final t = a[i];
    a[i] = a[piv];
    a[piv] = t;
    for (var r = i + 1; r < n; r++) {
      final f = a[r][i] / a[i][i];
      if (f == 0) continue;
      for (var c = i; c <= n; c++) {
        a[r][c] -= f * a[i][c];
      }
    }
  }
  final x = List<double>.filled(n, 0);
  for (var i = n - 1; i >= 0; i--) {
    var s = a[i][n];
    for (var c = i + 1; c < n; c++) {
      s -= a[i][c] * x[c];
    }
    x[i] = s / a[i][i];
  }
  return x;
}

/// 비선형 최소제곱 (레벤버그–마쿼트). [unit] 은 매개변수마다의 크기 — 0 이면 고정한다.
List<double> _leastSquares(List<double> start, List<Offset> p, double Function(List<double>, Offset) res,
    List<double> unit, int rounds) {
  final free = [for (var i = 0; i < unit.length; i++) if (unit[i] > 0) i];
  final m = free.length;
  double total(List<double> q) {
    var s = 0.0;
    for (final o in p) {
      final r = res(q, o);
      s += r * r;
    }
    return s.isFinite ? s : double.infinity;
  }

  var q = [...start];
  var err = total(q);
  var damp = 1e-3;
  final row = Float64List(m);
  for (var round = 0; round < rounds; round++) {
    final a = List.generate(m, (_) => Float64List(m + 1));
    final near = [
      for (final i in free) [...q]..[i] += unit[i] * 1e-5,
    ];
    for (final o in p) {
      final r = res(q, o);
      for (var i = 0; i < m; i++) {
        row[i] = (res(near[i], o) - r) / 1e-5;
      }
      for (var i = 0; i < m; i++) {
        for (var j = 0; j < m; j++) {
          a[i][j] += row[i] * row[j];
        }
        a[i][m] -= row[i] * r;
      }
    }
    var moved = false;
    for (var attempt = 0; attempt < 5; attempt++) {
      final d = _solve([
        for (var i = 0; i < m; i++) Float64List.fromList(a[i])..[i] = a[i][i] * (1 + damp) + 1e-12,
      ]);
      if (d == null) return q;
      final t = [...q];
      for (var i = 0; i < m; i++) {
        t[free[i]] += d[i] * unit[free[i]];
      }
      final e = total(t);
      if (e < err) {
        moved = err - e > err * 1e-6;
        q = t;
        err = e;
        damp *= 0.2;
        break;
      }
      damp *= 8;
    }
    if (!moved) break;
  }
  return q;
}

class _Circle {
  _Circle(this.c, this.r, this.rms);
  final Offset c;
  final double r, rms;
}

_Circle? _fitCircle(List<Offset> p) {
  // 대수적으로 먼저 풀고 (x²+y²+Dx+Ey+F=0), 실제 거리로 다듬는다
  final m = _mean(p);
  final a = List.generate(3, (_) => Float64List(4));
  for (final o in p) {
    final x = o.dx - m.dx, y = o.dy - m.dy, z = -(x * x + y * y);
    final row = [x, y, 1.0];
    for (var i = 0; i < 3; i++) {
      for (var j = 0; j < 3; j++) {
        a[i][j] += row[i] * row[j];
      }
      a[i][3] += row[i] * z;
    }
  }
  final s = _solve(a);
  if (s == null) return null;
  final cx = -s[0] / 2, cy = -s[1] / 2, r2 = cx * cx + cy * cy - s[2];
  if (r2 <= 0 || !r2.isFinite) return null;
  final r = math.sqrt(r2);
  double res(List<double> q, Offset o) =>
      math.sqrt((o.dx - q[0]) * (o.dx - q[0]) + (o.dy - q[1]) * (o.dy - q[1])) - q[2];
  final q = _leastSquares([m.dx + cx, m.dy + cy, r], p, res, [r, r, r], 8);
  var ss = 0.0;
  for (final o in p) {
    final d = res(q, o);
    ss += d * d;
  }
  return _Circle(Offset(q[0], q[1]), q[2].abs(), math.sqrt(ss / p.length));
}

class _Ellipse {
  _Ellipse(this.c, this.a, this.b, this.angle, this.rms, this.worst);
  final Offset c;
  final double a, b, angle, rms, worst;
}

/// 기울어진 것까지 점에 맞춘 타원 (a ≥ b).
_Ellipse? _fitEllipse(List<Offset> p) {
  final m = _mean(p);
  var xx = 0.0, yy = 0.0, xy = 0.0;
  for (final o in p) {
    final x = o.dx - m.dx, y = o.dy - m.dy;
    xx += x * x;
    yy += y * y;
    xy += x * y;
  }
  final n = p.length;
  final root = math.sqrt((xx - yy) * (xx - yy) + 4 * xy * xy);
  final big = math.sqrt((xx + yy + root) / n), small = math.sqrt(math.max(1e-6, (xx + yy - root) / n));
  if (big < 1e-3) return null;
  // 매개변수: 중심, ln a, ln b, 각
  double res(List<double> q, Offset o) {
    final c = math.cos(q[4]), s = math.sin(q[4]);
    final x = o.dx - q[0], y = o.dy - q[1];
    final u = x * c + y * s, v = y * c - x * s;
    final ia = math.exp(-2 * q[2]), ib = math.exp(-2 * q[3]);
    final f = u * u * ia + v * v * ib - 1;
    final g = 2 * math.sqrt(u * u * ia * ia + v * v * ib * ib);
    // 아주 가운데 가까운 점은 기울기가 0 이라 튀지 않게
    return f / math.max(g, 1 / math.exp(math.max(q[2], q[3])));
  }

  final q = _leastSquares(
      [m.dx, m.dy, math.log(big), math.log(math.max(small, big * 0.05)), math.atan2(2 * xy, xx - yy) / 2],
      p,
      res,
      [big, big, 1, 1, 1],
      16);
  var ss = 0.0, worst = 0.0;
  for (final o in p) {
    final d = res(q, o).abs();
    ss += d * d;
    worst = math.max(worst, d);
  }
  var a = math.exp(q[2]), b = math.exp(q[3]), th = q[4];
  if (!a.isFinite || !b.isFinite || !ss.isFinite || a > big * 6 || b > big * 6) return null;
  if (a < b) {
    (a, b) = (b, a);
    th += math.pi / 2;
  }
  return _Ellipse(Offset(q[0], q[1]), a, b, _wrap(2 * th) / 2, math.sqrt(ss / n), worst);
}

List<Offset> _ellipsePoints(Offset c, double a, double b, double th) {
  const steps = 72;
  final u = Offset(math.cos(th), math.sin(th)), w = Offset(-math.sin(th), math.cos(th));
  return [
    for (var i = 0; i < steps; i++)
      c + u * (a * math.cos(2 * math.pi * i / steps)) + w * (b * math.sin(2 * math.pi * i / steps)),
  ];
}
