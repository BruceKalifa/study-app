import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../widgets/answer_panel.dart' show expectedDisplay;
import '../widgets/common.dart';
import '../widgets/problem_brief.dart';
import '../widgets/problem_stem.dart';
import 'solve_screen.dart';

/// 2권 — 문항 번호 순으로 넘겨 보는 해설. 문제는 왼쪽, 해설은 오른쪽(좁은 화면은 위아래).
/// 아직 안 푼 문항은 해설을 바로 보여 주지 않고 한 번 물어본다.
class SolutionScreen extends StatefulWidget {
  const SolutionScreen({super.key, required this.book, required this.section, required this.index});
  final SubjectBook book;
  final BookSection section;
  final int index;

  static Future<void> open(BuildContext context,
          {required SubjectBook book, required BookSection section, required int index}) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => SolutionScreen(book: book, section: section, index: index)));

  @override
  State<SolutionScreen> createState() => _SolutionScreenState();
}

class _SolutionScreenState extends State<SolutionScreen> {
  /// 책 순서대로, 해설이 있는 문항만: (묶음, 번호, 문항).
  late final List<(BookSection, String, Problem)> _all = [
    for (final s in widget.book.sections)
      for (final (i, p) in s.problems.indexed)
        if (p.hasSolution) (s, s.numbers[i], p)
  ];
  late int _at = _all.indexWhere((e) => e.$3.id == widget.section.problems[widget.index].id).clamp(0, _all.length - 1);

  /// 안 풀었지만 보겠다고 한 문항.
  final Set<String> _agreed = {};

  void _go(int i) => setState(() => _at = i);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final (section, number, p) = _all[_at];
    final ask = !app.isTeacher && !app.isSolved(p.id) && !_agreed.contains(p.id);
    final problem = ProblemBrief(problem: p, showAnswer: false, bare: true);
    final solution = ask ? _question(section, p) : _solution(p);
    final l = AppLayout.of(context);
    final prev = TextButton(
      key: const Key('solution-prev'),
      style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
      onPressed: _at > 0 ? () => _go(_at - 1) : null,
      child: const Text('이전'),
    );
    final next = TextButton(
      key: const Key('solution-next'),
      style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
      onPressed: _at < _all.length - 1 ? () => _go(_at + 1) : null,
      child: const Text('다음'),
    );
    final count = Text('${_at + 1} / ${_all.length}', style: AppText.note);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: l.short ? 48 : null,
        title: Text('${section.fullTitle}  $number번', maxLines: 1, overflow: TextOverflow.ellipsis),
        // 가로로 든 폰: 아래 줄을 없애고 위로 올려 글 자리를 넓힌다
        actions: l.short ? [prev, count, next, const SizedBox(width: 12)] : null,
      ),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              if (!l.wide && !l.short) {
                final side = math.max(l.gutter, (box.maxWidth - 760) / 2);
                return ListView(
                  key: ValueKey(p.id),
                  padding: EdgeInsets.fromLTRB(side, 8, side, 40),
                  children: [problem, const SizedBox(height: 32), solution],
                );
              }
              // 넓으면 문제는 왼쪽, 풀이는 오른쪽
              return Row(key: ValueKey(p.id), crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  flex: 5,
                  child: SingleChildScrollView(padding: EdgeInsets.fromLTRB(l.gutter, 8, 28, 40), child: problem),
                ),
                Expanded(
                  flex: 7,
                  child: SingleChildScrollView(padding: EdgeInsets.fromLTRB(28, 8, l.gutter, 40), child: solution),
                ),
              ]);
            }),
          ),
          if (!l.short) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [prev, count, next]),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _question(BookSection section, Problem p) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader('해설'),
        const SizedBox(height: 14),
        const Text('아직 안 푼 문항이에요. 해설을 먼저 볼까요?', style: AppText.row),
        const SizedBox(height: 16),
        Wrap(spacing: 12, runSpacing: 8, children: [
          FilledButton(
            key: const Key('solution-solve-first'),
            onPressed: () => SolveScreen.open(context, title: section.fullTitle, problems: [p]),
            child: const Text('먼저 풀어 볼게요'),
          ),
          TextButton(
            key: const Key('solution-show'),
            style: TextButton.styleFrom(minimumSize: const Size(64, 52)),
            onPressed: () => setState(() => _agreed.add(p.id)),
            child: const Text('해설 보기'),
          ),
        ]),
      ]);

  Widget _solution(Problem p) => Column(key: const Key('solution-body'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader('해설', trailing: p.answer.isEmpty ? null : Text('정답 ${expectedDisplay(p)}', style: AppText.section)),
        const SizedBox(height: 14),
        ProblemSolution(p,
            style: AppText.row.copyWith(
                fontWeight: FontWeight.w400, height: 1.8, fontFamily: p.texStyle ? AppTheme.texSerif : null)),
      ]);
}
