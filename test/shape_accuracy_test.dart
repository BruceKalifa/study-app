import 'dart:math' as math;
import 'dart:ui';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/ink/shape_snap.dart';

import 'support/hand_drawn.dart';

/// 확인용 시드. 문턱값을 고를 때는 쓰지 않은 표본이다 (조정은 1000 번대 시드로 했다).
const _seed = 900000;

List<HandSample> _samples(String name, int n) => [
      for (var i = 0; i < n; i++) Hand(_seed + i * 131 + Hand.shapeNames.indexOf(name) * 100003).shape(name),
    ];

void _draw(InkController c, List<InkPoint> pts) {
  c.pointerDown(pts.first.offset, 0.5, timeMs: 0);
  for (final p in pts.skip(1)) {
    c.pointerMove(p.offset, 0.5, timeMs: p.t);
  }
}

/// 직선 [a]-[b] 를 [n] 점으로.
List<InkPoint> _line(Offset a, Offset b, {int n = 30}) =>
    [for (var i = 0; i <= n; i++) InkPoint(a.dx + (b.dx - a.dx) * i / n, a.dy + (b.dy - a.dy) * i / n, 0.5, i * 6)];

void main() {
  group('합성 손그림으로 잰 정확도 (확인용 시드)', () {
    // 종류마다 이만큼은 알아본다. 자유 곡선은 호와 구별되지 않는 표본이 섞여 있다.
    const least = {'꺾은선': 0.80, '호': 0.86, '자유 곡선': 0.72, '화살표': 0.92};
    for (final name in Hand.shapeNames) {
      test('$name 알아보기', () {
        const n = 60;
        var ok = 0;
        final err = <double>[];
        for (final s in _samples(name, n)) {
          final r = snapShape(s.pts);
          if (r == null || !s.accept.contains(r.kind)) continue;
          ok++;
          final t = s.truth;
          var box = Rect.fromCircle(center: t.first, radius: 0);
          for (final o in t) {
            box = box.expandToInclude(Rect.fromCircle(center: o, radius: 0));
          }
          final out = [for (final p in r.points) p.offset];
          err.add(pathError(r.kind == ShapeKind.arrow ? out.sublist(0, 2) : out, t) / box.longestSide);
        }
        err.sort();
        expect(ok / n, greaterThanOrEqualTo(least[name] ?? 0.95));
        expect(err[err.length ~/ 2], lessThan(0.016), reason: '그리려던 모양에서 벗어난 정도 (긴 변의 비율, 가운뎃값)');
      });
    }

    test('글씨는 멈춰도 도형이 되지 않는다 — 어느 확대 배율에서나', () {
      final flat = {'ㅡ', '−', '='}; // 분수 줄과 모양이 같다 — 아래에서 따로
      var n = 0, short = 0, long = 0;
      var k = 0;
      for (final name in Hand.glyphs.keys) {
        for (final scale in [0.4, 0.8, 1.3, 2.5]) {
          for (var i = 0; i < 12; i++) {
            final h = Hand(_seed * 7 + k++ * 977);
            final s = h.glyph(name, heightPx: h.logU(26, 95), viewScale: scale);
            if (flat.contains(name)) continue;
            n++;
            if (snapHeld(s.pts, viewScale: scale) != null) short++;
            if (snapHeld(s.pts, viewScale: scale, heldMs: kLongHoldMs) != null) long++;
          }
        }
      }
      expect(short / n, lessThan(0.002), reason: '보통 멈춤');
      expect(long / n, lessThan(0.01), reason: '길게 멈춤');
    });

    test('분수 줄은 길면 보통 멈춤, 짧으면 길게 멈춤으로 곧게 펴진다', () {
      var wide = 0, small = 0, smallShort = 0;
      const n = 60;
      for (var i = 0; i < n; i++) {
        final scale = [0.4, 0.8, 1.3, 2.5][i % 4];
        final h = Hand(_seed * 3 + i * 991);
        if (snapHeld(h.bar(px: h.u(95, 260), viewScale: scale).pts, viewScale: scale)?.kind == ShapeKind.line) wide++;
        final s = h.bar(px: h.u(45, 80), viewScale: scale).pts;
        if (snapHeld(s, viewScale: scale) != null) smallShort++;
        if (snapHeld(s, viewScale: scale, heldMs: kLongHoldMs)?.kind == ShapeKind.line) small++;
      }
      expect(wide / n, greaterThan(0.95));
      expect(small / n, greaterThan(0.85));
      expect(smallShort, 0);
    });

    test('한 획을 맞추는 데 몇 ms 를 넘지 않는다', () {
      final all = [for (final name in Hand.shapeNames) ..._samples(name, 10)];
      for (final s in all) {
        snapShape(s.pts);
      }
      final sw = Stopwatch()..start();
      for (final s in all) {
        snapShape(s.pts);
      }
      expect(sw.elapsedMicroseconds / all.length, lessThan(5000));
    });
  });

  group('도형 다듬기', () {
    test('직선은 끝의 갈고리를 버리고 전체 점에 맞춘다', () {
      final pts = [
        const InkPoint(96, 206, 0.5, 0), // 시작 갈고리
        for (final p in _line(const Offset(100, 200), const Offset(400, 290))) InkPoint(p.x, p.y, 0.5, p.t + 5),
        const InkPoint(396, 296, 0.5, 200), // 끝 갈고리
        const InkPoint(392, 299, 0.5, 205),
      ];
      final s = snapShape(pts)!;
      expect(s.kind, ShapeKind.line);
      final d = s.points.last.offset - s.points.first.offset;
      expect(d.direction * 180 / math.pi, closeTo(math.atan2(90, 300) * 180 / math.pi, 0.4));
    });

    test('기울어진 선을 억지로 수평으로 눕히지 않는다', () {
      Offset d(List<InkPoint> p) => p.last.offset - p.first.offset;
      expect(d(snapShape(_line(const Offset(100, 200), const Offset(400, 210)))!.points).dy, closeTo(0, 1e-6));
      expect(d(snapShape(_line(const Offset(100, 200), const Offset(400, 236)))!.points).dy, closeTo(36, 1));
      final diag = d(snapShape(_line(const Offset(100, 200), const Offset(300, 406)))!.points);
      expect(diag.dx, closeTo(diag.dy, 1e-6));
    });

    test('다각형의 변은 종이에서도 곧고 모서리는 뾰족하다', () {
      final v = const [Offset(100, 100), Offset(400, 100), Offset(400, 300), Offset(100, 300)];
      final path = Hand.dense([...v, v.first], 6);
      final s = snapShape([for (var i = 0; i < path.length; i++) InkPoint(path[i].dx, path[i].dy, 0.5, i * 5)])!;
      final ink = [for (final p in s.ink) p.offset];
      // 획은 캣멀–롬 곡선으로 그려진다 — 그 곡선이 네모에서 벗어나지 않아야 한다
      final ring = [for (final p in s.points) p.offset];
      for (var i = 0; i + 1 < ink.length; i++) {
        final a = ink[math.max(0, i - 1)], b = ink[i], c = ink[i + 1], d = ink[math.min(ink.length - 1, i + 2)];
        for (final t in [0.25, 0.5, 0.75]) {
          final q = (b * 2 + (c - a) * t + (a * 2 - b * 5 + c * 4 - d) * (t * t) + (b * 3 - a - c * 3 + d) * (t * t * t)) * 0.5;
          expect(distToPath(q, ring), lessThan(0.35));
        }
      }
      for (final c in ring) {
        expect(ink.any((o) => (o - c).distance < 1e-6), isTrue);
      }
    });

    test('이름과 토씨', () {
      expect(shapeNameTo(ShapeKind.circle), '원으로');
      expect(shapeNameTo(ShapeKind.arc), '호로');
      expect(shapeNameTo(ShapeKind.arrow), '화살표로');
      expect(shapeNameTo(ShapeKind.sine), '사인 곡선으로');
      for (final k in ShapeKind.values) {
        expect(shapeName(k), isNotEmpty);
      }
    });
  });

  group('멈춰서 맞추기', () {
    test('글씨만 한 획은 더 오래 멈춰야 한다', () {
      fakeAsync((fa) {
        final c = InkController();
        _draw(c, _line(const Offset(100, 100), const Offset(160, 102)));
        fa.elapse(const Duration(milliseconds: 900));
        expect(c.active!.points.length, greaterThan(20), reason: '650ms 로는 그대로');
        fa.elapse(const Duration(milliseconds: 500));
        expect(c.active!.points, hasLength(2), reason: '일부러 오래 멈추면 곧게');
        c.pointerUp();
        expect(c.lastSnap.value, ShapeKind.line);
        c.undoShapeSnap();
        expect(c.strokes.single.points.length, greaterThan(20), reason: '직선도 되돌릴 수 있다');
        c.dispose();
      });
    });

    test('화면에서의 크기로 가른다 — 확대해서 쓴 글씨, 축소해서 그린 도형', () {
      fakeAsync((fa) {
        List<InkPoint> circle(double r) => [
              for (var i = 0; i <= 60; i++)
                InkPoint(300 + r * math.cos(i * math.pi / 30), 300 + r * math.sin(i * math.pi / 30), 0.5, i * 6)
            ];
        ShapeKind? held(double r, double scale) {
          final c = InkController()..viewScale = scale;
          _draw(c, circle(r));
          fa.elapse(const Duration(seconds: 2));
          c.pointerUp();
          final k = c.lastSnap.value;
          c.dispose();
          return k;
        }

        expect(held(80, 0.4), isNull, reason: '접은 화면에서 64px 로 쓴 0');
        expect(held(80, 1), ShapeKind.circle);
        expect(held(30, 2.5), ShapeKind.circle, reason: '확대해서 150px 로 그린 원');
      });
    });

    test('맞춘 뒤 끌면 직선의 끝이 펜을 따라오고, 수평 근처에서 부드럽게 붙는다', () {
      fakeAsync((fa) {
        final c = InkController();
        _draw(c, _line(const Offset(100, 300), const Offset(400, 200)));
        fa.elapse(const Duration(milliseconds: 700));
        c.pointerMove(const Offset(402, 201), 0.5); // 떨림
        expect((c.active!.points.last.offset - const Offset(400, 200)).distance, lessThan(1.5));
        c.pointerMove(const Offset(480, 180), 0.5);
        expect((c.active!.points.last.offset - const Offset(480, 180)).distance, lessThan(0.01));
        c.pointerMove(const Offset(480, 306), 0.5);
        expect(c.active!.points.last.y, closeTo(c.active!.points.first.y, 1e-6), reason: '1° 어긋난 것은 수평');
        // 각이 갑자기 튀지 않는다
        var prev = 0.0;
        for (var y = 300.0; y < 380; y += 1) {
          c.pointerMove(Offset(480, y), 0.5);
          final v = c.active!.points.last.offset - c.active!.points.first.offset;
          expect((v.direction - prev).abs(), lessThan(0.6 * math.pi / 180));
          prev = v.direction;
        }
        c.pointerUp();
        c.dispose();
      });
    });

    test('원은 끌면 가운데를 두고 커지고, 다시 되돌리면 손그림이 나온다', () {
      fakeAsync((fa) {
        final c = InkController();
        final path = [
          for (var i = 0; i <= 60; i++)
            InkPoint(500 + 100 * math.cos(i * math.pi / 30), 500 + 100 * math.sin(i * math.pi / 30), 0.5, i * 6)
        ];
        _draw(c, path);
        fa.elapse(const Duration(milliseconds: 700));
        expect(c.active!.bounds.width, closeTo(200, 10));
        c.pointerMove(const Offset(705, 500), 0.5);
        expect(c.active!.bounds.deflate(c.active!.width).width, closeTo(400, 4));
        expect((c.active!.bounds.center - const Offset(500, 500)).distance, lessThan(1.5));
        c.pointerUp();
        expect(c.lastSnap.value, ShapeKind.circle);
        c.undoShapeSnap();
        expect(c.strokes.single.points, hasLength(61));
        c.dispose();
      });
    });

    test('맞춘 획은 필압이 한 값이고(렌더러가 고른 굵기로 그린다) 펜 종류를 그대로 둔다', () {
      fakeAsync((fa) {
        final kinds = <ShapeKind>{};
        for (final name in Hand.shapeNames) {
          final c = InkController(settings: InkSettings(penKind: PenKind.brush));
          final pts = Hand(41).shape(name, size: 260).pts;
          c.pointerDown(pts.first.offset, 0.3, timeMs: 0);
          for (final p in pts.skip(1)) {
            c.pointerMove(p.offset, p.p, timeMs: p.t);
          }
          fa.elapse(const Duration(seconds: 2));
          c.pointerMove(pts.last.offset + const Offset(40, 25), 0.9);
          c.pointerUp(pos: pts.last.offset + const Offset(41, 25));
          final k = c.lastSnap.value;
          if (k != null) {
            kinds.add(k);
            final s = c.strokes.single;
            expect({for (final p in s.points) p.p}, hasLength(1), reason: name);
            expect(s.pen, PenKind.brush);
            expect(s.points.first.t, 0);
            expect(InkStroke.isCutEnd(s.points), isFalse);
          }
          c.dispose();
        }
        expect(kinds.length, greaterThan(8));
      });
    });

    test('도형 맞추기를 끄면 직선만 맞춘다', () {
      final circle = [
        for (var i = 0; i <= 60; i++)
          InkPoint(500 + 100 * math.cos(i * math.pi / 30), 500 + 100 * math.sin(i * math.pi / 30), 0.5, i * 6)
      ];
      expect(snapHeld(circle, shapes: false), isNull);
      expect(snapHeld(_line(const Offset(0, 0), const Offset(200, 3)), shapes: false)!.kind, ShapeKind.line);
    });
  });
}
