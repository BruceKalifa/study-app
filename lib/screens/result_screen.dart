import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../widgets/analysis_panels.dart' show AnswerWord;
import '../widgets/answer_panel.dart';
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import 'solve_screen.dart';
import 'subject_book_screen.dart' show BookFrame;

class SessionItem {
  final Problem problem;
  final GradedAnswer? graded;
  final int timeMs;
  const SessionItem({required this.problem, required this.graded, required this.timeMs});
}

class ResultScreen extends StatelessWidget {
  const ResultScreen({super.key, required this.title, required this.items, required this.mode});
  final String title;
  final List<SessionItem> items;
  final String mode;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final answered = items.where((e) => e.graded != null).toList();
    final correct = answered.where((e) => e.graded!.correct).length;
    final wrong = answered.where((e) => !e.graded!.correct).toList();
    final varied = wrong.any((w) => app.hasVariant(w.problem));
    void again() => SolveScreen.open(context,
        title: '$title · 다시 풀기', mode: 'review', problems: [for (final w in wrong) w.problem]);
    final total = answered.length;
    final acc = total == 0 ? 0.0 : correct / total;
    final time = items.fold<int>(0, (s, e) => s + e.timeMs);
    void home() => Navigator.of(context).popUntil((r) => r.isFirst);
    return BookFrame(
      barTitle: '$title · 결과',
      title: total == 0 ? '채점한 문제가 없어요' : '$total문제 중 $correct문제를 맞혔어요',
      note: [
        [if (total > 0) '정답률 ${pct(acc)}', '오늘 푼 문제 ${app.todayCount}'].join(' · '),
        ['걸린 시간 ${fmtDuration(time)}', if (total > 0) '문제당 ${fmtDuration(time ~/ total)}'].join(' · '),
      ].join('\n'),
      now: wrong.isEmpty ? null : '틀린 ${wrong.length}문제는 오답노트에 담았어요',
      button: wrong.isEmpty
          ? OutlinedButton(onPressed: home, child: const Text('홈으로'))
          : !varied
              ? FilledButton(onPressed: again, child: const Text('틀린 문제 다시 풀기'))
              : FilledButton(
              onPressed: () => SolveScreen.open(context,
                  title: '$title · 변형 복습',
                  mode: 'variant',
                  problems: [for (final w in wrong) app.makeVariant(w.problem)]),
              child: const Text('변형으로 복습'),
            ),
      links: [
        if (wrong.isNotEmpty) ...[
          if (varied) TextButton(style: BookFrame.link, onPressed: again, child: const Text('틀린 문제 다시 풀기')),
          TextButton(style: BookFrame.link, onPressed: home, child: const Text('홈으로')),
        ],
      ],
      contents: [
        const SectionHeader('문항'),
        for (final (i, it) in items.indexed) _row(context, it, i),
      ],
    );
  }

  /// 내 답 한 줄 — 서술형은 스스로 매긴 점수 그대로.
  static String _answerLine(Problem p, GradedAnswer g) {
    if (p.isEssay) return '점수 ${g.given}';
    final mine = p.isChoice ? circled(int.tryParse(g.given) ?? 0) : g.given;
    return g.correct ? '내 답 $mine' : '내 답 $mine · 정답 ${g.expectedDisplay}';
  }

  Widget _row(BuildContext context, SessionItem it, int i) {
    final p = it.problem;
    final g = it.graded;
    final plain = MathText.plain(p.stem);
    final topic = p.topic.isNotEmpty ? p.topic : p.unit;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        key: Key('result-${i + 1}'),
        onTap: p.hasSolution ? () => showSolutionSheet(context, p, g) : null,
        child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 34, child: Text('${i + 1}', style: AppText.note)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.isVariant || p.isTwin ? '$topic · 변형' : topic, style: AppText.row),
              const SizedBox(height: 2),
              MathText(plain.length > 120 ? '${plain.substring(0, 120)}…' : p.stem, maxLines: 2, style: AppText.note),
              const SizedBox(height: 2),
              Text(g == null ? '풀지 않음' : _answerLine(p, g),
                  style: AppText.note.copyWith(
                      color: g == null ? AppColors.inkMuted : (g.correct ? AppColors.ink : AppColors.wrong))),
            ]),
          ),
          const SizedBox(width: 16),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (g != null)
              AnswerWord(g.correct),
            Text(fmtDuration(it.timeMs), style: AppText.note),
            if (p.hasSolution) const Text('해설', style: TextStyle(fontSize: 14, height: 1.7, fontWeight: FontWeight.w600, color: AppColors.accent)),
          ]),
        ]),
        ),
      ),
      const Divider(),
    ]);
  }
}
