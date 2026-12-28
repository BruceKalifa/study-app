import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/grader.dart';
import '../core/problem.dart';
import '../screens/concept_screen.dart';
import 'answer_math.dart';
import 'math_text.dart';
import 'problem_stem.dart';
import 'solution_pages.dart';
import 'study_tracked.dart';
import 'page_turn.dart';

/// Result shown after grading.
class GradedAnswer {
  final String given;
  final bool correct;
  final String expectedDisplay;
  const GradedAnswer(this.given, this.correct, this.expectedDisplay);
}

String expectedDisplay(Problem p) {
  if (p.isEssay) return p.answer.isEmpty ? '${p.essayMax}점 만점' : p.answer;
  if (p.isChoice) {
    final n = int.tryParse(p.answer);
    return n == null ? p.answer : circled(n);
  }
  final u = p.answerUnit;
  return u == null || u.isEmpty ? p.answer : '${p.answer} $u';
}

/// How an answer reads in the UI ("3번" for a choice, "12 m/s" for a short answer).
String answerDisplay(Problem p, String answer) {
  if (p.isEssay) return answer;
  if (p.isChoice) return circled(int.tryParse(answer) ?? 0);
  final u = p.answerUnit;
  return u == null || u.isEmpty ? answer : '$answer $u';
}

/// Grades with the shared grader and formats the expected answer.
GradedAnswer gradeAnswer(Problem p, String input) {
  final r = Grader.grade(p, input);
  return GradedAnswer(input, r.correct, expectedDisplay(p));
}

/// Bottom sheet to type / fix a short answer (other recognition candidates + keypad).
/// Returns the new answer, '' to clear it, or null when cancelled.
/// [onGrade] 가 있으면 "바로 채점" 단추가 생긴다: 누르면 [onGrade] 를 부르고 답을 돌려주며 닫는다.
Future<String?> showAnswerKeypad(
  BuildContext context, {
  required Problem problem,
  String initial = '',
  List<String> candidates = const [],
  Color color = AppColors.blue,
  VoidCallback? onGrade,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    elevation: 0,
    barrierColor: AppColors.ink.withValues(alpha: 0.18),
    builder: (ctx) =>
        _KeypadSheet(problem: problem, initial: initial, candidates: candidates, color: color, onGrade: onGrade),
  );
}

class _KeypadSheet extends StatefulWidget {
  const _KeypadSheet(
      {required this.problem, required this.initial, required this.candidates, required this.color, this.onGrade});
  final Problem problem;
  final String initial;
  final List<String> candidates;
  final Color color;
  final VoidCallback? onGrade;

  @override
  State<_KeypadSheet> createState() => _KeypadSheetState();
}

class _KeypadSheetState extends State<_KeypadSheet> {
  late String _t = widget.initial;

  void _onKey(String k) {
    setState(() {
      if (k == '⌫') {
        // 함수는 한 번에 넣었으니 한 번에 지운다: "2ln(" → "2"
        final fn = AnswerKeypad.functionTail.firstMatch(_t);
        if (_t.isNotEmpty) _t = _t.substring(0, fn?.start ?? _t.length - 1);
      } else if (k == 'C') {
        _t = '';
      } else {
        _t += AnswerKeypad.functions.contains(k) ? '$k(' : k;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final unit = widget.problem.answerUnit;
    final layout = AppLayout.of(context);
    final short = layout.short; // 폰 가로: 안내를 빼고 높이를 줄여 한 화면에
    final button = short ? 46.0 : 54.0;
    final others = widget.candidates.where((c) => c != _t).toList();
    return SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, short ? 8 : 20, 20, short ? 8 : 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (!short) const Text('복소수는 i, 여러 답은 ± 나 쉼표로 써요',
                  style: TextStyle(fontSize: 14, color: AppColors.inkMuted, fontWeight: FontWeight.w500)),
              Container(
                height: short ? 50 : 72,
                margin: EdgeInsets.only(top: short ? 0 : 12),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                decoration: BoxDecoration(color: AppColors.panel, borderRadius: BorderRadius.circular(AppTheme.radius)),
                child: Row(children: [
                  // 답은 늘 한 줄 — 길면 글자를 줄인다 (좁을 때 숫자가 한 글자씩 세로로 서지 않게)
                  Expanded(
                    flex: 3,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(children: [
                        Text(_t.isEmpty ? '답' : _t,
                            key: const Key('keypad-value'),
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w600,
                                color: _t.isEmpty ? AppColors.lineStrong : AppColors.ink)),
                        // 분수·루트는 수식 모양으로도 보여 준다
                        if (answerMath(_t).contains(RegExp(r'\\|\^'))) ...[
                          const SizedBox(width: 28),
                          MathText(answerMath(_t), style: TextStyle(fontSize: 26, color: widget.color)),
                        ],
                      ]),
                    ),
                  ),
                  if (unit != null && unit.isNotEmpty)
                    Flexible(
                      child: Text(unit,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
                    ),
                ]),
              ),
              if (others.isNotEmpty && !short) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 9),
                    child: Text('다른 후보', style: TextStyle(color: AppColors.inkMuted, fontWeight: FontWeight.w500)),
                  ),
                  for (final c in others)
                    TextButton(
                      onPressed: () => setState(() => _t = c),
                      style: TextButton.styleFrom(foregroundColor: AppColors.ink, minimumSize: const Size(44, 44)),
                      child: MathText(answerMath(c), style: const TextStyle(fontSize: 18, color: AppColors.ink)),
                    ),
                ]),
              ],
              SizedBox(height: short ? 8 : 12),
              SizedBox(height: short ? 200 : 350, child: AnswerKeypad(onKey: _onKey, wide: short)),
              SizedBox(height: short ? 8 : 12),
              Row(children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    style: TextButton.styleFrom(minimumSize: Size.fromHeight(button), foregroundColor: AppColors.inkSoft),
                    child: const Text('취소'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: TextButton(
                    key: const Key('keypad-ok'),
                    onPressed: () => Navigator.pop(context, _t.trim()),
                    style: TextButton.styleFrom(
                        minimumSize: Size.fromHeight(button),
                        foregroundColor: widget.onGrade == null ? widget.color : AppColors.ink),
                    child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('이 답으로 할게요', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                  ),
                ),
                if (widget.onGrade != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      key: const Key('keypad-grade'),
                      onPressed: _t.trim().isEmpty
                          ? null
                          : () {
                              widget.onGrade!();
                              Navigator.pop(context, _t.trim());
                            },
                      style: FilledButton.styleFrom(
                          minimumSize: Size.fromHeight(button),
                          backgroundColor: widget.color,
                          padding: const EdgeInsets.symmetric(horizontal: 8)),
                      child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('바로 채점', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                    ),
                  ),
                ],
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

class AnswerKeypad extends StatelessWidget {
  const AnswerKeypad({super.key, required this.onKey, this.wide = false});
  final ValueChanged<String> onKey;

  /// 낮고 넓은 화면(폰 가로): 함수와 문자를 윗줄 대신 맨 왼쪽 두 칸에 놓는다.
  final bool wide;

  /// 누르면 "ln(" 처럼 여는 괄호까지 들어간다.
  static const functions = {'ln', 'log', 'sin', 'cos', 'tan'};
  static final functionTail = RegExp(r'(?:ln|log|sin|cos|tan)\($');
  static const _words = ['ln', 'log', 'sin', 'cos', 'tan', 'x', 't', '×'];

  /// 왼쪽: 숫자·분수·√·π (4열)
  static const _keys = [
    ['7', '8', '9', '/'],
    ['4', '5', '6', '√'],
    ['1', '2', '3', 'π'],
    ['-', '0', '.', '⌫'],
  ];

  /// 오른쪽: 복소수(i)·±·구간 기호 등 (5열)
  static const symbolKeys = [
    ['+', '(', ')', '^', 'i'],
    ['±', '∞', 'e', ',', '∪'],
    ['[', ']', '≤', '≥', '<'],
    ['>', '{', '}', '°', 'θ'],
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (!wide) Expanded(child: Row(children: [for (final k in _words) Expanded(child: _key(k, symbol: true))])),
        for (var r = 0; r < _keys.length; r++)
          Expanded(
            child: Row(
              children: [
                if (wide) ...[
                  Expanded(
                    flex: 2,
                    child: Row(children: [
                      for (final k in _words.sublist(r * 2, r * 2 + 2)) Expanded(child: _key(k, symbol: true)),
                    ]),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  flex: 4,
                  child: Row(children: [for (final k in _keys[r]) Expanded(child: _key(k))]),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 5,
                  child: Row(children: [for (final k in symbolKeys[r]) Expanded(child: _key(k, symbol: true))]),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _key(String k, {bool symbol = false}) {
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Material(
        key: Key('key-$k'),
        color: symbol || _isOp(k) ? AppColors.paperDeep : AppColors.panel,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onKey(k),
          onLongPress: k == '⌫' ? () => onKey('C') : null,
          child: Center(
            child: k == '⌫'
                ? const Icon(Icons.backspace_outlined, size: 22, color: AppColors.inkSoft)
                : k == '∪' // 본문 글꼴에 없는 글자
                ? const MathText(r'$\cup$', style: TextStyle(fontSize: 20, color: AppColors.inkSoft))
                : Text(k,
                    style: TextStyle(
                        fontSize: k.length > 1 ? 17 : (symbol ? 20 : 25),
                        fontWeight: FontWeight.w500,
                        color: symbol || _isOp(k) ? AppColors.inkSoft : AppColors.ink)),
          ),
        ),
      ),
    );
  }

  static bool _isOp(String k) => !RegExp(r'^[0-9]$').hasMatch(k);
}

/// 해설 창. 넓은 화면은 오른쪽 절반에 열려 왼쪽 문제가 그대로 보이고, 좁은 화면은 아래에서 올라온다.
/// [fontSize]: 화면에 보이는 문제 글자 크기 — 해설도 같은 크기로 보인다 (PDF 는 [ProblemStem] 과 같은 셈법).
Future<void> showSolutionSheet(BuildContext context, Problem p, GradedAnswer? g, {double? fontSize}) {
  final size = MediaQuery.sizeOf(context);
  final short = AppLayout(size).short;
  final font = fontSize ?? 18.0;
  if (short || (size.width > size.height && size.width >= 760)) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '해설 닫기',
      barrierColor: AppColors.ink.withValues(alpha: .04),
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (ctx, _, __) => Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          key: const Key('solution-panel'),
          width: size.width / 2,
          height: double.infinity,
          child: Material(
            color: AppColors.surface,
            elevation: 12,
            shadowColor: AppColors.ink.withValues(alpha: .35),
            child: SafeArea(
              left: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(short ? 20 : 28, short ? 0 : 12, short ? 12 : 20, 0),
                child: _SolutionReader(problem: p, graded: g, fontSize: font, panel: true),
              ),
            ),
          ),
        ),
      ),
      transitionBuilder: (_, a, __, child) => SlideTransition(
        position: Tween(begin: const Offset(.5, 0), end: Offset.zero)
            .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
        child: FadeTransition(opacity: CurvedAnimation(parent: a, curve: const Interval(0, .6)), child: child),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    barrierColor: AppColors.ink.withValues(alpha: .18),
    constraints: const BoxConstraints(maxWidth: 760),
    builder: (ctx) => SizedBox(
      height: size.height * .64,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Column(children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 6),
            Expanded(child: _SolutionReader(problem: p, graded: g, fontSize: font)),
          ]),
        ),
      ),
    ),
  );
}

/// 해설 창의 속: 정답 줄은 그대로 있고, 아래 해설은 길면 옆으로 넘긴다. 힌트·관련 개념은 마지막 쪽 뒤에.
class _SolutionReader extends StatefulWidget {
  const _SolutionReader({required this.problem, required this.graded, required this.fontSize, this.panel = false});
  final Problem problem;
  final GradedAnswer? graded;
  final double fontSize;

  /// 오른쪽 판: 첫 쪽에서 오른쪽으로 밀면 닫힌다.
  final bool panel;

  @override
  State<_SolutionReader> createState() => _SolutionReaderState();
}

class _SolutionReaderState extends State<_SolutionReader> {
  int _page = 0;
  int _count = 1;
  Object? _fit;
  late SolutionPlan _plan;
  bool _ownTail = false; // 힌트·관련 개념을 따로 한 쪽에

  void _layout(BuildContext context, Size box, bool hasTail) {
    final fit = (box, widget.fontSize);
    if (_fit == fit) return;
    _fit = fit;
    final p = widget.problem;
    _plan = SolutionPlan.of(context, p,
        fontSize: widget.fontSize,
        column: box.width,
        height: box.height - _bottom,
        empty: '해설이 없어요.', onReady: () {
      if (mounted) setState(() => _fit = null);
    });
    final room = box.height - _bottom;
    _ownTail = hasTail && _plan.ready && _plan.lastHeight > room * .9;
    final now = _plan.count + (_ownTail ? 1 : 0);
    if (now != _count) {
      _page = (_page * now / _count).floor().clamp(0, now - 1);
      _count = now;
    }
  }

  static const double _bottom = 20;

  @override
  Widget build(BuildContext context) {
    final p = widget.problem, g = widget.graded;
    final tail = [
      if ((p.hint ?? '').isNotEmpty) ...[
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: AppColors.panel, borderRadius: BorderRadius.circular(AppTheme.radius)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(
              padding: EdgeInsets.only(top: 3, right: 12),
              child: Text('힌트', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
            ),
            Expanded(
                child: MathText(p.hint!,
                    style: TextStyle(fontSize: widget.fontSize.clamp(13, 16).toDouble(), height: 1.7))),
          ]),
        ),
      ],
      ..._relatedConcepts(context, p),
    ];
    return LayoutBuilder(builder: (context, all) {
      final head = SolutionHeader.heightOf(context);
      _layout(context, Size(all.maxWidth, math.max(80, all.maxHeight - head)), tail.isNotEmpty);
      return Column(children: [
        SolutionHeader(
          key: const Key('solution-sheet-header'),
          page: _page,
          count: _count,
          trailing: g == null
              ? null
              : MathText(
                  g.correct ? '정답 ${g.expectedDisplay}' : '내 답 ${answerDisplay(p, g.given)}  ·  정답 ${g.expectedDisplay}',
                  maxLines: 2,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                      fontSize: 15, height: 1.3, fontWeight: FontWeight.w600, color: g.correct ? AppColors.correct : AppColors.wrong)),
          close: !widget.panel
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: IconButton(
                    key: const Key('solution-close'),
                    tooltip: '닫기',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 22, color: AppColors.inkSoft),
                  ),
                ),
        ),
        Expanded(
          // ── 넘기기: 지금 장 · 넘길 수 있나 · 그쪽 장 · 넘기기 (첫 쪽에서 뒤로 밀면 판을 닫는다) ──
          child: PageTurner(
            pageKey: _page,
            canTurn: (dir) => dir > 0 ? _page + 1 < _count : _page > 0 || widget.panel,
            peek: (context, dir) =>
                _page + dir < 0 || _page + dir >= _count ? null : _sheet(_page + dir, tail),
            onTurn: (dir) =>
                _page + dir < 0 ? Navigator.of(context).pop() : setState(() => _page = (_page + dir).clamp(0, _count - 1)),
            child: _sheet(_page, tail),
          ),
        ),
      ]);
    });
  }

  Widget _sheet(int page, List<Widget> tail) => SingleChildScrollView(
        key: ValueKey(page),
        padding: const EdgeInsets.only(bottom: _bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (page < _plan.count) SolutionPageBody(widget.problem, _plan.pages[page], fontSize: widget.fontSize),
          if (page == _count - 1) ...tail,
        ]),
      );
}

/// 틀린 문제 옆 "관련 개념" — 유형이 같은 개념 페이지로 바로 간다.
List<Widget> _relatedConcepts(BuildContext context, Problem p) {
  final app = AppScope.read(context);
  final cs = app.bank.conceptsFor(p);
  if (cs.isEmpty) return const <Widget>[];
  final color = Color(app.bank.subject(p.subjectId)?.color ?? 0xFF2F6BFF);
  return [
    const SizedBox(height: 20),
    const Text('관련 개념', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
    const SizedBox(height: 8),
    Wrap(spacing: 8, runSpacing: 8, children: [
      for (var i = 0; i < cs.length; i++)
        ActionChip(
          key: Key('related-concept-${cs[i].id}'),
          label: Text(cs[i].title.isEmpty ? cs[i].kind : cs[i].title),
          onPressed: () {
            final nav = Navigator.of(context);
            nav.pop();
            nav.push(MaterialPageRoute<void>(
                builder: (_) => StudyTracked(subjectId: p.subjectId, child: ConceptScreen(concepts: cs, index: i, color: color))));
          },
        ),
    ]),
  ];
}


/// 서술형 스스로 채점 — 모범 답안을 보며 채점 기준마다 했는지 고른다.
/// 점수를 돌려준다 (닫으면 null). 화면 위쪽에 내 풀이가 보이도록 반쯤만 덮는다.
/// [fontSize]: 화면에 보이는 문제 글자 크기 — 모범 답안도 그 크기로.
Future<int?> showEssaySelfGrade(BuildContext context, Problem p, {Color color = AppColors.blue, double? fontSize}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    barrierColor: AppColors.ink.withValues(alpha: .18),
    builder: (ctx) => _EssaySheet(problem: p, color: color, fontSize: fontSize ?? 17),
  );
}

class _EssaySheet extends StatefulWidget {
  const _EssaySheet({required this.problem, required this.color, required this.fontSize});
  final Problem problem;
  final Color color;
  final double fontSize;
  @override
  State<_EssaySheet> createState() => _EssaySheetState();
}

class _EssaySheetState extends State<_EssaySheet> {
  late final List<bool> _done = List.filled(widget.problem.rubric.length, false);
  int? _level; // 채점 기준이 없을 때: 0 틀림 · 1 일부 · 2 다 맞음

  int get _max => widget.problem.essayMax;
  int? get _score {
    final r = widget.problem.rubric;
    if (r.isNotEmpty) {
      var s = 0;
      for (var i = 0; i < r.length; i++) {
        if (_done[i]) s += r[i].points;
      }
      return s;
    }
    return switch (_level) { 2 => _max, 1 => (_max / 2).round(), 0 => 0, _ => null };
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.problem;
    final score = _score;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      maxChildSize: 0.94,
      minChildSize: 0.3,
      builder: (ctx, scroll) => Column(children: [
        Expanded(
          child: ListView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(28, 14, 28, 16),
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 16),
              const Text('스스로 채점', style: AppText.titleSmall),
              const SizedBox(height: 4),
              const Text('모범 답안과 내 풀이를 비교해 보세요', style: AppText.note),
              const SizedBox(height: 16),
              if (p.answer.isNotEmpty) ...[
                Row(children: [
                  const Text('최종 답  ', style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
                  Flexible(child: MathText(p.answer, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
                ]),
                const SizedBox(height: 12),
              ],
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: AppColors.panel, borderRadius: BorderRadius.circular(AppTheme.radiusLarge)),
                child: ProblemSolution(p,
                    empty: '모범 답안이 없어요.',
                    style: TextStyle(
                        fontSize: widget.fontSize,
                        color: AppColors.ink,
                        height: 1.8,
                        fontFamily: p.texStyle ? AppTheme.texSerif : null)),
              ),
              const SizedBox(height: 20),
              Text(p.rubric.isEmpty ? '얼마나 맞았나요?' : '채점 기준 · 한 것만 체크',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              if (p.rubric.isNotEmpty)
                for (var i = 0; i < p.rubric.length; i++)
                  CheckboxListTile(
                    key: Key('rubric-$i'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: widget.color,
                    value: _done[i],
                    onChanged: (v) => setState(() => _done[i] = v ?? false),
                    title: MathText(p.rubric[i].text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    secondary: Text('${p.rubric[i].points}점',
                        style: TextStyle(fontWeight: FontWeight.w600, color: _done[i] ? widget.color : AppColors.inkMuted)),
                  )
              else
                Wrap(spacing: 10, runSpacing: 10, children: [
                  for (final (v, label, c) in [
                    (2, '다 맞았어요', AppColors.correct),
                    (1, '일부만 맞았어요', AppColors.review),
                    (0, '틀렸어요', AppColors.wrong),
                  ])
                    ChoiceChip(
                      key: Key('essay-level-$v'),
                      label: Text(label),
                      selected: _level == v,
                      selectedColor: c.withValues(alpha: 0.16),
                      labelStyle: TextStyle(fontWeight: FontWeight.w600, color: _level == v ? c : AppColors.ink),
                      onSelected: (_) => setState(() => _level = v),
                    ),
                ]),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 6, 28, 16),
            child: Row(children: [
              Text(score == null ? '- / $_max점' : '$score / $_max점',
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      color: score == null ? AppColors.inkMuted : (score == _max ? AppColors.correct : AppColors.ink))),
              const Spacer(),
              FilledButton(
                key: const Key('essay-confirm'),
                onPressed: score == null && p.rubric.isEmpty ? null : () => Navigator.pop(context, score ?? 0),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: widget.color),
                child: const Text('점수 확정'),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
