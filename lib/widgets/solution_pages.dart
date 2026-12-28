import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../app/theme.dart';
import '../core/problem.dart';
import '../pdf/pdf_view.dart';
import 'math_text.dart';

/// 원본 PDF 본문 글자 크기(pt). 화면 글자 크기 f 로 보이게 하려면 폭 = rect.width × f / [kPdfBody].
const double kPdfBody = 9.5;

/// 영역을 이만큼(높이의 비율)까지 넘치면 쪽을 나누지 않고 아래로 살짝 내려 본다.
const double kSolutionSlack = .35;

// ───────────────────────── 크기: 문제와 해설을 같은 글자 크기로

/// 해설을 볼 때의 자리: 옆으로 나란히인지, 글자 크기, 두 칸의 폭, 해설을 몇 단으로 놓는지.
class ReadScale {
  const ReadScale({
    required this.side,
    required this.problemFont,
    required this.solutionFont,
    required this.left,
    required this.right,
    required this.columns,
    required this.gutter,
    required this.gap,
  });

  final bool side;

  /// 화면에 보이는 글자 크기 (px). PDF 끼리·글끼리는 두 값이 같다.
  final double problemFont, solutionFont;

  /// 문제 칸과 해설 칸의 폭 (위아래로 놓을 때는 둘 다 한 단의 폭).
  final double left, right;
  final int columns;
  final double gutter, gap;

  /// 해설 한 단의 폭.
  double get column => (right - gap * (columns - 1)) / columns;

  static const double _good = 15; // 이보다 작아지면서까지 단을 늘리지 않는다

  factory ReadScale.of(Size screen, double width, Problem p) {
    final short = screen.height < 480 && screen.width > screen.height;
    final flat = screen.width > screen.height;
    final max = short || screen.width < 600 ? 16.0 : 17.0;
    final pw = p.pdf?.rect.width, sw = p.solutionPdf?.rect.width;

    if (short || width >= 760) {
      final gutter = short ? 20.0 : (screen.width >= 1000 ? 40.0 : 24.0);
      final gap = short ? 28.0 : (screen.width >= 1000 ? 44.0 : 32.0);
      final s = _side(width - gutter * 2, gutter, gap, max, pw, sw);
      // 나란히 놓아 글자가 너무 작아지면 위아래로 (펼친 폴드에서 폭 넓은 원본)
      if (short || math.min(s.problemFont, s.solutionFont) >= (!flat ? 13 : width >= 1000 ? 9.5 : 11)) return s;
    }
    final gutter = math.max(screen.width < 600 ? 20.0 : 32.0, (width - 760) / 2);
    return _stacked(width - gutter * 2, gutter, 24, max, pw, sw);
  }

  static ReadScale _side(double w, double gutter, double gap, double max, double? pw, double? sw) {
    ReadScale make(double pf, double sf, double left, int n) => ReadScale(
        side: true, problemFont: pf, solutionFont: sf, left: left, right: w - gap - left, columns: n, gutter: gutter, gap: gap);
    final half = (w - gap) / 2;
    if (pw == null || sw == null) {
      // 한쪽이라도 글이면 반반. 글은 원본 글자와 비슷하되 읽을 만한 크기로
      final pdf = pw ?? sw;
      if (pdf == null) return make(max, max, half, 1);
      final f = math.min(max, half * kPdfBody / pdf);
      final text = f.clamp(13.0, max);
      return make(pw == null ? text : f, sw == null ? text : f, half, 1);
    }
    double fit(int n) => math.min(max, (w - gap * n) * kPdfBody / (pw + sw * n));
    final (n, f) = _columns(fit);
    // 남는 폭은 해설 쪽에. 다만 한 단이면 폭이 같은 두 칸이 반반이 되게
    final spare = n > 1 ? 0.0 : math.max(0.0, w - gap - (pw + sw) * f / kPdfBody);
    return make(f, f, pw * f / kPdfBody + spare / 2, n);
  }

  static ReadScale _stacked(double w, double gutter, double gap, double max, double? pw, double? sw) {
    ReadScale make(double pf, double sf, int n) => ReadScale(
        side: false, problemFont: pf, solutionFont: sf, left: w, right: w, columns: n, gutter: gutter, gap: gap);
    if (pw == null && sw == null) return make(max, max, 1);
    if (pw == null || sw == null) {
      final f = math.min(max, w * kPdfBody / (pw ?? sw!));
      final text = f.clamp(14.0, max);
      return make(pw == null ? text : f, sw == null ? text : f, 1);
    }
    double fit(int n) => math.min(max, math.min(w / pw, (w - gap * (n - 1)) / (sw * n)) * kPdfBody);
    final (n, f) = _columns(fit);
    return make(f, f, n);
  }

  /// 좁은 단(반쪽 폭 원본)은 글자가 충분히 클 때 여러 단으로 — 빈 옆자리에 해설이 이어진다.
  static (int, double) _columns(double Function(int n) fit) {
    final f1 = fit(1);
    var n = 1, f = f1;
    for (var k = 2; k <= 3; k++) {
      final fk = fit(k);
      if (fk >= math.min(_good, f1 * .94)) (n, f) = (k, fk);
    }
    return (n, f);
  }
}

// ───────────────────────── PDF 해설을 자를 자리

/// 가로로 비어 있는 띠 (해설 영역 위에서부터 pt).
class PdfGap {
  const PdfGap(this.top, this.bottom, {this.boxed = false, this.safe = true, this.align = 0});
  final double top, bottom;

  /// 상자의 세로선이나 바탕색이 지나간다.
  final bool boxed;

  /// 분수 막대 옆·행렬 안·그림 안이 아닌, 마음 놓고 자를 자리.
  final bool safe;

  /// 바로 위·아래 줄이 왼쪽 끝에서 시작하는 수 (0~2) — 본문 줄 사이일수록 크다.
  final int align;

  double get mid => (top + bottom) / 2;
}

/// 원본 PDF 해설에서 자를 만한 띠를 찾아 기억해 둔다.
class PdfGaps {
  static const double scale = 1.5; // 픽셀/pt
  static final Map<(String, int, PdfBox), List<PdfGap>> _known = {};
  static final Map<(String, int, PdfBox), Future<List<PdfGap>>> _busy = {};

  static List<PdfGap>? known(PdfRegion r) => _known[(r.doc, r.page, r.rect)];

  @visibleForTesting
  static void clear() {
    _known.clear();
    _busy.clear();
  }

  static Future<List<PdfGap>> of(PdfRegion r) {
    final key = (r.doc, r.page, r.rect);
    final hit = _known[key];
    if (hit != null) return Future.value(hit);
    return _busy[key] ??= () async {
      var out = const <PdfGap>[];
      try {
        final img = await PdfRasterizer.current.render(r.doc, r.page, r.rect, scale);
        if (img != null) {
          final w = img.width, h = img.height;
          final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
          img.dispose();
          if (data != null) out = find(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), w, h, h / r.rect.height);
        }
      } catch (e) {
        debugPrint('pdf gaps: $e');
      }
      _known[key] = out;
      _busy.remove(key);
      return out;
    }();
  }

  /// [rgba] 그림에서 위아래 줄의 픽셀이 같은 줄이 이어진 곳. [k]: 픽셀/pt.
  @visibleForTesting
  static List<PdfGap> find(Uint8List rgba, int w, int h, double k) {
    const same = 14, white = 244;
    final lum = Uint8List(w * h);
    for (var i = 0, j = 0; i < lum.length; i++, j += 4) {
      lum[i] = (rgba[j] * 3 + rgba[j + 1] * 6 + rgba[j + 2]) ~/ 10;
    }
    // 글자가 있는 왼쪽·오른쪽 끝 ([a], [b] 줄 사이)
    (int, int)? ink(int a, int b) {
      var lo = w, hi = -1;
      for (var y = math.max(0, a); y < math.min(h, b); y++) {
        final o = y * w;
        for (var x = 0; x < lo; x++) {
          if (lum[o + x] < white) lo = x;
        }
        for (var x = w - 1; x > hi; x--) {
          if (lum[o + x] < white) hi = x;
        }
      }
      return hi < 0 ? null : (lo, hi);
    }

    final all = ink(0, h);
    if (all == null) return const [];
    final (lo, hi) = all;
    final edge = (14 * k).round(), long = 90 * k, near = (6 * k).round();

    // 같은 줄이 이어진 곳
    final runs = <(int, int)>[];
    for (var y = 0; y < h;) {
      var e = y;
      while (e + 1 < h) {
        final a = e * w, b = a + w;
        var eq = true;
        for (var x = 0; x < w; x++) {
          if ((lum[a + x] - lum[b + x]).abs() > same) {
            eq = false;
            break;
          }
        }
        if (!eq) break;
        e++;
      }
      if (e > y) runs.add((y, e + 1));
      y = e + 1;
    }

    final out = <PdfGap>[];
    for (var i = 0; i < runs.length; i++) {
      final (a, b) = runs[i];
      if (a == 0 || b == h) continue;
      final mid = (a + b) ~/ 2 * w, row = (a + b) ~/ 2;
      final dark = [
        for (var x = lo; x <= hi; x++)
          if (lum[mid + x] < white) x
      ];
      final boxed = dark.isNotEmpty;
      var bar = false;
      var safe = b - a >= 3 * k;
      if (boxed && safe) {
        // 상자의 옆선이나 바탕색만: 왼쪽·오른쪽 끝에 있고 길게 이어진다. 짧으면 행렬 괄호, 가운데면 그림의 축이다
        final fill = dark.length >= .6 * (hi - lo);
        for (final x in dark) {
          if (!fill && x > lo + edge && x < hi - edge) safe = false;
          if (!safe) break;
          final v = lum[mid + x];
          var u = row, d = row;
          while (u > 0 && (lum[(u - 1) * w + x] - v).abs() <= same) {
            u--;
          }
          while (d + 1 < h && (lum[(d + 1) * w + x] - v).abs() <= same) {
            d++;
          }
          if (d - u < long) safe = false;
        }
      }
      // 얇은 가로선(분수 막대, 상자 테두리)과 맞닿은 띠
      for (final (t, u) in [(i == 0 ? 0 : runs[i - 1].$2, a), (b, i + 1 < runs.length ? runs[i + 1].$1 : h)]) {
        if (u <= t || u - t > 2.2 * k) continue;
        final c = ink(t, u);
        if (boxed || c == null || c.$2 - c.$1 < .6 * (hi - lo)) bar = true;
      }
      if (bar) safe = false;
      int left(int t, int u) {
        final c = ink(t, u);
        return c != null && c.$1 <= lo + edge ? 1 : 0;
      }

      final align = left(a - near, a) + left(b, b + near);
      // 줄 사이가 좁은 교재: 위아래가 모두 왼쪽에서 시작하는 본문 줄이면 얇아도 괜찮다
      if (!boxed && !bar && align == 2 && b - a >= 1.9 * k) safe = true;
      out.add(PdfGap(a / k, b / k, boxed: boxed, safe: safe, align: align));
    }
    return out;
  }
}

/// 높이 [total] 인 해설을 [gaps] 에서 잘라 (위, 아래) 들로. 모두 pt.
/// [room]: i 번째 조각의 자리 높이, [slack]: 화면의 마지막 단이 더 넘쳐도 되는 높이, [perPage]: 한 화면의 단 수.
@visibleForTesting
List<(double, double)> cutPdf(double total, List<PdfGap> gaps, double Function(int i) room, double slack, int perPage) {
  final out = <(double, double)>[];
  var y = 0.0;
  while (out.length < 200) {
    final i = out.length, cap = room(i);
    if (total - y <= cap + (i % perPage == perPage - 1 ? slack : 0)) break;
    double? at;
    // 자리의 아래쪽 반 → 그 위(다음이 큰 그림일 때) → 조금 넘쳐서(그 쪽만 내려 본다) → 덜 좋은 자리
    for (final (lo, hi, safe) in const [(.5, 1.0, true), (.2, .5, true), (1.0, 1.5, true), (.5, 1.0, false)]) {
      var best = double.negativeInfinity;
      for (final g in gaps) {
        final t = (g.mid - y) / cap;
        if (t <= lo || t > hi || g.safe != safe || (!safe && g.boxed)) continue;
        final v = (lo >= 1 ? 1 - t : t) * .7 +
            math.min(g.bottom - g.top, 8) / 8 * .2 -
            (g.boxed ? .15 : 0) +
            .1 * g.align;
        if (v > best) (best, at) = (v, g.mid);
      }
      if (at != null) break;
    }
    if (at != null) {
      out.add((y, at));
      y = at;
    } else {
      // 자를 데가 없으면 조금 겹치게
      out.add((y, y + cap));
      y += cap - math.min(18, cap * .12);
    }
  }
  out.add((y, total));
  return out;
}

// ───────────────────────── 글 해설을 덩어리로

/// 글을 나눌 수 있는 덩어리로: 줄 하나하나, 그리고 상자·나란히·그림·표·$$…$$ 는 통째로.
@visibleForTesting
List<String> solutionBlocks(String source) {
  final lines = source.replaceAll('\r', '').split('\n');
  final marked = lines.any((l) => RegExp(r'^\s*(\$\$|\[\[)').hasMatch(l));
  final out = <(String, bool)>[]; // (글, 통째 덩어리인가)
  bool open(String s) {
    final t = s.replaceAll(r'\$', '');
    return r'$'.allMatches(t).length.isOdd || '**'.allMatches(t).length.isOdd || '__'.allMatches(t).length.isOdd;
  }

  for (var i = 0; i < lines.length; i++) {
    final l = lines[i].trim();
    var end = i;
    final kind = RegExp(r'^\[\[(box|center|cols|svg)').firstMatch(l)?.group(1);
    if (kind != null) {
      for (var depth = 0; end < lines.length; end++) {
        final t = lines[end];
        depth += '[[$kind'.allMatches(t).length - '[[/$kind]]'.allMatches(t).length;
        if (depth <= 0) break;
      }
      end = math.min(end, lines.length - 1);
    } else if (l.startsWith('|')) {
      while (end + 1 < lines.length && lines[end + 1].trimLeft().startsWith('|')) {
        end++;
      }
    } else if (!(l.startsWith(r'$$') && l.endsWith(r'$$') && l.length > 4)) {
      // 굵게·수식이 다음 줄까지 이어지면 함께
      var t = lines[i];
      while (open(t) && end + 1 < lines.length && lines[end + 1].trim().isNotEmpty) {
        t += '\n${lines[++end]}';
      }
      out.add((lines.sublist(i, end + 1).join('\n'), false));
      i = end;
      continue;
    }
    out.add((lines.sublist(i, end + 1).join('\n'), true));
    i = end;
  }
  // 덩어리 사이의 빈 줄은 [MathText] 도 그리지 않는다
  final keep = <String>[];
  for (var i = 0; i < out.length; i++) {
    if (out[i].$1.trim().isEmpty) {
      var a = i, b = i;
      while (a > 0 && !out[a - 1].$2) {
        a--;
      }
      while (b + 1 < out.length && !out[b + 1].$2) {
        b++;
      }
      if (marked && out.sublist(a, b + 1).every((e) => e.$1.trim().isEmpty)) continue;
    }
    keep.add(out[i].$1);
  }
  return keep;
}

/// 덩어리 높이 [hs] 를 자리에 맞게 [from, to) 묶음으로. 빈 줄([blank])로 시작하지 않는다.
@visibleForTesting
List<(int, int)> packBlocks(
    List<double> hs, List<bool> blank, double Function(int i) room, double slack, int perPage) {
  final out = <(int, int)>[];
  var at = 0;
  while (at < hs.length) {
    while (at < hs.length - 1 && blank[at]) {
      at++;
    }
    final i = out.length, cap = room(i);
    final rest = hs.skip(at).fold(0.0, (a, b) => a + b);
    var to = at + 1;
    if (rest <= cap + (i % perPage == perPage - 1 ? slack : 0)) {
      to = hs.length;
    } else {
      var sum = hs[at];
      while (to < hs.length && sum + hs[to] <= cap) {
        sum += hs[to++];
      }
    }
    out.add((at, to));
    at = to;
  }
  return out;
}

/// 화면에 올리지 않고 [children] 을 [width] 폭으로 놓아 높이를 잰다 (한 번에, 다시 배치되는 일 없이).
List<double> measureHeights(BuildContext context, List<Widget> children, double width) {
  if (children.isEmpty) return const [];
  final focus = FocusManager();
  final owner = BuildOwner(focusManager: focus, onBuildScheduled: () {});
  final root = _MeasureRoot(BoxConstraints.tightFor(width: width));
  final pipeline = PipelineOwner()..rootNode = root;
  RenderObjectToWidgetAdapter<RenderBox> wrap(Widget child) =>
      RenderObjectToWidgetAdapter<RenderBox>(container: root, child: child);
  final element = wrap(MediaQuery(
    data: MediaQuery.of(context),
    child: Directionality(
      textDirection: Directionality.of(context),
      child: DefaultTextStyle(
        style: DefaultTextStyle.of(context).style,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final c in children) RepaintBoundary(child: c)]),
      ),
    ),
  )).attachToRenderTree(owner);
  try {
    root.scheduleInitialLayout();
    pipeline.flushLayout();
    final out = <double>[];
    (root.child! as RenderFlex).visitChildren((c) => out.add((c as RenderBox).size.height));
    return out;
  } finally {
    wrap(const SizedBox()).attachToRenderTree(owner, element);
    owner.buildScope(element);
    owner.finalizeTree();
    pipeline.rootNode = null;
    focus.dispose();
  }
}

class _MeasureRoot extends RenderBox with RenderObjectWithChildMixin<RenderBox> {
  _MeasureRoot(this.constraints);

  @override
  final BoxConstraints constraints;

  @override
  void performLayout() {
    child?.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(child?.size ?? Size.zero);
  }
}

// ───────────────────────── 쪽

/// 해설 한 단에 들어갈 조각: PDF 영역이거나 글.
class SolutionPiece {
  const SolutionPiece.pdf(PdfRegion this.pdf, this.width, this.height) : text = null;
  const SolutionPiece.text(String this.text, this.width, this.height) : pdf = null;
  final PdfRegion? pdf;
  final String? text;
  final double width, height;
}

/// 해설 하나를 쪽으로 나눈 것. 바깥 목록이 쪽, 안쪽이 그 쪽의 단들.
class SolutionPlan {
  const SolutionPlan(this.pages, {this.ready = true});
  final List<List<SolutionPiece>> pages;

  /// 자를 자리를 아직 재는 중이면 false (빈 쪽 하나).
  final bool ready;
  int get count => pages.length;

  /// 마지막 쪽이 차지하는 높이 (화면 px).
  double get lastHeight => pages.last.fold(0, (a, s) => math.max(a, s.height));

  static TextStyle textStyle(Problem p, double fontSize) => TextStyle(
      fontSize: fontSize,
      height: 1.75,
      fontWeight: FontWeight.w400,
      color: AppColors.ink,
      fontFamily: p.texStyle ? AppTheme.texSerif : null);

  static final Map<Object, List<double>> _heights = {};

  /// [first]: 첫 쪽에서 해설이 쓸 수 있는 높이 (문제가 위에 있을 때), [height]: 그다음 쪽들.
  /// 재는 중이면 [SolutionPlan.ready] 가 false 이고, 다 재면 [onReady] 를 부른다.
  static SolutionPlan of(BuildContext context, Problem p,
      {required double fontSize,
      required double column,
      required double height,
      double? first,
      int columns = 1,
      String empty = '',
      required VoidCallback onReady}) {
    final slack = height * kSolutionSlack;
    double room(int i) => math.max(slack, i < columns ? first ?? height : height);
    List<List<SolutionPiece>> pages(List<SolutionPiece> all) => [
          for (var i = 0; i < all.length; i += columns) all.sublist(i, math.min(all.length, i + columns)),
        ];

    final r = p.solutionPdf;
    if (r != null) {
      final k = math.min(fontSize / kPdfBody, column / r.rect.width);
      final width = r.rect.width * k, total = r.rect.height;
      final one = total * k <= room(0) + (columns == 1 ? slack : 0);
      final gaps = one ? const <PdfGap>[] : PdfGaps.known(r);
      if (gaps == null) {
        PdfGaps.of(r).then((_) => onReady());
        return const SolutionPlan([[]], ready: false);
      }
      return SolutionPlan(pages([
        for (final (a, b) in cutPdf(total, gaps, (i) => room(i) / k, slack / k, columns))
          SolutionPiece.pdf(
              PdfRegion(
                  doc: r.doc, page: r.page, rect: PdfBox(r.rect.x0, r.rect.y0 + a, r.rect.x1, r.rect.y0 + b)),
              width,
              (b - a) * k),
      ]));
    }

    final source = p.solution.trim().isEmpty ? empty : p.solution.trim();
    final blocks = solutionBlocks(source);
    final style = textStyle(p, fontSize);
    final key = (p.id, source, fontSize, column, MediaQuery.textScalerOf(context));
    var hs = _heights[key];
    if (hs == null) {
      hs = measureHeights(context, [for (final b in blocks) MathText(b, texStyle: p.texStyle, style: style)], column);
      if (_heights.length >= 60) _heights.remove(_heights.keys.first);
      _heights[key] = hs;
    }
    return SolutionPlan(pages([
      for (final (a, b) in packBlocks(hs, [for (final b in blocks) b.trim().isEmpty], room, slack, columns))
        SolutionPiece.text(blocks.sublist(a, b).join('\n').trimRight(), column, hs.sublist(a, b).fold(0.0, (x, y) => x + y)),
    ]));
  }
}

/// 쪽 하나의 해설 (단들을 나란히).
class SolutionPageBody extends StatelessWidget {
  const SolutionPageBody(this.problem, this.pieces, {super.key, required this.fontSize, this.gap = 0});
  final Problem problem;
  final List<SolutionPiece> pieces;
  final double fontSize, gap;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, s) in pieces.indexed) ...[
          if (i > 0) SizedBox(width: gap),
          SizedBox(
            width: s.width,
            child: s.pdf != null
                ? PdfRegionView.region(s.pdf!)
                : MathText(s.text!, texStyle: problem.texStyle, style: SolutionPlan.textStyle(problem, fontSize)),
          ),
        ],
      ]);
}

/// '해설 1 / 3' 과 오른쪽의 정답 한 줄.
class SolutionHeader extends StatelessWidget {
  const SolutionHeader({super.key, required this.page, required this.count, this.trailing, this.close});
  final int page, count;
  final Widget? trailing;
  final Widget? close;

  /// 이 줄이 차지하는 높이.
  static double heightOf(BuildContext context) => math.max(48, MediaQuery.textScalerOf(context).scale(18) * 1.4 + 18);

  @override
  Widget build(BuildContext context) => SizedBox(
        height: heightOf(context),
        child: Row(children: [
          const Text('해설', style: AppText.section),
          if (count > 1) ...[
            const SizedBox(width: 10),
            Text('${page + 1} / $count', key: const Key('solution-page'), style: AppText.note),
          ],
          const SizedBox(width: 16),
          Expanded(child: Align(alignment: Alignment.centerRight, child: trailing)),
          if (close != null) close!,
        ]),
      );
}
