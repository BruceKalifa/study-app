import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../widgets/analysis_panels.dart' show TextChoices;
import 'solve_screen.dart';

/// 시험처럼 풀기: pick subject / count / time, answers stay hidden until the end.
Future<void> showExamSetup(BuildContext context, {String? subjectId}) async {
  final cfg = await showDialog<(String, List<Problem>, int)>(
      context: context, builder: (_) => _ExamSetup(initialSubject: subjectId));
  if (cfg == null || !context.mounted) return;
  final (title, problems, ms) = cfg;
  await SolveScreen.open(context, title: title, problems: problems, mode: 'exam', timeLimitMs: ms);
}

class _ExamSetup extends StatefulWidget {
  const _ExamSetup({this.initialSubject});
  final String? initialSubject;

  @override
  State<_ExamSetup> createState() => _ExamSetupState();
}

class _ExamSetupState extends State<_ExamSetup> {
  String? _subject;
  int _count = 10;
  int _minutes = 20;
  bool _variants = true;

  @override
  void initState() {
    super.initState();
    _subject = widget.initialSubject;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    Widget pick(String name, Widget choices) =>
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: AppText.section), choices, const SizedBox(height: 8)]);
    return AlertDialog(
      scrollable: true,
      title: const Text('시험처럼 풀기'),
      content: SizedBox(
        width: 480,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('내 교재에서 문제를 골라요. 정답은 끝나고 한꺼번에 보여요.', style: AppText.note),
          const SizedBox(height: 16),
          pick(
            '과목',
            TextChoices<String?>(
              items: [(null, '전 과목'), for (final s in app.myCourses) (s.id, s.name)],
              selected: _subject,
              onChanged: (v) => setState(() => _subject = v),
            ),
          ),
          pick(
            '문항 수',
            TextChoices<int>(
              items: [for (final n in const [5, 10, 15, 20]) (n, '$n문항')],
              selected: _count,
              onChanged: (v) => setState(() => _count = v),
            ),
          ),
          pick(
            '제한 시간',
            TextChoices<int>(
              items: [for (final m in const [10, 20, 30, 50]) (m, '$m분')],
              selected: _minutes,
              onChanged: (v) => setState(() => _minutes = v),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('변형문제로 출제', style: AppText.section),
            subtitle: const Text('숫자가 바뀐 새 문제가 나와요', style: AppText.note),
            value: _variants,
            onChanged: (v) => setState(() => _variants = v),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
          onPressed: () {
            final rnd = math.Random();
            // 내 교재 문제에서만 출제
            final pool = [
              for (final p in app.myProblems)
                if (_subject == null || p.subjectId == _subject) p
            ]..shuffle(rnd);
            // spread difficulty: easy → hard like a real paper
            final picked = pool.take(_count).toList()..sort((a, b) => a.difficulty.compareTo(b.difficulty));
            final problems = <Problem>[
              for (final p in picked) _variants && app.hasVariant(p) ? app.makeVariant(p) : p,
            ];
            final name = _subject == null ? '전 과목' : (app.bank.subject(_subject!)?.name ?? '');
            Navigator.pop(context, ('실전 연습 · $name ${problems.length}문항', problems, _minutes * 60000));
          },
          child: const Text('시작'),
        ),
      ],
    );
  }
}
