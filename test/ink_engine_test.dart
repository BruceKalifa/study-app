import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/ink/note_paper.dart';
import 'package:study_app/ink/stroke_renderer.dart';

typedef _P = (Offset, double, int);

double _noise(math.Random r) => math.sqrt(-2 * math.log(1 - r.nextDouble())) * math.cos(2 * math.pi * r.nextDouble());

/// 꺾은선 [shape] 를 사람처럼 쓴다: 모서리 앞뒤로 느려지고, 자리·필압·간격에 잡음이 있다 (240Hz 펜).
List<_P> _write(List<Offset> shape, {double scale = 1.2, double speed = 1, double noise = .12, int seed = 3}) {
  final r = math.Random(seed);
  final cum = [0.0];
  for (var i = 1; i < shape.length; i++) {
    cum.add(cum.last + (shape[i] - shape[i - 1]).distance);
  }
  final stops = [0.0, cum.last];
  for (var i = 1; i < shape.length - 1; i++) {
    if (_turn(shape[i - 1], shape[i], shape[i + 1]) > .7) stops.add(cum[i]);
  }
  Offset at(double s) {
    for (var i = 1; i < shape.length; i++) {
      if (s <= cum[i]) return Offset.lerp(shape[i - 1], shape[i], (s - cum[i - 1]) / (cum[i] - cum[i - 1]))!;
    }
    return shape.last;
  }

  final out = <_P>[];
  var s = 0.0, t = 0.0;
  while (true) {
    final near = stops.map((c) => (c - s).abs()).reduce(math.min) * scale;
    final f = s / cum.last;
    out.add((
      at(s) + Offset(_noise(r), _noise(r)) * (noise / scale),
      (.5 * math.min(1, .4 + f * 8) * math.min(1, .35 + (1 - f) * 8) + _noise(r) * .02).clamp(.03, 1.0),
      t.round(),
    ));
    if (s >= cum.last) return out;
    final dt = 1000 / 240 * (r.nextDouble() < .1 ? 2 : .85 + .3 * r.nextDouble());
    t += dt;
    s = math.min(cum.last, s + speed * (.12 + .88 * math.min(1, near / 9)) * dt / scale);
  }
}

double _turn(Offset a, Offset b, Offset c) {
  final u = b - a, v = c - b;
  return math.atan2(u.dx * v.dy - u.dy * v.dx, u.dx * v.dx + u.dy * v.dy).abs();
}

double _toLine(Offset p, List<Offset> line) {
  var d = double.infinity;
  for (var i = 1; i < line.length; i++) {
    d = math.min(d, distToSegment(p, line[i - 1], line[i]));
  }
  return d;
}

InkController _pen(PenKind k, {double scale = 1.2, double? width, bool pressure = true}) => InkController(
    settings: InkSettings(holdToStraighten: false, penKind: k, penWidth: width, pressure: pressure))
  ..viewScale = scale;

InkStroke _draw(InkController c, List<_P> pts, {double? pressure, void Function(int i)? each}) {
  c.pointerDown(pts.first.$1, pressure ?? pts.first.$2, timeMs: 1000);
  for (var i = 1; i < pts.length; i++) {
    c.pointerMove(pts[i].$1, pressure ?? pts[i].$2, timeMs: 1000 + pts[i].$3);
    each?.call(i);
  }
  c.pointerUp();
  return c.strokes.last;
}

Future<Uint8List> _pixels(void Function(ui.Canvas c) f, {int w = 500, int h = 400}) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec)..drawRect(ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0), ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  f(c);
  final img = await rec.endRecording().toImage(w, h);
  return (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
}

const _giyeok = [Offset(20, 20), Offset(56, 20), Offset(51, 61)];
const _rieul = [Offset(20, 20), Offset(54, 20), Offset(54, 37), Offset(20, 37), Offset(20, 56), Offset(56, 56)];
final _ieung = [for (var i = 0; i <= 60; i++) Offset(60 + 17 * math.cos(i * math.pi / 30), 60 + 18 * math.sin(i * math.pi / 30))];
final _wave = [for (var i = 0; i <= 200; i++) Offset(20 + i * 2.0, 200 + 40 * math.sin(i / 12))];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('끝 예측', () {
    test('꺾이는 글씨에서 꼬리가 길 밖으로 튀지 않는다', () {
      var off = 0, all = 0;
      for (final shape in [_giyeok, _rieul, _ieung]) {
        for (var seed = 0; seed < 8; seed++) {
          final pts = _write(shape, seed: seed);
          final c = _pen(PenKind.fountain);
          all += pts.length;
          _draw(c, pts, each: (i) {
            final p = c.predicted;
            if (p == null) return;
            expect((p - pts[i].$1).distance * 1.2, lessThan(9.5));
            final ahead = [for (var j = i; j < math.min(pts.length, i + 30); j++) pts[j].$1];
            if (ahead.length > 1 && _toLine(p, ahead) * 1.2 > 3) off++;
          });
          c.dispose();
        }
      }
      expect(off / all, lessThan(.03), reason: '꼬리가 길에서 3px 넘게 벗어난 비율 (고치기 전 엔진은 절반이 넘었다)');
    });

    test('길게 곧은 선에서는 여전히 앞을 그린다, 확대해도 화면에서 같은 만큼', () {
      final lens = <double>[];
      for (final k in [1.2, 3.6]) {
        final c = _pen(PenKind.fountain, scale: k);
        var n = 0, sum = 0.0;
        _draw(c, _write([const Offset(20, 100), Offset(20 + 480 / k, 100)], scale: k), each: (i) {
          final p = c.predicted;
          if (p == null) return;
          n++;
          sum += (p - c.active!.points.last.offset).distance * k;
        });
        expect(n, greaterThan(40));
        lens.add(sum / n);
        c.dispose();
      }
      expect(lens[0], closeTo(lens[1], 1));
    });
  });

  group('획 모양', () {
    test('점은 들어온 그대로 저장하고, 획의 처음과 끝은 펜 자리다', () {
      final pts = _write(_giyeok);
      final c = _pen(PenKind.fountain);
      final s = _draw(c, pts, each: (i) {
        final t = StrokeRenderer.trace(c.active!);
        expect((t.last.$1 - c.active!.points.last.offset).distance, lessThan(1e-6), reason: '그리는 끝이 뒤처지지 않는다');
      });
      final given = {for (final p in pts) p.$1};
      expect(s.points.every((p) => given.contains(p.offset)), isTrue);
      expect(s.points.length, greaterThan(pts.length * .7));
      final t = StrokeRenderer.trace(s);
      expect(t.first.$1, pts.first.$1);
    });

    test('글씨의 모서리가 뭉개지지 않는다', () {
      for (final shape in [_giyeok, _rieul]) {
        for (final k in [1.2, 3.6]) {
          final sh = [for (final o in shape) o * (1.2 / k)];
          final s = _draw(_pen(PenKind.fountain, scale: k), _write(sh, scale: k, speed: .8));
          final t = StrokeRenderer.trace(s);
          for (final corner in sh.sublist(1, sh.length - 1)) {
            expect(t.map((p) => (p.$1 - corner).distance).reduce(math.min) * k, lessThan(2.2), reason: '모서리 $corner 배율 $k');
          }
          for (final p in t) {
            expect(_toLine(p.$1, sh) * k, lessThan(2.6), reason: '획 밖으로 부풀지 않는다');
          }
        }
      }
    });

    test('간격이 들쭉날쭉한 점과 겹친 점에서도 부풀거나 깨지지 않는다', () {
      const xs = <double>[0, 1, 1, 30, 31, 31.2, 60, 120, 121, 121];
      final s = InkStroke(id: 'u', tool: InkTool.pen, color: 0xFF000000, width: 3, startedAt: 0, points: [
        for (var i = 0; i < xs.length; i++) InkPoint(20 + xs[i], 50, .5, i * 4)
      ]);
      for (final p in StrokeRenderer.trace(s)) {
        expect(p.$1.dy, closeTo(50, .01));
        expect(p.$1.dx, inInclusiveRange(19.99, 141.01));
      }
    });

    test('맞춘 다각형의 변은 곧고 굵기가 고르다', () {
      const tri = [Offset(100, 300), Offset(400, 300), Offset(250, 60), Offset(100, 300)];
      for (final k in PenKind.values) {
        final s = InkStroke(id: 't', tool: InkTool.pen, color: 0xFF000000, width: 4, startedAt: 0, pen: k,
            points: [for (var i = 0; i < 4; i++) InkPoint(tri[i].dx, tri[i].dy, .5, i * 90)]);
        final t = StrokeRenderer.trace(s);
        expect(t.map((p) => _toLine(p.$1, tri)).reduce(math.max), lessThan(.01));
        expect({for (final p in t) p.$2.toStringAsFixed(4)}, hasLength(1), reason: '${penName(k)} 는 도형에서 고른 굵기');
      }
    });

    test('천천히 쓴 줄의 잔떨림이 준다', () {
      final pts = _write([const Offset(20, 100), const Offset(120, 110)], speed: .06, noise: .3);
      final s = _draw(_pen(PenKind.ballpoint), pts);
      double length(List<Offset> l) => [for (var i = 1; i < l.length; i++) (l[i] - l[i - 1]).distance].reduce((a, b) => a + b);
      final raw = length([for (final p in s.points) p.offset]);
      final drawn = length([for (final p in StrokeRenderer.trace(s)) p.$1]);
      final straight = (s.points.last.offset - s.points.first.offset).distance;
      expect(raw / straight, greaterThan(1.3));
      expect(drawn / straight, lessThan(1.15));
    });

    for (final k in PenKind.values) {
      test('${penName(k)}: 그리는 중과 다 그린 뒤가 같다', () async {
        await StrokeRenderer.loadGrain();
        for (final shape in [_rieul, _ieung, _wave]) {
          final pts = _write(shape);
          final c = _pen(k);
          Uint8List? live;
          c.pointerDown(pts.first.$1, pts.first.$2, timeMs: 0);
          for (var i = 1; i < pts.length; i++) {
            c.pointerMove(pts[i].$1, pts[i].$2, timeMs: pts[i].$3);
            if (i % 3 == 0 || i == pts.length - 1) {
              final rec = ui.PictureRecorder();
              StrokeRenderer.paint(ui.Canvas(rec), c.active!, live: true);
              rec.endRecording().dispose();
            }
          }
          live = await _pixels((cv) => StrokeRenderer.paint(cv, c.active!, live: true));
          c.pointerUp();
          final done = await _pixels((cv) => StrokeRenderer.paint(cv, c.strokes.single));
          var diff = 0, ink = 0;
          for (var i = 0; i < live.length; i += 4) {
            if (done[i] < 200) ink++;
            if ((live[i] - done[i]).abs() > 60) diff++;
          }
          expect(ink, greaterThan(80));
          expect(diff, lessThan(ink * .01 + 2), reason: '손을 뗄 때 튀지 않는다');
          c.dispose();
        }
      });
    }
  });

  group('펜 다섯', () {
    List<double> radii(PenKind k, {double? pressure, double width = 6}) =>
        [for (final p in StrokeRenderer.trace(_draw(_pen(k, width: width), _write(_wave), pressure: pressure))) p.$2];
    double spread(List<double> r) => r.reduce(math.max) / r.reduce(math.min);

    test('볼펜·사인펜은 고르고, 만년필은 변하고, 붓펜은 크게 변하며 끝이 뾰족하다', () {
      expect(spread(radii(PenKind.ballpoint)), lessThan(1.1));
      expect(spread(radii(PenKind.felt)), lessThan(1.1));
      expect(spread(radii(PenKind.fountain)), greaterThan(1.5));
      final brush = radii(PenKind.brush);
      expect(spread(brush), greaterThan(4));
      expect(brush.last, lessThan(.6));
      expect(radii(PenKind.felt).first, greaterThan(radii(PenKind.ballpoint).first * 1.2));
    });

    test('필압을 모르는 손가락: 붓펜·만년필은 빠르기로 변하고 볼펜은 고르다. 필압을 끄면 만년필도 고르다', () {
      expect(spread(radii(PenKind.brush, pressure: kNoPressure)), greaterThan(4));
      expect(spread(radii(PenKind.fountain, pressure: kNoPressure)), greaterThan(1.2));
      expect(spread(radii(PenKind.ballpoint, pressure: kNoPressure)), lessThan(1.05));
      final off = _draw(_pen(PenKind.fountain, pressure: false), _write(_wave));
      expect({for (final p in off.points) p.p}, {kNoPressure});
    });

    test('예전 필기(펜 이름 없음)는 만년필로, 가운데 굵기가 예전과 거의 같다', () {
      final j = {'id': 'o', 'tool': 'pen', 'color': '#1B2A4A', 'width': 3.2, 'startedAt': 5,
        'points': [for (var i = 0; i < 80; i++) [20.0 + i * 3, 50.0 + 10 * math.sin(i / 9), .5 + .001 * (i % 3), i * 4]]};
      final s = InkStroke.fromJson(j);
      expect(s.pen, PenKind.fountain);
      expect(s.toJson().containsKey('pen'), isFalse);
      final t = StrokeRenderer.trace(s);
      final want = penRadius(3.2, .501);
      for (final p in t.where((p) => p.$1.dx > 40 && p.$1.dx < 230)) {
        expect(p.$2 / want, closeTo(1, .12));
      }
    });

    test('점 하나도 보인다', () async {
      for (final k in PenKind.values) {
        final s = InkStroke(id: 'd', tool: InkTool.pen, color: 0xFF000000, width: 4, startedAt: 0, pen: k, points: [const InkPoint(50, 50, .4, 0)]);
        final px = await _pixels((c) => StrokeRenderer.paint(c, s), w: 100, h: 100);
        expect(px[(50 * 100 + 50) * 4], lessThan(190), reason: penName(k));
      }
    });

    test('펜 종류가 저장·복사·지문에 남는다', () {
      final s = InkStroke(id: 'd', tool: InkTool.pen, color: 0xFF000000, width: 4, startedAt: 0, pen: PenKind.brush, points: [const InkPoint(5, 5, .4, 0)]);
      expect(InkStroke.fromJson((jsonDecode(jsonEncode(s.toJson())) as Map).cast()).pen, PenKind.brush);
      expect(s.toLiveJson()['pen'], 'brush');
      expect(s.translated(3, 3).pen, PenKind.brush);
      final f = InkStroke(id: 'd', tool: InkTool.pen, color: 0xFF000000, width: 4, startedAt: 0, points: s.points);
      expect(strokeSig(s), isNot(strokeSig(f)));
    });
  });

  group('지우개', () {
    test('확대해도 화면에서 같은 크기', () {
      final c = InkController(settings: InkSettings(eraserSize: 30));
      for (final k in [.5, 1.2, 4.8]) {
        c.viewScale = k;
        expect(c.eraserRadius * k, closeTo(15, 1e-9));
      }
    });

    test('부분 지우개: 지우개 테두리에서 매끈하게 잘리고, 펜 종류가 남고, 한 번에 되돌린다', () {
      for (final k in PenKind.values) {
        final c = _pen(k, scale: 2, width: 6)..settings.eraserMode = EraserMode.area;
        final whole = _draw(c, _write([const Offset(20, 100), const Offset(220, 100)], scale: 2, noise: 0));
        final mid = StrokeRenderer.trace(whole).firstWhere((p) => p.$1.dx > 100).$2;
        c.tool = InkTool.eraser;
        c.pointerDown(const Offset(120, 80), .5);
        c.pointerMove(const Offset(120, 120), .5);
        c.pointerUp();
        expect(c.strokes, hasLength(2), reason: penName(k));
        expect({for (final s in c.strokes) s.pen}, {k});
        final r = c.eraserRadius;
        // 저장했다 읽어도 자른 끝은 가늘어지지 않는다
        final a = InkStroke.fromJson((jsonDecode(jsonEncode(c.strokes[0].toJson())) as Map).cast());
        final b = InkStroke.fromJson((jsonDecode(jsonEncode(c.strokes[1].toJson())) as Map).cast());
        final ta = StrokeRenderer.trace(a), tb = StrokeRenderer.trace(b);
        expect(ta.last.$2 / mid, closeTo(1, .15), reason: '${penName(k)} 자른 끝');
        expect(tb.first.$2 / mid, closeTo(1, .15), reason: '${penName(k)} 자른 처음');
        expect(120 - (ta.last.$1.dx + ta.last.$2), closeTo(r, .9), reason: '끝이 지우개 테두리에');
        expect((tb.first.$1.dx - tb.first.$2) - 120, closeTo(r, .9));
        c.undo();
        expect(c.strokes.single.id, whole.id);
        c.dispose();
      }
    });

    test('부분 지우개: 점이 둘뿐인 긴 직선도 가운데를 자른다, 스치지 않은 획은 그대로', () {
      final c = InkController(settings: InkSettings(eraserMode: EraserMode.area));
      final line = InkStroke(id: 'l', tool: InkTool.pen, color: 0xFF000000, width: 3, startedAt: 0, points: const [InkPoint(0, 50, .5, 0), InkPoint(300, 50, .5, 90)]);
      final far = InkStroke(id: 'f', tool: InkTool.pen, color: 0xFF000000, width: 3, startedAt: 0, points: const [InkPoint(0, 90, .5, 0), InkPoint(300, 90, .5, 90)]);
      c.load(InkDocument(strokes: [line, far]));
      c.tool = InkTool.eraser;
      c.pointerDown(const Offset(150, 50), .5);
      c.pointerUp();
      expect(c.strokes, hasLength(3));
      expect(c.strokes.last, same(far));
    });
  });

  test('확대해서 쓰면 더 촘촘히 받는다', () {
    int count(double k) => _draw(_pen(PenKind.fountain, scale: k), [for (var i = 0; i < 100; i++) (Offset(10 + i * .15, 10), .5, i * 4)]).points.length;
    expect(count(3.6), greaterThan(90));
    expect(count(1.2), lessThan(60));
  });
}
