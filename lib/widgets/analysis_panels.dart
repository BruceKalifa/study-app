import 'package:flutter/material.dart';

import '../app/analysis.dart';
import '../app/app_state.dart';
import '../app/theme.dart';
import '../screens/solve_screen.dart';
import 'common.dart';

const _meta = TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.inkMuted);

Color _subjectColor(AppState app, String id) => Color(app.bank.subject(id)?.color ?? 0xFF5B6475);

/// 유형·단원 한 줄: 이름, 틀린 수, 평균 시간, 정답률, 남은 오답 다시 풀기.
class StudyStatRow extends StatelessWidget {
  const StudyStatRow({super.key, required this.app, required this.stat, required this.id});
  final AppState app;
  final StudyStat stat;

  /// 단추 Key 앞머리 (topic · unit).
  final String id;

  @override
  Widget build(BuildContext context) {
    final s = stat;
    final subject = app.bank.subject(s.subjectId)?.name ?? s.subjectId;
    final title = s.name.isEmpty ? subject : s.name;
    final left = s.wrongProblems.length;
    final avg = s.avgMs;
    final redo = left == 0
        ? null
        : TextButton(
            key: Key('redo-$id-${s.subjectId}-${s.name}'),
            style: TextButton.styleFrom(foregroundColor: AppColors.accent, minimumSize: const Size(48, 48)),
            onPressed: () => SolveScreen.open(context, title: '오답 · $title', mode: 'review', problems: s.wrongProblems),
            child: Text('오답 $left개 풀기', style: const TextStyle(fontWeight: FontWeight.w700)),
          );
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 640;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              flex: 5,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 3),
                Row(children: [
                  Container(
                      width: 7,
                      height: 7,
                      decoration:
                          BoxDecoration(color: _subjectColor(app, s.subjectId), borderRadius: BorderRadius.circular(2))),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                        [
                          subject,
                          '${s.solved}번 풀어 ${s.wrong}번 틀림',
                          if (avg != null) '평균 ${fmtDuration(avg)}',
                        ].join(' · '),
                        maxLines: wide ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: _meta.copyWith(fontSize: 12.5, fontFeatures: AppColors.tabular)),
                  ),
                ]),
              ]),
            ),
            if (wide) ...[
              const SizedBox(width: 14),
              Expanded(flex: 3, child: AccuracyBar(value: s.accuracy, color: accuracyColor(s.accuracy), height: 8)),
            ],
            const SizedBox(width: 14),
            SizedBox(
              width: 48,
              child: Text(pct(s.accuracy),
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, fontFeatures: AppColors.tabular)),
            ),
            if (wide) SizedBox(width: 136, child: Align(alignment: Alignment.centerRight, child: redo)),
          ]),
          if (!wide && redo != null) Align(alignment: Alignment.centerRight, child: redo),
        ]),
      );
    });
  }
}

List<Widget> _rows(AppState app, List<StudyStat> l, String id) => [
      for (final (i, s) in l.indexed) ...[
        if (i > 0) const Divider(height: 1),
        StudyStatRow(app: app, stat: s, id: id),
      ],
    ];

/// 자주 틀리는 유형.
class OftenWrongTopics extends StatelessWidget {
  const OftenWrongTopics({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final often = app.topicStats.where((s) => s.oftenWrong).take(8).toList();
    if (often.isEmpty) {
      return const Text('한 유형을 $kMinSolved번 넘게 풀고 $kMinWrong번 넘게 틀리면 여기에 모아 드려요', style: _meta);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _rows(app, often, 'topic'));
  }
}

/// 단원별 성취도.
class UnitStats extends StatelessWidget {
  const UnitStats({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final l = app.unitStats;
    if (l.isEmpty) return const Text('아직 기록이 없어요', style: _meta);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _rows(app, l, 'unit'));
  }
}

/// 공부시간: 오늘 · 이번 주 · 과목별(이번 주).
class StudyTimePanel extends StatelessWidget {
  const StudyTimePanel({super.key, required this.app});
  final AppState app;

  Widget _figure(String label, int ms, Key key) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: _meta),
        const SizedBox(height: 4),
        Text(fmtDuration(ms),
            key: key,
            style: const TextStyle(
                fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.8, fontFeatures: AppColors.tabular)),
      ]);

  @override
  Widget build(BuildContext context) {
    final days = [for (final d in app.lastDays()) dayKey(d)];
    final week = days.fold<int>(0, (n, d) => n + app.totalStudyMsOn(d));
    final by = app.studyClock.bySubject(days, app.attempts).entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final rest = week - by.fold<int>(0, (n, e) => n + e.value); // 앱 밖에서 타이머만 켠 시간
    final rows = <(String, Color, int)>[
      for (final e in by) (app.bank.subject(e.key)?.name ?? '과목 없음', _subjectColor(app, e.key), e.value),
      if (rest >= 1000) ('타이머로만 잰 시간', AppColors.ink, rest),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 36, runSpacing: 12, children: [
        _figure('오늘', app.todayTotalStudyMs, const Key('study-today')),
        _figure('이번 주', week, const Key('study-week')),
      ]),
      const SizedBox(height: 18),
      if (rows.isEmpty) const Text('교재를 읽거나 문제를 풀면 저절로 재요', style: _meta),
      for (final (i, r) in rows.indexed) ...[
        if (i > 0) const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: Text(r.$1,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ),
          Text(fmtDuration(r.$3),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, fontFeatures: AppColors.tabular)),
        ]),
        const SizedBox(height: 6),
        AccuracyBar(value: week <= 0 ? 0 : (r.$3 / week).clamp(0.0, 1.0), color: r.$2, height: 6),
      ],
    ]);
  }
}
