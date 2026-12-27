import 'dart:math' as math;
import 'dart:ui';

import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/ink/shape_snap.dart';

/// 시드를 고정한 합성 손그림. 실제 S펜 손글씨가 아니라 흉내 낸 것이다 — 흔들림의 크기와
/// 모양은 가정이므로, 여기서 잰 수치는 "고치기 전과 후의 비교"로만 읽는다.
class HandSample {
  HandSample(this.name, this.pts, {this.accept = const {}, this.truth = const [], this.corners = const [], this.closed = false, this.center, this.radius, this.angle});

  final String name;
  final List<InkPoint> pts;

  /// 이 종류로 알아보면 맞은 것.
  final Set<ShapeKind> accept;

  /// 그리려던 모양 (흔들리기 전).
  final List<Offset> truth;
  final List<Offset> corners;
  final bool closed;
  final Offset? center;
  final double? radius;

  /// 직선의 방향.
  final double? angle;
}

class Hand {
  Hand(int seed, {this.rough = 1}) : r = math.Random(seed);
  final math.Random r;

  /// 흔들림 배율 (1 = 보통, 1.5 = 거칠게 쓰는 손).
  final double rough;

  double u(double a, double b) => a + (b - a) * r.nextDouble();
  double logU(double a, double b) => math.exp(u(math.log(a), math.log(b)));
  bool chance(double p) => r.nextDouble() < p;
  double gauss() {
    final a = math.max(1e-12, r.nextDouble()), b = r.nextDouble();
    return math.sqrt(-2 * math.log(a)) * math.cos(2 * math.pi * b);
  }

  Offset _rot(Offset v, double a) =>
      Offset(v.dx * math.cos(a) - v.dy * math.sin(a), v.dx * math.sin(a) + v.dy * math.cos(a));

  static double lengthOf(List<Offset> p) {
    var d = 0.0;
    for (var i = 1; i < p.length; i++) {
      d += (p[i] - p[i - 1]).distance;
    }
    return d;
  }

  static List<Offset> dense(List<Offset> p, double step) {
    final out = <Offset>[p.first];
    for (var i = 1; i < p.length; i++) {
      final n = math.max(1, ((p[i] - p[i - 1]).distance / step).ceil());
      for (var k = 1; k <= n; k++) {
        out.add(Offset.lerp(p[i - 1], p[i], k / n)!);
      }
    }
    return out;
  }

  /// [ideal] 을 손으로 그린 것처럼: 모서리 둥글림, 느린 흔들림, 잔떨림, 빠르기 변화, 시작·끝
  /// 갈고리, 마지막에 멈춘 자리에 몰린 점.
  List<InkPoint> draw(List<Offset> ideal, {double wobble = 1, bool hooks = true, double round = 1}) {
    final len = lengthOf(ideal);
    final b = _box(ideal);
    final size = math.sqrt(b.width * b.width + b.height * b.height);
    final step = math.max(0.4, len / 900);
    var p = dense(ideal, step);
    // 모서리 둥글림
    final rad = (u(0.004, 0.022) * size * round / step).round();
    if (rad > 0) {
      final q = p;
      p = [
        for (var i = 0; i < q.length; i++)
          () {
            final w = math.min(rad, math.min(i, q.length - 1 - i));
            var s = Offset.zero;
            for (var k = -w; k <= w; k++) {
              s += q[i + k];
            }
            return s / (2.0 * w + 1);
          }(),
      ];
    }
    // 느린 흔들림: 길이를 따라 몇 번 출렁이는 어긋남
    final amp = size * u(0.004, 0.012) * rough * wobble;
    final waves = [
      for (var i = 0; i < 4; i++)
        (f: u(0.4, 4.5) * math.max(1.0, len / size / 2), ax: gauss(), ay: gauss(), ph: u(0, 6.3)),
    ];
    final n = p.length;
    p = [
      for (var i = 0; i < n; i++)
        () {
          var d = Offset.zero;
          for (final w in waves) {
            final s = math.sin(w.f * 2 * math.pi * i / n + w.ph);
            d += Offset(w.ax * s, w.ay * s) * (amp / 2);
          }
          return p[i] + d;
        }(),
    ];
    if (hooks && chance(0.45)) {
      Offset hook(Offset end, Offset inner) {
        final d = inner - end;
        final back = d / math.max(1e-6, d.distance);
        return end + _rot(back, (chance(0.5) ? 1 : -1) * u(0.5, 1.9)) * (math.min(size * 0.05, u(3, 9)) * rough);
      }

      final k = math.min(n - 1, 12);
      if (chance(0.6)) p = [hook(p.first, p[k]), ...p];
      if (chance(0.6)) p = [...p, hook(p.last, p[p.length - 1 - k])];
      p = dense(p, step);
    }
    // 빠르기: 4~8ms 마다 한 점, 시작·끝·구부러진 곳에서 느리다
    final speed = size * logU(0.0012, 0.006); // 단위/ms
    final dt = chance(0.5) ? 4 : 8;
    final tremor = u(0.15, 0.55) * rough;
    final out = <InkPoint>[];
    var pos = 0.0, t = 0;
    var arx = 0.0, ary = 0.0;
    final pace = u(0, 6.3), pf = u(2, 7);
    void put(Offset o) {
      arx = arx * 0.6 + gauss() * tremor * 0.8;
      ary = ary * 0.6 + gauss() * tremor * 0.8;
      final q = Offset(o.dx + arx, o.dy + ary);
      if (out.isNotEmpty && (out.last.offset - q).distance < 0.35) return;
      out.add(InkPoint(q.dx, q.dy, (0.45 + 0.1 * math.sin(t / 90) + gauss() * 0.02).clamp(0.1, 1.0), t));
    }

    while (pos < p.length - 1) {
      final i = pos.floor();
      put(p[i]);
      final f = pos / p.length;
      final a = p[math.max(0, i - 14)], c = p[i], d = p[math.min(p.length - 1, i + 14)];
      final v1 = c - a, v2 = d - c;
      final bend = v1.distance < 1e-6 || v2.distance < 1e-6
          ? 0.0
          : math.atan2(v1.dx * v2.dy - v1.dy * v2.dx, v1.dx * v2.dx + v1.dy * v2.dy).abs();
      final v = speed *
          (0.35 + 0.65 * math.sin(math.pi * (0.06 + 0.88 * f))) *
          (1 + 0.35 * math.sin(pf * 2 * math.pi * f + pace)) /
          (1 + 2.2 * bend);
      pos += math.max(0.02, v * dt / step);
      t += dt;
    }
    put(p.last);
    // 멈춘 자리
    final rest = 3 + r.nextInt(28);
    var o = p.last;
    for (var i = 0; i < rest; i++) {
      o = p.last + Offset(gauss(), gauss()) * (0.7 * rough);
      t += dt;
      put(o);
    }
    return out;
  }

  static Rect _box(List<Offset> p) {
    var l = p.first.dx, rr = l, t = p.first.dy, b = t;
    for (final o in p) {
      l = math.min(l, o.dx);
      rr = math.max(rr, o.dx);
      t = math.min(t, o.dy);
      b = math.max(b, o.dy);
    }
    return Rect.fromLTRB(l, t, rr, b);
  }

  /// 닫힌 길을 아무 데서나 시작해, 조금 못 미치거나 지나치게 그리고, 방향도 섞는다.
  List<Offset> _goAround(List<Offset> ring, {bool atCorner = false}) {
    var p = dense([...ring, ring.first], math.max(0.4, lengthOf(ring) / 700))..removeLast();
    if (chance(0.5)) p = p.reversed.toList();
    final n = p.length;
    var s = r.nextInt(n);
    if (atCorner && chance(0.7)) {
      var best = double.infinity;
      final c = ring[r.nextInt(ring.length)];
      for (var i = 0; i < n; i++) {
        final d = (p[i] - c).distance;
        if (d < best) {
          best = d;
          s = i;
        }
      }
    }
    final m = n + (n * u(-0.045, 0.06)).round();
    return [for (var i = 0; i <= m; i++) p[(s + i) % n]];
  }

  /// 손은 크기·비율·각을 조금씩 틀린다.
  List<Offset> _skewed(List<Offset> p, [double k = 1]) {
    final c = _box(p).center;
    final a = 1 + gauss() * 0.02 * k * rough, b = 1 + gauss() * 0.02 * k * rough, sh = gauss() * 0.018 * k * rough;
    final tilt = gauss() * 0.018 * k * rough;
    return [for (final o in p) c + _rot(Offset((o.dx - c.dx) * a + (o.dy - c.dy) * sh, (o.dy - c.dy) * b), tilt)];
  }

  static const shapeNames = [
    '직선', '원', '타원', '삼각형', '직사각형', '정사각형', '평행사변형', '사다리꼴', '오각형', '육각형',
    '화살표', '호', '꺾은선', '포물선', '사인', '자유 곡선', //
  ];

  /// 한 획으로 그린 도형 하나 ([size] = 긴 쪽 길이).
  HandSample shape(String name, {double? size}) {
    final s = size ?? logU(60, 600);
    final c = Offset(u(350, 650), u(350, 650));
    List<Offset> place(List<Offset> unit, double a) {
      final b = _box(unit);
      final k = s / math.max(b.width, b.height);
      return [for (final o in unit) c + _rot((o - b.center) * k, a)];
    }

    HandSample poly(List<Offset> unit, Set<ShapeKind> ok, {bool turn = true}) {
      final v = place(unit, turn ? (chance(0.5) ? 0 : u(-math.pi, math.pi)) : 0);
      // 꼭짓점마다 따로 조금 어긋난다
      final off = [for (final o in _skewed(v)) o + Offset(gauss(), gauss()) * (s * 0.008 * rough)];
      return HandSample(name, draw(_goAround(off, atCorner: true)), accept: ok, truth: [...v, v.first], corners: v, closed: true);
    }

    switch (name) {
      case '직선':
        final snapTo = chance(0.5);
        final a = snapTo ? r.nextInt(8) * math.pi / 4 : u(-math.pi, math.pi);
        final d = Offset.fromDirection(a, s / 2);
        final drawn = a + gauss() * 0.016 * rough;
        final e = Offset.fromDirection(drawn, s / 2);
        final n = Offset(-e.dy, e.dx) * (gauss() * 0.02 * rough);
        final path = [for (var i = 0; i <= 40; i++) c + e * (i / 20 - 1) + n * (4 * (i / 40) * (1 - i / 40))];
        return HandSample(name, draw(path), accept: {ShapeKind.line}, truth: [c - d, c + d], corners: [c - d, c + d], angle: a);
      case '원':
        final v = [for (var i = 0; i < 90; i++) c + Offset.fromDirection(i * math.pi / 45, s / 2)];
        return HandSample(name, draw(_goAround(_skewed(v, 1.5)), hooks: chance(0.4)),
            accept: {ShapeKind.circle}, truth: [...v, v.first], closed: true, center: c, radius: s / 2);
      case '타원':
        final q = u(0.3, 0.76), a = chance(0.5) ? 0.0 : u(-math.pi, math.pi);
        final v = [
          for (var i = 0; i < 90; i++)
            c + _rot(Offset(math.cos(i * math.pi / 45) * s / 2, math.sin(i * math.pi / 45) * s / 2 * q), a)
        ];
        return HandSample(name, draw(_goAround(_skewed(v)), hooks: chance(0.4)),
            accept: {ShapeKind.ellipse}, truth: [...v, v.first], closed: true, center: c);
      case '삼각형':
        while (true) {
          final v = [
            Offset(u(0, 0.15), 1),
            Offset(u(0, 1), u(0, 0.45)),
            Offset(u(0.85, 1), 1),
          ];
          var ok = true;
          for (var i = 0; i < 3; i++) {
            final a = v[(i + 1) % 3] - v[i], b = v[(i + 2) % 3] - v[i];
            final g = math.acos((a.dx * b.dx + a.dy * b.dy) / a.distance / b.distance);
            if (g < 0.45) ok = false;
          }
          if (ok) return poly(v, {ShapeKind.triangle});
        }
      case '직사각형':
        final q = u(0.3, 0.82);
        return poly([Offset.zero, const Offset(1, 0), Offset(1, q), Offset(0, q)], {ShapeKind.rectangle});
      case '정사각형':
        return poly(const [Offset.zero, Offset(1, 0), Offset(1, 1), Offset(0, 1)], {ShapeKind.rectangle});
      case '평행사변형':
        final h = u(0.4, 0.8), g = u(0.35, 0.7) * h * (chance(0.5) ? 1 : -1);
        return poly([Offset.zero, const Offset(1, 0), Offset(1 + g, h), Offset(g, h)], {ShapeKind.quadrilateral});
      case '사다리꼴':
        final h = u(0.4, 0.8), a = u(0.15, 0.3), b = u(0.15, 0.3);
        return poly([Offset(a, 0), Offset(1 - b, 0), Offset(1, h), Offset(0, h)], {ShapeKind.quadrilateral});
      case '오각형':
      case '육각형':
        final k = name == '오각형' ? 5 : 6;
        return poly([for (var i = 0; i < k; i++) Offset.fromDirection(-math.pi / 2 + i * 2 * math.pi / k)],
            {k == 5 ? ShapeKind.pentagon : ShapeKind.hexagon});
      case '화살표':
        final a = chance(0.6) ? r.nextInt(8) * math.pi / 4 : u(-math.pi, math.pi);
        final h = math.max(0.1, math.min(0.35, 26 / s)) * u(0.9, 1.4);
        final w = u(0.42, 0.75);
        final v = [
          const Offset(-0.5, 0), const Offset(0.5, 0),
          const Offset(0.5, 0) + Offset.fromDirection(math.pi - w, h * u(0.85, 1.15)),
          if (chance(0.75)) Offset(0.5 + gauss() * 0.01, gauss() * 0.01),
          const Offset(0.5, 0) + Offset.fromDirection(math.pi + w, h * u(0.85, 1.15)),
        ];
        final p = [for (final o in v) c + _rot(o * s, a + gauss() * 0.015)];
        final d = Offset.fromDirection(a, s / 2);
        return HandSample(name, draw(p, hooks: false, round: 0.4), accept: {ShapeKind.arrow}, truth: [c - d, c + d], corners: [c - d, c + d], angle: a);
      case '호':
        final sweep = u(1.0, 4.7) * (chance(0.5) ? 1 : -1), a = u(-math.pi, math.pi);
        final rr = s / 2;
        final v = [for (var i = 0; i <= 80; i++) c + Offset.fromDirection(a + sweep * i / 80, rr)];
        return HandSample(name, draw(_skewed(v)), accept: {ShapeKind.arc}, truth: v, center: c, radius: rr);
      case '꺾은선':
        final k = 2 + r.nextInt(4);
        final v = <Offset>[Offset.zero];
        var dir = u(-0.9, 0.9);
        for (var i = 0; i < k; i++) {
          v.add(v.last + Offset.fromDirection(dir, u(0.6, 1.2)));
          dir = dir > 0 ? u(-1.1, dir - 0.65) : u(dir + 0.65, 1.1);
        }
        final p = place(v, 0);
        return HandSample(name, draw([for (final o in p) o + Offset(gauss(), gauss()) * (s * 0.006)]),
            accept: {ShapeKind.polyline, if (k == 2) ShapeKind.line}, truth: p, corners: p);
      case '포물선':
        final h = u(0.6, 1.6), l = u(-1, -0.65), g = u(0.65, 1), sg = chance(0.5) ? 1.0 : -1.0;
        final v = place([for (var i = 0; i <= 80; i++) () {
          final x = l + (g - l) * i / 80;
          return Offset(x, -sg * h * x * x);
        }()], 0);
        return HandSample(name, draw(_skewed(v, 0.7)), accept: {ShapeKind.parabola, ShapeKind.curve}, truth: v);
      case '사인':
        final periods = u(1, 2.6), h = u(0.1, 0.22), ph = u(0, 6.3);
        final v = place([for (var i = 0; i <= 160; i++) Offset(i / 160, h * math.sin(ph + periods * 2 * math.pi * i / 160))], 0);
        return HandSample(name, draw(_skewed(v, 0.6), wobble: 0.8), accept: {ShapeKind.sine, ShapeKind.curve}, truth: v);
      default:
        // 삼차함수·지수·로그·S자 — 이름은 없지만 매끈한 그래프
        final which = r.nextInt(4);
        final v = place([
          for (var i = 0; i <= 120; i++)
            () {
              final x = i / 120;
              return switch (which) {
                0 => Offset(x, -0.5 * (math.pow(2.5 * x - 1.25, 3) - 1.1 * (2.5 * x - 1.25)).toDouble()),
                1 => Offset(x, -math.exp(3.2 * x) / math.exp(3.2) * 0.9),
                2 => Offset(x, -math.log(0.03 + x) * 0.22),
                _ => Offset(x, -0.7 / (1 + math.exp(-11 * (x - 0.5)))),
              };
            }()
        ], 0);
        return HandSample(name, draw(_skewed(v, 0.6)), accept: {ShapeKind.curve}, truth: v);
    }
  }

  // ───────────────────────── 글씨 ─────────────────────────

  /// 한 획 글씨. 크기는 화면 픽셀 (1 = 보통 글자 높이). [bar] 는 일부러 곧게 펴고 싶은 분수 줄.
  static final Map<String, List<Offset> Function(Hand)> glyphs = {
    'ㅡ': (h) => const [Offset(0, 0), Offset(1, 0)],
    'ㅣ': (h) => const [Offset(0, 0), Offset(0, 1)],
    'ㄱ': (h) => const [Offset(0, 0), Offset(0.8, 0), Offset(0.7, 0.8)],
    'ㄴ': (h) => const [Offset(0, 0), Offset(0, 0.8), Offset(0.8, 0.8)],
    'ㄷ': (h) => const [Offset(0.8, 0), Offset(0, 0), Offset(0, 0.8), Offset(0.85, 0.8)],
    'ㄹ': (h) => const [Offset(0, 0), Offset(.8, 0), Offset(.8, .4), Offset(0, .4), Offset(0, .8), Offset(.85, .8)],
    'ㅁ': (h) => const [Offset(0, 0), Offset(0, .8), Offset(.8, .8), Offset(.8, 0), Offset(0, 0)],
    'ㅅ': (h) => const [Offset(.4, 0), Offset(0, .8), Offset(.4, .25), Offset(.85, .8)],
    'ㅇ': (h) => _arc(const Offset(.4, .4), .4, .4, -math.pi / 2, -2 * math.pi),
    'ㅈ': (h) => const [Offset(0, 0), Offset(.8, 0), Offset(0, .8), Offset(.4, .35), Offset(.85, .8)],
    '0': (h) => _arc(const Offset(.3, .5), .3, .5, -math.pi / 2, -2 * math.pi),
    '1': (h) => const [Offset(0.05, 0), Offset(0, 1)],
    '1(깃)': (h) => const [Offset(0, .25), Offset(.25, 0), Offset(.25, 1)],
    '2': (h) => [..._arc(const Offset(.3, .28), .3, .28, -math.pi, 3.7), const Offset(0, 1), const Offset(.7, 1)],
    '3': (h) => [..._arc(const Offset(.3, .25), .3, .25, -2.6, 4.1), ..._arc(const Offset(.3, .73), .33, .27, -1.5, 4.2)],
    '4': (h) => const [Offset(.45, 0), Offset(0, .65), Offset(.75, .65)],
    '5': (h) => [const Offset(.6, 0), const Offset(.1, 0), const Offset(.05, .42), ..._arc(const Offset(.28, .7), .34, .3, -1.9, 4.4)],
    '6': (h) => [const Offset(.5, 0), const Offset(.12, .45), ..._arc(const Offset(.32, .72), .3, .28, -2.9, -6.2)],
    '7': (h) => const [Offset(0, 0), Offset(.65, 0), Offset(.25, 1)],
    '8': (h) => [for (var i = 0; i <= 40; i++) Offset(.3 + .3 * math.sin(i * math.pi / 10 + .6) * (i < 20 ? 1 : 1), .5 - .5 * math.cos(i * math.pi / 20 + .3))],
    '9': (h) => [..._arc(const Offset(.3, .28), .3, .28, -.4, -6.0), const Offset(.6, .2), const Offset(.5, 1)],
    'a': (h) => [..._arc(const Offset(.3, .3), .3, .3, -.5, -5.9), const Offset(.6, .05), const Offset(.65, .62)],
    'c': (h) => _arc(const Offset(.35, .35), .35, .35, -.7, -4.7),
    'S': (h) => [..._arc(const Offset(.35, .25), .3, .25, -.4, -4.2), ..._arc(const Offset(.35, .74), .33, .26, -1.6, 4.2)],
    'V': (h) => const [Offset(0, 0), Offset(.35, 1), Offset(.7, 0)],
    'L': (h) => const [Offset(0, 0), Offset(0, 1), Offset(.65, 1)],
    'N': (h) => const [Offset(0, 1), Offset(0, 0), Offset(.7, 1), Offset(.7, 0)],
    'M': (h) => const [Offset(0, 1), Offset(.1, 0), Offset(.45, .8), Offset(.8, 0), Offset(.9, 1)],
    'Z': (h) => const [Offset(0, 0), Offset(.7, 0), Offset(0, 1), Offset(.75, 1)],
    'D': (h) => [const Offset(0, 0), const Offset(0, 1), ..._arc(const Offset(0, .5), .65, .5, math.pi / 2, -math.pi)],
    '/': (h) => const [Offset(.55, 0), Offset(0, 1)],
    '−': (h) => const [Offset(0, 0), Offset(.75, 0)],
    '=': (h) => const [Offset(0, 0), Offset(.8, 0)],
    '~': (h) => [for (var i = 0; i <= 30; i++) Offset(i / 30, -.14 * math.sin(i / 30 * 2 * math.pi))],
    '<': (h) => const [Offset(.7, 0), Offset(0, .35), Offset(.7, .7)],
    '△': (h) => const [Offset(.4, 0), Offset(0, .7), Offset(.8, .7), Offset(.4, 0)],
    // 보통 글자보다 큰 기호
    '(': (h) => _arc(const Offset(1.4, .5 * 1.8), 1.4, 1.35, -2.45, -1.38),
    '큰 (': (h) => _arc(const Offset(2.4, 1.4), 2.4, 2.3, -2.45, -1.38),
    '{': (h) => const [Offset(.45, 0), Offset(.22, .15), Offset(.2, .7), Offset(0, .95), Offset(.2, 1.2), Offset(.22, 1.75), Offset(.45, 1.9)],
    '∫': (h) => [..._arc(const Offset(.62, .3), .22, .3, -.3, -2.6), const Offset(.38, 1.2), ..._arc(const Offset(.16, 1.75), .22, .3, .2, 2.5)],
    '큰 ∫': (h) => [for (final o in glyphs['∫']!(h)) o * 1.6],
    '√': (h) => [const Offset(0, .6), const Offset(.12, .5), const Offset(.35, 1.1), const Offset(.7, 0), Offset(.7 + h.u(.6, 1.6), 0)],
    '긴 √': (h) => [const Offset(0, .6), const Offset(.12, .5), const Offset(.35, 1.1), const Offset(.7, 0), Offset(.7 + h.u(2, 6), 0)],
  };

  static List<Offset> _arc(Offset c, double rx, double ry, double from, double sweep) =>
      [for (var i = 0; i <= 30; i++) c + Offset(math.cos(from + sweep * i / 30) * rx, math.sin(from + sweep * i / 30) * ry)];

  /// 화면에서 [heightPx] 크기로 쓴 글씨 한 획을 종이 단위로 ([viewScale] = 종이 1 단위의 화면 픽셀).
  HandSample glyph(String name, {required double heightPx, required double viewScale}) {
    final slant = gauss() * 0.06;
    final path = [
      for (final o in glyphs[name]!(this))
        Offset(o.dx + o.dy * slant + gauss() * 0.02, o.dy + gauss() * 0.02) * heightPx
    ];
    final px = draw(path, round: 1.6);
    return HandSample(name, [for (final p in px) InkPoint(200 + p.x / viewScale, 300 + p.y / viewScale, p.p, p.t)]);
  }

  /// 일부러 멈춰 곧게 펴려는 분수 줄 (화면에서 [px] 길이).
  HandSample bar({required double px, required double viewScale}) {
    final a = gauss() * 0.03;
    final p = draw([Offset.zero, Offset.fromDirection(a, px)]);
    return HandSample('분수 줄', [for (final q in p) InkPoint(200 + q.x / viewScale, 300 + q.y / viewScale, q.p, q.t)],
        accept: {ShapeKind.line});
  }
}

double distToPath(Offset p, List<Offset> path) {
  var best = double.infinity;
  for (var i = 1; i < path.length; i++) {
    best = math.min(best, distToSegment(p, path[i - 1], path[i]));
  }
  return path.length == 1 ? (p - path.first).distance : best;
}

/// 두 길이 서로 벗어난 평균 거리 (양쪽에서 재어 큰 쪽).
double pathError(List<Offset> a, List<Offset> b) {
  double one(List<Offset> from, List<Offset> to) {
    final d = Hand.dense(from, math.max(0.5, Hand.lengthOf(from) / 150));
    return d.fold<double>(0, (s, o) => s + distToPath(o, to)) / d.length;
  }

  return math.max(one(a, b), one(b, a));
}
