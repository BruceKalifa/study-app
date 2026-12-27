import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../widgets/answer_panel.dart' show expectedDisplay;
import '../widgets/book_rows.dart' show kBookNote;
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
    return Scaffold(
      appBar: AppBar(title: Text('${section.fullTitle}  $number번', maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              if (box.maxWidth < 900) {
                final side = box.maxWidth < 600 ? 20.0 : 40.0;
                return ListView(
                  key: ValueKey(p.id),
                  padding: EdgeInsets.fromLTRB(side, 8, side, 40),
                  children: [problem, const SizedBox(height: 28), const Divider(), const SizedBox(height: 24), solution],
                );
              }
              // 늘 문제는 왼쪽, 풀이는 오른쪽. 사이에 세로선은 두지 않는다.
              return Row(key: ValueKey(p.id), crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  flex: 5,
                  child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(40, 8, 28, 40), child: problem),
                ),
                Expanded(
                  flex: 7,
                  child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(28, 8, 48, 40), child: solution),
                ),
              ]);
            }),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(children: [
              TextButton.icon(
                key: const Key('solution-prev'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _at > 0 ? () => _go(_at - 1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
                label: const Text('이전'),
              ),
              Expanded(child: Text('${_at + 1} / ${_all.length}', textAlign: TextAlign.center, style: kBookNote)),
              TextButton.icon(
                key: const Key('solution-next'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _at < _all.length - 1 ? () => _go(_at + 1) : null,
                iconAlignment: IconAlignment.end,
                icon: const Icon(Icons.chevron_right_rounded),
                label: const Text('다음'),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _question(BookSection section, Problem p) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('아직 안 푼 문항이에요',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
        const SizedBox(height: 6),
        const Text('해설을 먼저 볼까요?', style: TextStyle(fontSize: 15, color: AppColors.inkSoft, height: 1.6)),
        const SizedBox(height: 20),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton(
            key: const Key('solution-solve-first'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.accent),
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

  Widget _solution(Problem p) => Column(key: const Key('solution-body'), crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (p.answer.isNotEmpty) ...[
          Text('정답 ${expectedDisplay(p)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
          const SizedBox(height: 14),
        ],
        ProblemSolution(p,
            style: TextStyle(
                fontSize: 16.5, height: 1.8, color: AppColors.ink, fontFamily: p.texStyle ? AppTheme.texSerif : null)),
      ]);
}
