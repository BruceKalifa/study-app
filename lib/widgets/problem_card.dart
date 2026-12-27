import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../pdf/pdf_view.dart';
import 'answer_math.dart';
import 'common.dart';
import 'math_text.dart';

/// Keys into the printed sheet so the solve screen can find, in page coordinates,
/// where the choices and the answer box are (for pen/finger taps and answer handwriting).
class ExamSheetKeys {
  final GlobalKey root = GlobalKey(debugLabel: 'sheet');
  final GlobalKey answerBox = GlobalKey(debugLabel: 'answer-box');
  final List<GlobalKey> choices = List.generate(8, (i) => GlobalKey(debugLabel: 'choice-$i'));

  /// Rect of [k] in page coordinates (the sheet is laid out at page scale at the page origin).
  Rect? rectOf(GlobalKey k) {
    final root = this.root.currentContext?.findRenderObject();
    final box = k.currentContext?.findRenderObject();
    if (root is! RenderBox || box is! RenderBox || !box.attached || !box.hasSize || !root.attached) return null;
    // include the print-size scaling between the item and the page
    return MatrixUtils.transformRect(box.getTransformTo(root), Offset.zero & box.size);
  }

  Rect? get answerRect => rectOf(answerBox);

  /// 문제지 위에 찍힌 누르는 글자들 ([SheetAction.id] → 자리).
  final Map<String, GlobalKey> _actions = {};
  GlobalKey _action(String id) => _actions.putIfAbsent(id, () => GlobalKey(debugLabel: 'action-$id'));

  /// [pos] 에 있는 누르는 글자. 글자가 작아도 [minSide] (종이 좌표) 만큼은 눌리고, 겹치면 가까운 쪽.
  String? actionAt(Offset pos, {double minSide = 0}) {
    String? best;
    var bestD = double.infinity;
    for (final e in _actions.entries) {
      final r = rectOf(e.value);
      if (r == null) continue;
      final hit = Rect.fromCenter(
          center: r.center, width: math.max(r.width, minSide), height: math.max(r.height, minSide));
      final d = (r.center - pos).distance;
      if (hit.contains(pos) && d < bestD) {
        bestD = d;
        best = e.key;
      }
    }
    return best;
  }

  /// 1-based choice under [pos], or null.
  int? choiceAt(Offset pos, int count) {
    // 정확히 그 위를 먼저, 아니면 둘레 10 까지 (옆 선지의 둘레가 이 선지를 가로채지 않게)
    for (final slack in const [0.0, 10.0]) {
      for (var i = 0; i < count && i < choices.length; i++) {
        final r = rectOf(choices[i]);
        if (r != null && r.inflate(slack).contains(pos)) return i + 1;
      }
    }
    return null;
  }
}

/// 출처·교재 머리표(기출문제 · 학교 · 회차 · 변형(원: …) …)는 앱에서 기본으로 아무에게도 안 보인다 —
/// 올릴 때(웹 교재 창고·변환 도구)만 보면 된다. 선생님이 설정에서 "출처 보기" 를 켠 경우에만 나온다.
bool showsOrigin(BuildContext context) {
  final app = context.getInheritedWidgetOfExactType<AppScope>()?.notifier;
  return app != null && app.isTeacher && app.settings.showOrigin;
}

/// 배점은 문항에 적혀 있을 때만 (0 = 표시하지 않음). 난이도로 지어내지 않는다.
int problemPoints(Problem p) => p.points ?? 0;

/// 문제지 배치 번호 ([InkDocument.sheet]). 1 이하 = 답칸이 330×104 이던 때.
const int kSheetVersion = 2;

/// 문제지 위에 글자로 찍는 버튼 (채점 · 해설 …). 종이가 펜 입력을 받으므로 위젯이 직접 눌리지 않고,
/// 화면이 [ExamSheetKeys.actionAt] 으로 찾아 [onTap] 을 부른다. [id] 는 위젯 Key 로도 쓴다.
class SheetAction {
  const SheetAction(this.id, this.label, this.onTap, {this.color = AppColors.accent, this.math = false});
  final String id;
  final String label;

  /// null 이면 아직 누를 수 없다 (옅게).
  final VoidCallback? onTap;
  final Color color;

  /// [label] 을 수식으로 그린다 (답 후보).
  final bool math;
}

/// The printed part of the page, laid out like a 모의고사 시험지 at page scale (width 1000)
/// under the ink. Everything else on the page is writing space.
class ProblemSheet extends StatelessWidget {
  const ProblemSheet({
    super.key,
    required this.problem,
    required this.number,
    this.color = AppColors.accent,
    required this.keys,
    this.selectedChoice,
    this.revealAnswer = false,
    this.mark,
    this.answerText,
    this.answerNote,
    this.answerBoxEmpty = true,
    this.zoom = 1,
    this.columnFraction = 1,
    this.serif = true,
    this.passage,
    this.passageLabel,
    this.pageShare = 1,
    this.compact = false,
    this.answerInk,
    this.candidates = const [],
    this.gradeAction,
    this.editAction,
    this.status,
    this.statusColor = AppColors.inkMuted,
    this.actions = const [],
  });

  /// 폰: 여백을 줄이고 글자를 읽을 만하게 키운다.
  final bool compact;

  /// 답칸 안 필기가 차지한 자리 (칸 너비를 1 로 본 왼쪽·오른쪽 끝). 읽은 값이 필기를 가리지 않게 쓴다.
  final (double, double)? answerInk;

  /// 읽은 값의 다른 후보들.
  final List<SheetAction> candidates;

  /// 답칸(선지) 옆 "채점".
  final SheetAction? gradeAction;

  /// "직접 입력" — 키패드.
  final SheetAction? editAction;

  /// 답 아래 한 줄: 고른 선지, 채점 결과.
  final String? status;
  final Color statusColor;
  final List<SheetAction> actions;

  /// 지문형: the passage printed with the question (left column in landscape, on top in portrait).
  final Passage? passage;

  /// e.g. "[1~3] 다음 글을 읽고 물음에 답하시오."
  final String? passageLabel;

  /// 종이 너비 중 이 문제지가 차지하는 몫 (세로 화면: 0.5 — 왼쪽 절반에 문제, 오른쪽 절반은 풀이 공간).
  /// 글자 크기는 그대로고 문제지만 그만큼 좁게 놓인다.
  final double pageShare;

  final Problem problem;
  final int number;
  final Color color;
  final ExamSheetKeys keys;
  final int? selectedChoice;

  /// Show the correct choice / answer (after grading).
  final bool revealAnswer;

  /// Teacher-style red mark over the number: true = ○, false = ╱, null = none.
  final bool? mark;

  /// Short answer as recognised from the answer box (or typed).
  final String? answerText;

  /// Small status line under the answer box (e.g. "인식 중…").
  final String? answerNote;
  final bool answerBoxEmpty;

  /// Print size relative to the page (< 1 in landscape, where the page is shown much wider,
  /// so the text keeps the same size on screen as in portrait).
  final double zoom;

  /// Share of the line the problem column takes (narrower in landscape: the right side is for solving).
  final double columnFraction;
  final bool serif;

  static const double _indent = 58;
  static const double _margin = 64;
  static const double _compactMargin = 28;

  /// 문제가 시작하는 높이. 예전 머리글이 있던 자리와 같아서 저장된 필기와 문제가 어긋나지 않는다.
  static const double _top = 181;
  static const double _compactTop = 116;

  static double _widthOf(double zoom) => 1000 / zoom.clamp(0.4, 2.0);

  /// 문제 단의 왼쪽 글 시작선과 오른쪽 끝 (종이 좌표) — 모눈이 사라지는 자리, 아래 줄 맞춤에 쓴다.
  static (double, double) columnSpan(
      {required double zoom, required double columnFraction, double pageShare = 1, bool compact = false}) {
    final w = _widthOf(zoom), m = compact ? _compactMargin : _margin;
    final perUnit = 1000 * pageShare / w;
    return (
      (m + (compact ? 0 : _indent)) * perUnit,
      (m + (w - m * 2) * columnFraction.clamp(0.3, 1.0)) * perUnit,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = problem;
    final face = serif ? (p.texStyle ? AppTheme.texSerif : AppTheme.serif) : AppTheme.font;
    final correctChoice = int.tryParse(p.answer);
    final contentWidth = _widthOf(zoom);
    final line = contentWidth - (compact ? _compactMargin : _margin) * 2;
    final sideBySide = passage != null && columnFraction < 1;
    // 문제 칸(지문형이면 지문+문제)이 차지하는 너비 — 나머지는 풀이 공간
    final leftLine = line * columnFraction.clamp(0.3, 1.0);
    final columnWidth = sideBySide ? leftLine * 0.47 : leftLine;
    // laid out wider and scaled down to the page width; [keys.root] stays in page coordinates
    final sheet = SizedBox(
      key: keys.root,
      width: 1000 * pageShare,
      child: FittedBox(
        fit: BoxFit.fitWidth,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: contentWidth,
          child: _content(context, p, face, correctChoice, columnWidth, leftLine, sideBySide),
        ),
      ),
    );
    // 종이가 너비를 1000 으로 못박아 주므로, 일부만 쓸 때는 왼쪽 위에 붙여 놓는다
    return pageShare < 1 ? Align(alignment: Alignment.topLeft, heightFactor: 1, child: sheet) : sheet;
  }

  Widget _passageBox(Passage ps, bool origin) {
    final paras = ps.body.split(RegExp(r'\n\s*\n'));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(passageLabel ?? '다음 글을 읽고 물음에 답하시오.',
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, height: 1.5)),
      const SizedBox(height: 14),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(26, 22, 26, 14),
        decoration: BoxDecoration(border: Border.all(color: AppColors.ink, width: 1.2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final para in paras)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: MathText('\u3000${para.trim()}', style: const TextStyle(fontSize: 23, height: 1.8)),
            ),
          if (origin && (ps.source ?? '').isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: Text(ps.source!, style: const TextStyle(fontSize: 17, color: AppColors.inkMuted)),
            ),
        ]),
      ),
    ]);
  }

  /// 과목 · 단원 — 작고 옅게.
  Widget _unitLine(Problem p, bool origin) => DefaultTextStyle(
        style: const TextStyle(
            fontFamily: AppTheme.font, fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.inkMuted, height: 1.3),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Text([p.subjectName, p.unit, if (p.topic.isNotEmpty) p.topic].where((t) => t.isNotEmpty).join('  ·  '),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 12),
          DifficultyDots(p.difficulty, color: AppColors.inkMuted, size: 5),
          if (origin && p.source != null && p.label == null) ...[
            const SizedBox(width: 12),
            Flexible(child: Text(p.source!, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          if (p.isVariant || p.isTwin) ...[
            const SizedBox(width: 12),
            const Text('변형', style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.w600)),
          ],
        ]),
      );

  Widget _markOver(Size size) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => CustomPaint(size: size, painter: _MarkPainter(correct: mark!, progress: t)),
      );

  /// 큰 문제 번호 (채점하면 그 위에 빨간 ○ · ╱).
  Widget _bigNumber() => Stack(clipBehavior: Clip.none, children: [
        Text('$number', style: TextStyle(fontSize: compact ? 52 : 72, fontWeight: FontWeight.w700, height: 1)),
        if (mark != null) Positioned(left: -28, top: -16, child: _markOver(const Size(100, 96))),
      ]);

  /// 문제 위 빈 곳의 맨 아래에 단원과 번호를 놓는다. 높이가 늘 같아 문제 자리가 흔들리지 않는다.
  Widget _head({Widget? unit, Widget? number, double indent = 0}) => Container(
        height: compact ? _compactTop : _top,
        padding: EdgeInsets.only(left: indent, bottom: number == null ? 16 : 12),
        alignment: Alignment.bottomLeft,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (unit != null) unit,
          if (unit != null && number != null) const SizedBox(height: 18),
          if (number != null) number,
        ]),
      );

  Widget _content(BuildContext context, Problem p, String face, int? correctChoice, double columnWidth, double line,
      bool sideBySide) {
    final ps = passage;
    final origin = showsOrigin(context);
    final stacked = ps != null && !sideBySide;
    final column = _problemColumn(p, correctChoice, columnWidth, origin, stacked);
    final unit = SizedBox(width: math.min(line, sideBySide ? line * 0.49 : columnWidth), child: _unitLine(p, origin));
    // 원본 PDF 에는 번호가 이미 찍혀 있다
    final big = p.pdf == null ? _bigNumber() : null;
    final indent = compact || p.pdf != null ? 0.0 : _indent;
    final m = compact ? _compactMargin : _margin;
    return DefaultTextStyle(
      style: TextStyle(fontFamily: face, fontSize: 25, height: 1.75, color: AppColors.ink),
      child: Padding(
        padding: EdgeInsets.fromLTRB(m, 0, m, 24),
        child: sideBySide
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: line * 0.49,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _head(unit: unit),
                    _passageBox(ps!, origin),
                  ]),
                ),
                SizedBox(width: line * 0.04),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _head(number: big, indent: indent),
                  column,
                ]),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _head(unit: unit, number: stacked ? null : big, indent: stacked ? 0 : indent),
                if (ps != null) ...[_passageBox(ps, origin), const SizedBox(height: 36)],
                column,
              ]),
      ),
    );
  }

  /// 원본 PDF 문항: PDF 영역을 그대로, 객관식은 PDF 에 찍힌 ①~⑤ 자리를 눌러 고른다.
  Widget _pdfColumn(Problem p, PdfRegion r, int? correctChoice, double columnWidth) {
    // 원문 글자(약 9~10pt)가 앱 글자(25)와 비슷한 크기가 되도록, 칸보다 넓으면 칸에 맞춘다
    final width = math.min(columnWidth, r.rect.width * kPdfUnitsPerPt);
    final count = p.choiceCount;
    final overlay = p.isChoice && r.choices.isNotEmpty
        ? LayoutBuilder(builder: (context, box) {
            final k = box.maxWidth / r.rect.width;
            // 같은 줄의 다음 선지 글자 앞에서 누르는 자리를 끊는다
            double nextLeft(int i) {
              var x = double.infinity;
              for (final o in r.choices) {
                final sameRow = o.y0 < r.choices[i].y1 && o.y1 > r.choices[i].y0;
                if (sameRow && o.x0 > r.choices[i].x0) x = math.min(x, o.x0);
              }
              return (x - r.rect.x0) * k;
            }

            return Stack(children: [
              for (var i = 0; i < r.choices.length && i < count; i++)
                _PdfChoice(
                  key: Key('choice-${i + 1}'),
                  keyForTap: i < keys.choices.length ? keys.choices[i] : null,
                  glyph: Rect.fromLTRB((r.choices[i].x0 - r.rect.x0) * k, (r.choices[i].y0 - r.rect.y0) * k,
                      (r.choices[i].x1 - r.rect.x0) * k, (r.choices[i].y1 - r.rect.y0) * k),
                  nextLeft: nextLeft(i),
                  selected: selectedChoice == i + 1,
                  correct: revealAnswer && correctChoice == i + 1,
                ),
            ]);
          })
        : null;
    return SizedBox(
      width: columnWidth,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Stack(clipBehavior: Clip.none, children: [
          SizedBox(width: width, child: PdfRegionView.region(r, overlay: overlay)),
          if (mark != null) Positioned(left: -40, top: -18, child: _markOver(const Size(66, 62))),
        ]),
        // 원문에 선지 자리를 못 찾은 객관식: 번호만 아래에 따로
        if (p.isChoice && r.choices.isEmpty) ...[
          const SizedBox(height: 22),
          _Choices(
            minCell: compact ? 140 : 96,
            choices: [for (var i = 0; i < count; i++) ''],
            keys: keys.choices,
            selected: selectedChoice,
            correct: revealAnswer ? correctChoice : null,
            color: color,
          ),
        ],
        ..._answerPart(p, 0),
      ]),
    );
  }

  /// 문제 아래: 답칸(단답형) · 서술형 안내, 그 아래 고른 것·채점·결과. 어느 문항이든 같은 꼴이다.
  List<Widget> _answerPart(Problem p, double indent) {
    final grade = gradeAction;
    final tail = [
      if (status != null)
        MathText(status!,
            key: mark == null ? null : const Key('grade-result'),
            style: TextStyle(
                fontFamily: AppTheme.font, fontSize: 21, height: 1.4, fontWeight: FontWeight.w600, color: statusColor)),
      if (grade != null && !p.isShort) _SheetButton(grade, keys),
      for (final a in actions) _SheetButton(a, keys),
    ];
    return [
      if (p.isEssay && mark == null) ...[
        const SizedBox(height: 22),
        Padding(padding: EdgeInsets.only(left: indent), child: const _EssayHint()),
      ],
      if (p.isShort) ...[
        const SizedBox(height: 22),
        Padding(
          padding: EdgeInsets.only(left: indent),
          child: _AnswerBox(
            keys: keys,
            unit: p.answerUnit ?? '',
            empty: answerBoxEmpty,
            text: answerText ?? '',
            textColor: mark == null ? AppColors.accent : (mark! ? AppColors.correct : AppColors.wrong),
            ink: answerInk,
            note: answerNote,
            grade: grade,
            candidates: candidates,
            edit: editAction,
            compact: compact,
          ),
        ),
      ],
      if (tail.isNotEmpty) ...[
        const SizedBox(height: 18),
        Padding(
          padding: EdgeInsets.only(left: indent),
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 34, runSpacing: 8, children: tail),
        ),
      ],
    ];
  }

  Widget _problemColumn(Problem p, int? correctChoice, double columnWidth, bool origin, bool stacked) {
    final pdf = p.pdf;
    if (pdf != null) return _pdfColumn(p, pdf, correctChoice, columnWidth);
    final indent = compact ? 0.0 : _indent;
    return SizedBox(
              width: columnWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (compact && stacked) ...[_bigNumber(), const SizedBox(height: 12)],
                  if (origin && p.label != null)
                    Padding(
                      padding: EdgeInsets.only(left: indent, bottom: 12),
                      child: TexLabel(p, fontSize: 17),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: indent,
                        // 지문이 위에 있으면 번호는 문제 왼쪽에 (문제 자리를 밀지 않게)
                        child: stacked && !compact
                            ? Stack(clipBehavior: Clip.none, children: [
                                Text('$number.',
                                    style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, height: 1.55)),
                                if (mark != null)
                                  Positioned(left: -13, top: -10, child: _markOver(const Size(66, 62))),
                              ])
                            : null,
                      ),
                      Expanded(
                        // a stem that ends with a table gets its 배점 on the next line
                        child: MathText(_stemWithPoints(p),
                            texStyle: p.texStyle,
                            mathScale: p.texStyle ? texMathScale : 1.06,
                            style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w400)),
                      ),
                    ],
                  ),
                  if (p.boxItems.isNotEmpty) ...[
                    const SizedBox(height: 26),
                    Padding(
                      padding: EdgeInsets.only(left: indent),
                      child: _BoxItems(items: p.boxItems),
                    ),
                  ],
                  if (p.isChoice && p.choices.isNotEmpty) ...[
                    const SizedBox(height: 26),
                    Padding(
                      padding: EdgeInsets.only(left: math.max(0, indent - 6)),
                      child: _Choices(
                        minCell: compact ? 140 : 96,
                        choices: p.choices,
                        keys: keys.choices,
                        selected: selectedChoice,
                        correct: revealAnswer ? correctChoice : null,
                        color: color,
                      ),
                    ),
                  ],
                  ..._answerPart(p, indent),
                ],
              ),
            );
  }
}

/// The stem with its 배점; a stem that ends with a table or a block gets it on the next line.
String _stemWithPoints(Problem p) {
  final pts = problemPoints(p);
  if (pts <= 0) return p.stem;
  final last = p.stem.trimRight().split('\n').last.trim();
  final block = last.startsWith('|') || last.startsWith(r'$$') || last.startsWith('[[');
  return block ? '${p.stem}\n[$pts점]' : '${p.stem}  [$pts점]';
}

/// 원문 수식 글꼴 크기: 본문(Noto Serif KR, 원문 Scale 0.92)보다 조금 크게.
const double texMathScale = 1.08;

/// 교재 머리표: 검은(또는 주황) 상자에 흰 글씨 + 옅은 회색 출처 — TeX 원문의 \TagBox.
class TexLabel extends StatelessWidget {
  const TexLabel(this.problem, {super.key, this.fontSize = 13});
  final Problem problem;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final p = problem;
    final src = p.source ?? '';
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: fontSize * 0.6,
      runSpacing: 4,
      children: [
        Container(
          padding: EdgeInsets.symmetric(horizontal: fontSize * 0.42, vertical: fontSize * 0.14),
          color: p.labelColor != null ? Color(p.labelColor!) : (p.labelAccent ? AppTheme.texAccent : Colors.black),
          child: Text(p.label ?? '',
              style: TextStyle(
                  fontFamily: AppTheme.font, fontSize: fontSize, height: 1.3, fontWeight: FontWeight.w600, color: Colors.white)),
        ),
        if (src.isNotEmpty)
          Text(src,
              style: TextStyle(fontFamily: AppTheme.font, fontSize: fontSize, height: 1.3, color: AppTheme.texFaint)),
      ],
    );
  }
}

/// Teacher's red pen: ○ for correct, a slash for wrong.
class _MarkPainter extends CustomPainter {
  _MarkPainter({required this.correct, required this.progress});
  final bool correct;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.wrong.withValues(alpha: 0.88)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.5
      ..strokeCap = StrokeCap.round;
    if (correct) {
      final rect = Rect.fromLTWH(4, 4, size.width - 8, size.height - 8);
      canvas.drawArc(rect, -math.pi * 0.62, math.pi * 2.08 * progress, false, paint);
    } else {
      final a = Offset(size.width * 0.86, size.height * 0.06);
      final b = Offset(size.width * 0.14, size.height * 0.96);
      canvas.drawLine(a, Offset.lerp(a, b, progress)!, paint);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.progress != progress || old.correct != correct;
}

class _BoxItems extends StatelessWidget {
  const _BoxItems({required this.items});
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CustomPaint(
          painter: const _GapBoxPainter(),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(26, 30, 26, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final it in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: MathText(it, style: const TextStyle(fontSize: 23)),
                  ),
              ],
            ),
          ),
        ),
        const Positioned(
          top: -17,
          left: 0,
          right: 0,
          child: Center(child: Text('<보 기>', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700))),
        ),
      ],
    );
  }
}

/// 〈보기〉 상자: 위 테두리 가운데를 글자만큼 비운다 (종이 색을 덧칠하지 않게).
class _GapBoxPainter extends CustomPainter {
  const _GapBoxPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const half = 48.0;
    final c = size.width / 2;
    canvas.drawPath(
        Path()
          ..moveTo(c - half, 0)
          ..lineTo(0, 0)
          ..lineTo(0, size.height)
          ..lineTo(size.width, size.height)
          ..lineTo(size.width, 0)
          ..lineTo(c + half, 0),
        Paint()
          ..color = AppColors.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _Choices extends StatelessWidget {
  const _Choices({
    required this.choices,
    required this.keys,
    required this.selected,
    required this.correct,
    required this.color,
    this.minCell = 96,
  });
  final List<String> choices;

  /// 선지 한 칸의 최소 너비. 폰은 넉넉히 잡아 글자가 작아지지 않게 한다.
  final double minCell;
  final List<GlobalKey> keys;
  final int? selected;
  final int? correct;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final longest = choices.fold<int>(0, (m, c) => math.max(m, MathText.plain(c).length));
    return LayoutBuilder(builder: (context, box) => _rows(longest, box.maxWidth));
  }

  Widget _rows(int longest, double width) {
    var perRow = longest <= 6 ? 5 : (longest <= 16 ? 3 : (longest <= 26 ? 2 : 1));
    // 칸이 좁으면(태블릿 세로) 한 줄에 덜 놓는다 — 번호와 글자가 겹치지 않게
    while (perRow > 1 && width / perRow < minCell) {
      perRow = perRow == 5 ? 3 : perRow - 1;
    }
    final rows = <List<int>>[];
    for (var i = 0; i < choices.length; i += perRow) {
      rows.add([for (var j = i; j < i + perRow && j < choices.length; j++) j]);
    }
    return Column(
      children: [
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final i in row)
                  Expanded(
                    child: Container(
                      key: Key('choice-${i + 1}'),
                      child: KeyedSubtree(
                        key: i < keys.length ? keys[i] : null,
                        child: _ChoiceItem(
                          n: i + 1,
                          text: choices[i],
                          selected: selected == i + 1,
                          correct: correct == null ? null : correct == i + 1,
                          color: color,
                        ),
                      ),
                    ),
                  ),
                for (var k = row.length; k < perRow; k++) const Expanded(child: SizedBox()),
              ],
            ),
          ),
      ],
    );
  }
}

/// 원본 PDF 의 선지 글자(①…) 위 — 누르는 자리(글자보다 넉넉히)와 고른 표시.
class _PdfChoice extends StatelessWidget {
  const _PdfChoice(
      {super.key,
      required this.keyForTap,
      required this.glyph,
      required this.nextLeft,
      required this.selected,
      required this.correct});
  final GlobalKey? keyForTap;
  final Rect glyph;

  /// 같은 줄 다음 선지 글자의 왼쪽 (없으면 무한대).
  final double nextLeft;
  final bool selected;
  final bool correct;

  @override
  Widget build(BuildContext context) {
    final d = math.max(glyph.width, glyph.height);
    final c = glyph.center;
    // 누르는 자리: 글자 왼쪽 조금 ~ 오른쪽으로 글자 4개만큼 (선지 글이 이어지는 쪽)
    final hit = Rect.fromLTRB(glyph.left - d * 0.8, glyph.top - d * 0.9, math.max(glyph.right, math.min(glyph.right + d * 4, nextLeft - d * 0.8)), glyph.bottom + d * 0.9);
    return Stack(clipBehavior: Clip.none, children: [
      Positioned.fromRect(rect: hit, child: KeyedSubtree(key: keyForTap, child: const SizedBox.expand())),
      if (selected)
        Positioned(
          left: c.dx - d * 0.62,
          top: c.dy - d * 0.62,
          child: IgnorePointer(
            child: Container(
              width: d * 1.24,
              height: d * 1.24,
              decoration: BoxDecoration(shape: BoxShape.circle, color: AppColors.accent.withValues(alpha: 0.33)),
            ),
          ),
        ),
      if (correct)
        Positioned(
          left: c.dx - d * 0.95,
          top: c.dy - d * 0.95,
          child: IgnorePointer(
            child: Container(
              width: d * 1.9,
              height: d * 1.9,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.wrong, width: 3)),
            ),
          ),
        ),
    ]);
  }
}

/// 원본 PDF 를 문제지에 놓을 때 1포인트 = 몇 단위 (원문 9~10pt 글자가 앱 본문 글자 25 와 비슷하게).
const double kPdfUnitsPerPt = 2.6;

class _ChoiceItem extends StatelessWidget {
  const _ChoiceItem({required this.n, required this.text, required this.selected, required this.correct, required this.color});
  final int n;
  final String text;
  final bool selected;
  final bool? correct;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // tap target is the whole item; generous vertical padding makes it easy to hit with a finger
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 8, 10, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 50,
            height: 42,
            child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? color : Colors.transparent,
                  border: Border.all(color: selected ? color : AppColors.ink, width: 1.6),
                ),
                child: Text('$n',
                    style: TextStyle(
                        fontFamily: AppTheme.font,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        height: 1.0,
                        color: selected ? Colors.white : AppColors.ink)),
              ),
              if (correct == true)
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.wrong, width: 3.5),
                  ),
                ),
            ]),
          ),
          const SizedBox(width: 6),
          Expanded(child: MathText(text, style: const TextStyle(fontSize: 24))),
        ],
      ),
    );
  }
}

/// 서술형: 답칸 대신 안내 한 줄 (오른쪽 빈 곳 전체가 풀이 공간).
class _EssayHint extends StatelessWidget {
  const _EssayHint();
  @override
  Widget build(BuildContext context) => const Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 14, children: [
        Text('서술형',
            style: TextStyle(
                fontFamily: AppTheme.font, fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.ink, height: 1.4)),
        Text('풀이 과정을 자세히 쓰고, 다 쓰면 스스로 채점해요',
            style: TextStyle(fontFamily: AppTheme.font, fontSize: 17, color: AppColors.inkMuted, height: 1.4)),
      ]);
}

/// 문제지에 글자로 찍힌 버튼 ([SheetAction]).
class _SheetButton extends StatelessWidget {
  const _SheetButton(this.action, this.keys, {this.fontSize = 21});
  final SheetAction action;
  final ExamSheetKeys keys;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final a = action;
    // 답이 정해지면 "채점" 이 또렷해진다: 굵은 글자와 밑줄 (자리는 그대로)
    final ready = a.id == 'submit' && a.onTap != null;
    final style = TextStyle(
        fontFamily: AppTheme.font,
        fontSize: fontSize,
        height: 1.4,
        fontWeight: ready ? FontWeight.w800 : FontWeight.w600,
        color: a.onTap == null ? AppColors.lineStrong : a.color);
    return KeyedSubtree(
      key: keys._action(a.id),
      child: Semantics(
        key: Key(a.id),
        button: true,
        enabled: a.onTap != null,
        onTap: a.onTap,
        child: DecoratedBox(
          key: ready ? const Key('submit-ready') : null,
          decoration: BoxDecoration(border: ready ? Border(bottom: BorderSide(color: a.color, width: 3)) : null),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: a.math ? MathText(answerMath(a.label), style: style) : Text(a.label, softWrap: false, style: style),
          ),
        ),
      ),
    );
  }
}

/// 답칸: 네 모서리 꺾쇠만 있고, 읽은 값은 칸 안 오른쪽에 파란 수식으로. 옆에 "채점".
class _AnswerBox extends StatelessWidget {
  const _AnswerBox({
    required this.keys,
    required this.unit,
    required this.empty,
    required this.text,
    required this.textColor,
    required this.ink,
    required this.note,
    required this.grade,
    required this.candidates,
    required this.edit,
    required this.compact,
  });
  final ExamSheetKeys keys;
  final String unit;
  final bool empty;
  final String text;
  final Color textColor;
  final (double, double)? ink;
  final String? note;
  final SheetAction? grade;
  final List<SheetAction> candidates;
  final SheetAction? edit;
  final bool compact;

  /// "채점" 이 들어갈 너비. 채점한 뒤에도 비워 두어 답칸 크기가 바뀌지 않는다.
  static const double _gradeWidth = 112;
  static const double _valueSize = 40;

  /// 읽은 값이 차지할 너비 어림 (분수는 위아래 중 긴 쪽).
  static double _estimate(String t) {
    final longest = t.split(RegExp(r'[+=,]')).fold<double>(0, (sum, part) {
      final f = part.split('/').map((x) => x.replaceAll(RegExp(r'[()\s]'), '').length);
      return sum + f.reduce(math.max) + (sum > 0 ? 1.4 : 0);
    });
    return math.max(1, longest) * _valueSize * 0.6 + 8;
  }

  @override
  Widget build(BuildContext context) {
    const sans = AppTheme.font;
    const small = TextStyle(fontFamily: sans, fontSize: 17, height: 1.4, color: AppColors.inkMuted, fontWeight: FontWeight.w500);
    return LayoutBuilder(builder: (context, box) {
      final col = box.maxWidth.isFinite ? box.maxWidth : 700.0;
      // 칸이 좁으면 답칸도 줄인다 (단위 글자가 한 글자씩 세로로 서지 않게)
      final unitW = unit.isEmpty ? 0.0 : math.min(160.0, 26.0 * unit.length + 14);
      // 옆에 "채점" 을 둘 자리가 없으면(태블릿 세로) 아래 줄로 내린다. 예전 답칸(330)보다 좁아지지 않게.
      final beside = col - unitW - _gradeWidth >= 330;
      final boxW = beside ? math.min(560.0, col - unitW - _gradeWidth) : math.max(160.0, col - unitW);
      final boxH = compact ? 132.0 : 168.0;

      final value = text.isEmpty
          ? null
          : MathText(answerMath(text),
              key: const Key('recognized-answer'),
              style: TextStyle(
                  fontFamily: sans, fontSize: _valueSize, height: 1.3, fontWeight: FontWeight.w500, color: textColor));
      // 필기 오른쪽에 자리가 있으면 칸 안에, 없으면 칸 아래에 (필기를 가리지 않게)
      const pad = 24.0;
      final free = boxW - pad - (ink == null || empty ? pad : math.max(pad, ink!.$2 * boxW + 18));
      final inside = value != null && free >= math.min(_estimate(text), boxW - pad * 2) * 0.7;

      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          SizedBox(
            key: keys.answerBox,
            width: boxW,
            height: boxH,
            child: CustomPaint(
              painter: const _CornerPainter(),
              child: Stack(children: [
                if (empty && value == null)
                  const Center(
                    child: Text('여기에 답을 쓰세요',
                        style: TextStyle(fontFamily: sans, fontSize: 17, color: AppColors.lineStrong, height: 1.4)),
                  ),
                if (inside)
                  Positioned(
                    right: pad,
                    top: 10,
                    bottom: 10,
                    width: free,
                    child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: value),
                  ),
              ]),
            ),
          ),
          if (unit.isNotEmpty) ...[
            const SizedBox(width: 14),
            Flexible(
                child: Text(unit, maxLines: 1, softWrap: false, overflow: TextOverflow.fade, style: const TextStyle(fontSize: 26))),
          ],
          if (beside && grade != null) ...[
            const SizedBox(width: 38),
            _SheetButton(grade!, keys, fontSize: 25),
          ],
        ]),
        if (value != null && !inside)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: col),
              child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: value),
            ),
          ),
        if (grade != null || note != null || edit != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 30, runSpacing: 4, children: [
              if (!beside && grade != null) _SheetButton(grade!, keys, fontSize: 25),
              if (note != null) Text(note!, style: small),
              if (candidates.isNotEmpty) ...[
                const Text('다른 후보', style: small),
                for (final c in candidates) _SheetButton(c, keys, fontSize: 22),
              ],
              if (edit != null) _SheetButton(edit!, keys, fontSize: 17),
            ]),
          ),
      ]);
    });
  }
}

/// 답칸 네 모서리의 꺾쇠.
class _CornerPainter extends CustomPainter {
  const _CornerPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const a = 22.0;
    final w = size.width, h = size.height;
    canvas.drawPath(
        Path()
          ..moveTo(0, a)
          ..lineTo(0, 0)
          ..lineTo(a, 0)
          ..moveTo(w - a, 0)
          ..lineTo(w, 0)
          ..lineTo(w, a)
          ..moveTo(w, h - a)
          ..lineTo(w, h)
          ..lineTo(w - a, h)
          ..moveTo(a, h)
          ..lineTo(0, h)
          ..lineTo(0, h - a),
        Paint()
          ..color = AppColors.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
