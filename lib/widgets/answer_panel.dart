import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/theme.dart';
import '../core/grader.dart';
import '../core/problem.dart';
import '../screens/concept_screen.dart';
import 'answer_math.dart';
import 'math_text.dart';
import 'problem_stem.dart';
import 'study_tracked.dart';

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
    shape: const RoundedRectangleBorder(),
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
        if (_t.isNotEmpty) _t = _t.substring(0, _t.length - 1);
      } else if (k == 'C') {
        _t = '';
      } else {
        _t += k;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final unit = widget.problem.answerUnit;
    final others = widget.candidates.where((c) => c != _t).toList();
    return SafeArea(
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('복소수는 i, 여러 답은 ± 나 쉼표로 써요',
                  style: TextStyle(fontSize: 14, color: AppColors.inkMuted, fontWeight: FontWeight.w500)),
              Container(
                height: 84,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: widget.color, width: 2))),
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
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
                    ),
                ]),
              ),
              if (others.isNotEmpty) ...[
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
              const SizedBox(height: 12),
              SizedBox(height: 300, child: AnswerKeypad(onKey: _onKey)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    style: TextButton.styleFrom(minimumSize: const Size.fromHeight(54), foregroundColor: AppColors.inkSoft),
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
                        minimumSize: const Size.fromHeight(54),
                        foregroundColor: widget.onGrade == null ? widget.color : AppColors.ink),
                    child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('이 답으로 할게요', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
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
                          minimumSize: const Size.fromHeight(54),
                          backgroundColor: widget.color,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))),
                      child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('바로 채점', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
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
  const AnswerKeypad({super.key, required this.onKey});
  final ValueChanged<String> onKey;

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
        for (var r = 0; r < _keys.length; r++)
          Expanded(
            child: Row(
              children: [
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
        color: AppColors.surface,
        child: InkWell(
          onTap: () => onKey(k),
          onLongPress: k == '⌫' ? () => onKey('C') : null,
          child: Center(
            child: k == '⌫'
                ? const Icon(Icons.backspace_outlined, size: 22, color: AppColors.inkSoft)
                : Text(k,
                    style: TextStyle(
                        fontSize: symbol ? 20 : 25,
                        fontWeight: FontWeight.w500,
                        color: symbol || _isOp(k) ? AppColors.inkSoft : AppColors.ink)),
          ),
        ),
      ),
    );
  }

  static bool _isOp(String k) => !RegExp(r'^[0-9]$').hasMatch(k);
}

/// 해설 bottom sheet.
Future<void> showSolutionSheet(BuildContext context, Problem p, GradedAnswer? g) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.paper,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      maxChildSize: 0.92,
      minChildSize: 0.3,
      builder: (ctx, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(28, 14, 28, 32),
        children: [
          Center(
            child: Container(
              width: 42,
              height: 5,
              decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(3)),
            ),
          ),
          const SizedBox(height: 16),
          Row(children: [
            const Icon(Icons.menu_book_rounded, color: AppColors.inkSoft),
            const SizedBox(width: 8),
            const Text('해설', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const Spacer(),
            if (g != null)
              Text(
                g.correct ? '정답 ${g.expectedDisplay}' : '내 답 ${answerDisplay(p, g.given)}  ·  정답 ${g.expectedDisplay}',
                style: TextStyle(fontWeight: FontWeight.w800, color: g.correct ? AppColors.correct : AppColors.wrong),
              ),
          ]),
          const SizedBox(height: 16),
          ProblemSolution(p,
              empty: '해설이 없어요.',
              style: TextStyle(
                  fontSize: 18, color: AppColors.ink, height: 1.8, fontFamily: p.texStyle ? AppTheme.texSerif : null)),
          if ((p.hint ?? '').isNotEmpty) ...[
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: AppColors.reviewSoft, borderRadius: BorderRadius.circular(14)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.lightbulb_rounded, color: AppColors.review, size: 20),
                const SizedBox(width: 8),
                Expanded(child: MathText(p.hint!, style: const TextStyle(fontSize: 16, height: 1.7))),
              ]),
            ),
          ],
          ..._relatedConcepts(ctx, p),
        ],
      ),
    ),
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
    const Text('관련 개념', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.inkSoft)),
    const SizedBox(height: 8),
    Wrap(spacing: 8, runSpacing: 8, children: [
      for (var i = 0; i < cs.length; i++)
        ActionChip(
          key: Key('related-concept-${cs[i].id}'),
          avatar: Icon(Icons.auto_stories_rounded, size: 18, color: color),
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
Future<int?> showEssaySelfGrade(BuildContext context, Problem p, {Color color = AppColors.blue}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.paper,
    barrierColor: Colors.black26,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (ctx) => _EssaySheet(problem: p, color: color),
  );
}

class _EssaySheet extends StatefulWidget {
  const _EssaySheet({required this.problem, required this.color});
  final Problem problem;
  final Color color;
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
      initialChildSize: 0.62,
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
                  width: 42,
                  height: 5,
                  decoration: BoxDecoration(color: AppColors.lineStrong, borderRadius: BorderRadius.circular(3)),
                ),
              ),
              const SizedBox(height: 16),
              Row(children: [
                Icon(Icons.rule_rounded, color: widget.color),
                const SizedBox(width: 8),
                const Text('스스로 채점', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(width: 10),
                Text('모범 답안과 내 풀이를 비교해 보세요',
                    style: TextStyle(color: AppColors.inkMuted.withValues(alpha: 0.9), fontWeight: FontWeight.w600)),
              ]),
              const SizedBox(height: 16),
              if (p.answer.isNotEmpty) ...[
                Row(children: [
                  const Text('최종 답  ', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.inkMuted)),
                  Flexible(child: MathText(p.answer, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
                ]),
                const SizedBox(height: 12),
              ],
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.line),
                ),
                child: ProblemSolution(p,
                    empty: '모범 답안이 없어요.',
                    style: TextStyle(
                        fontSize: 17, color: AppColors.ink, height: 1.8, fontFamily: p.texStyle ? AppTheme.texSerif : null)),
              ),
              const SizedBox(height: 20),
              Text(p.rubric.isEmpty ? '얼마나 맞았나요?' : '채점 기준 · 한 것만 체크',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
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
                        style: TextStyle(fontWeight: FontWeight.w800, color: _done[i] ? widget.color : AppColors.inkMuted)),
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
                      labelStyle: TextStyle(fontWeight: FontWeight.w800, color: _level == v ? c : AppColors.ink),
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
                      fontWeight: FontWeight.w800,
                      color: score == null ? AppColors.inkMuted : (score == _max ? AppColors.correct : AppColors.ink))),
              const Spacer(),
              FilledButton.icon(
                key: const Key('essay-confirm'),
                onPressed: score == null && p.rubric.isEmpty ? null : () => Navigator.pop(context, score ?? 0),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: widget.color),
                icon: const Icon(Icons.check_rounded),
                label: const Text('점수 확정'),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
