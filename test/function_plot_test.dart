import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/ink/function_plot.dart';
import 'package:study_app/ink/ink_model.dart';

const _frame = PlotFrame(origin: Offset(500, 300), scaleX: 80, scaleY: 36);
const _clip = Rect.fromLTRB(100, 150, 900, 450);

List<InkStroke> _plot(String src, {PlotFrame frame = _frame, Rect clip = _clip}) =>
    plotFunction(Expr.parse(src), frame: frame, clip: clip, color: 0xFF000000, width: 3);

double _x(InkPoint p) => (p.x - _frame.origin.dx) / _frame.scaleX;
double _y(InkPoint p) => (_frame.origin.dy - p.y) / _frame.scaleY;

/// 그린 선 위의 점(점 사이의 가운데까지)이 참값에서 벗어난 최대 거리 (px).
double _worst(List<InkStroke> out, double Function(double) f) {
  var worst = 0.0;
  for (final s in out) {
    for (var i = 1; i < s.points.length; i++) {
      final a = s.points[i - 1], b = s.points[i];
      final m = Offset((a.x + b.x) / 2, (a.y + b.y) / 2);
      // 가운데 점에서 곡선까지의 거리를 둘레에서 찾는다
      var best = double.infinity;
      for (var k = -40; k <= 40; k++) {
        final x = m.dx + k * 0.05;
        final y = 300 - f((x - 500) / 80) * 36;
        if (y.isFinite) best = math.min(best, (Offset(x, y) - m).distance);
      }
      worst = math.max(worst, best);
    }
  }
  return worst;
}

void main() {
  group('함수 그래프의 정확도', () {
    test('곡선이 참값에서 0.3px 넘게 벗어나지 않는다', () {
      final cases = <String, double Function(double)>{
        'x^2 - 2x': (x) => x * x - 2 * x,
        'x^3 - 3x': (x) => x * x * x - 3 * x,
        'sin 2x': (x) => math.sin(2 * x),
        '3 sin(6x)': (x) => 3 * math.sin(6 * x),
        'e^x': math.exp,
        'ln x': math.log,
        'sqrt x': math.sqrt,
        'tan x': math.tan,
        '1/x': (x) => 1 / x,
        '20x^3': (x) => 20 * x * x * x,
      };
      cases.forEach((src, f) {
        expect(_worst(_plot(src), f), lessThan(0.3), reason: src);
      });
    });

    test('테두리를 넘는 자리에서 꼭 맞게 잘리고, 테두리를 따라 가로로 눕지 않는다', () {
      for (final src in ['x^2', 'x^3', 'e^x', 'tan x', '1/x']) {
        for (final s in _plot(src)) {
          for (var i = 0; i < s.points.length; i++) {
            final p = s.points[i];
            expect(p.y, inInclusiveRange(_clip.top - 0.01, _clip.bottom + 0.01), reason: src);
            if (i > 0) {
              final q = s.points[i - 1];
              final onEdge = (p.y - _clip.top).abs() < 0.01 && (q.y - _clip.top).abs() < 0.01;
              expect(onEdge && (p.x - q.x).abs() > 0.5, isFalse, reason: '$src 가 테두리를 따라간다');
            }
          }
        }
      }
      // x² = 150/36 에서 테두리에 닿는다
      final s = _plot('x^2').single;
      expect(_x(s.points.last), closeTo(math.sqrt(150 / 36), 0.002));
      expect(s.points.last.y, closeTo(_clip.top, 0.01));
    });

    test('점근선에서는 양쪽이 이어지지 않는다', () {
      expect(_plot('1/x'), hasLength(2));
      expect(_plot('1/x^2'), hasLength(2));
      // -5 ~ 5 사이 tan 의 점근선 넷 → 다섯 조각
      expect(_plot('tan x'), hasLength(5));
      expect(_plot('1/(x-1)'), hasLength(2));
    });

    test('계단 함수는 뛰는 곳에서 끊고 세로 줄을 긋지 않는다', () {
      final out = _plot('floor x');
      expect(out.length, greaterThanOrEqualTo(8));
      for (final s in out) {
        expect((s.points.first.y - s.points.last.y).abs(), lessThan(0.01));
      }
      expect(_plot('abs(x)/x'), hasLength(2));
    });

    test('가파르지만 이어진 선은 끊지 않는다', () {
      final s = _plot('500x').single;
      expect((s.points.first.y - s.points.last.y).abs(), closeTo(300, 0.1));
    });

    test('정의역의 끝까지 그린다', () {
      final root = _plot('sqrt(x-1)').single;
      expect(_x(root.points.first), closeTo(1, 1e-6));
      expect(_y(root.points.first), closeTo(0, 1e-3));
      final half = _plot('sqrt(4-x^2)').single;
      expect(_x(half.points.first), closeTo(-2, 1e-6));
      expect(_x(half.points.last), closeTo(2, 1e-6));
      expect(_y(half.points.last), closeTo(0, 1e-3));
      // ln x 는 아래 테두리까지 내려간다
      expect(_plot('ln x').single.points.first.y, closeTo(_clip.bottom, 0.01));
    });

    test('뾰족한 점이 깎이지 않는다', () {
      for (final (src, x, y) in [('abs(x - 0.337)', 0.337, 0.0), ('|x-0.337|', 0.337, 0.0), ('sqrt(abs(x+0.71))', -0.71, 0.0)]) {
        final all = [for (final s in _plot(src)) ...s.points];
        final tip = all.reduce((a, b) => a.y > b.y ? a : b);
        expect(_x(tip), closeTo(x, 0.01), reason: src);
        expect((_y(tip) - y).abs() * 36, lessThan(0.7), reason: src);
      }
    });

    test('한 점만 빠진 곳은 이어 그린다', () {
      expect(_plot('sin x / x'), hasLength(1));
      expect(_plot('(x^2-1)/(x-1)'), hasLength(1));
    });

    test('점이 지나치게 많지 않고 빠르다', () {
      final sw = Stopwatch()..start();
      for (final src in ['x^2', 'tan x', '1/x', 'sin(30x)', 'floor(5x)']) {
        final n = _plot(src).fold<int>(0, (a, s) => a + s.points.length);
        expect(n, lessThan(6000), reason: src);
      }
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });
  });

  group('식 읽기 — 괄호를 안 쓴 함수', () {
    double at(String src, double x) => Expr.parse(src)(x);
    test('sin 2x 는 sin(2x)', () {
      expect(at('sin 2x', 0.7), closeTo(math.sin(1.4), 1e-12));
      expect(at('cos 2pi x', 0.3), closeTo(math.cos(0.6 * math.pi), 1e-12));
      expect(at('sin πx', 0.5), closeTo(1, 1e-12));
      expect(at('ln 2x', 3), closeTo(math.log(6), 1e-12));
      expect(at('2 sin x cos x', 1), closeTo(math.sin(2), 1e-12));
      expect(at('x sin x', 2), closeTo(2 * math.sin(2), 1e-12));
      expect(at('sin x^2', 2), closeTo(math.sin(4), 1e-12));
    });
    test('거듭제곱은 함수 값에', () {
      expect(at('sin(x)^2', 2), closeTo(math.pow(math.sin(2), 2), 1e-12));
      expect(at('sin^2 x + cos^2 x', 1.3), closeTo(1, 1e-12));
      expect(at('sin^-1 x', 0.5), closeTo(math.asin(0.5), 1e-12));
      expect(at('x² + x³', 2), 12.0);
    });
    test('절댓값 기호', () {
      expect(at('|x|', -3), 3.0);
      expect(at('2|x-1| + |x|', -1), 5.0);
      expect(at('|x|^2', -3), 9.0);
      expect(Expr.tryParse('|x'), isNull);
    });
    test('쌍곡탄젠트는 큰 값에서도 1', () => expect(at('tanh x', 500), 1.0));
  });

  group('축과 눈금', () {
    test('눈금이 정확히 한 칸마다, 화면 밖 원점이어도 맞는 자리에 놓인다', () {
      const f = PlotFrame(origin: Offset(-60, 300), scaleX: 80, scaleY: 36); // x = 2 ~ 12
      final out = plotAxes(frame: f, clip: _clip, color: 0, width: 1);
      final ticks = [for (final s in out) if (s.points[0].x == s.points[1].x) f.xAt(s.points[0].x)];
      expect(ticks, isNotEmpty);
      for (final t in ticks) {
        expect(t, closeTo(t.roundToDouble(), 1e-9));
      }
      expect(ticks.length, 11);
    });
    test('세로 눈금은 세로 배율에 맞춘다 (좁은 범위에서 까맣게 겹치지 않는다)', () {
      const f = PlotFrame(origin: Offset(500, 300), scaleX: 8000, scaleY: 36);
      final out = plotAxes(frame: f, clip: _clip, color: 0, width: 1, step: niceStep(0.1), stepY: niceStep(300 / 36));
      final ys = [for (final s in out.skip(2)) if (s.points[0].y == s.points[1].y) s.points[0].y];
      expect(ys.length, inInclusiveRange(4, 12));
      expect(plotAxes(frame: f, clip: _clip, color: 0, width: 1, step: 0.02).length, lessThan(40));
    });
    test('눈금 간격은 1·2·5 꼴', () {
      expect(niceStep(10), 1);
      expect(niceStep(20), 2);
      expect(niceStep(50), 5);
      expect(niceStep(0.1), closeTo(0.01, 1e-12));
      expect(niceStep(6.28), 1);
    });
  });
}
