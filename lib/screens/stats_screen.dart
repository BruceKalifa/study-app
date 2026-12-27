import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/analysis.dart';
import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../widgets/analysis_panels.dart';
import '../widgets/common.dart';
import 'solve_screen.dart';

/// 분석 — 한 문장으로 줄이고, 나머지는 표와 줄로.
class StatsScreen extends StatelessWidget {
  const StatsScreen({super.key, this.embedded = false});

  /// 학습관리 안의 한 칸으로 넣을 때: 제목 없이 내용만.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLayout.of(context);
    var solved = 0, correct = 0;
    for (final d in app.lastDays()) {
      final t = app.daily[dayKey(d)];
      solved += t?.solved ?? 0;
      correct += t?.correct ?? 0;
    }
    final line = solved == 0 ? '이번 주에는 푼 문제가 없어요.' : '이번 주 $solved문항을 풀어 $correct문항을 맞혔어요.';
    final wrong = [
      for (final s in app.wrongNote)
        if (app.problem(s.baseId) case final Problem p) p
    ];
    final redo = wrong.isEmpty
        ? null
        : FilledButton(
            key: const Key('stats-redo'),
            onPressed: () => SolveScreen.open(context, title: '틀린 문제 다시 풀기', mode: 'review', problems: wrong),
            child: const Text('틀린 문제 다시 풀기'),
          );
    // 과목별은 내 교재 과목과 실제로 푼 과목만 (안 하는 과목이 줄줄이 나오지 않게)
    final mine = {for (final w in app.myWorkbooks) w.course};
    final subjects = [
      for (final s in app.bank.subjects)
        if (mine.contains(s.id) || app.subjectTally(s.id).solved > 0) s
    ];
    List<String> cells(Tally? t) =>
        t == null || t.solved == 0 ? const ['0', '0', '-'] : ['${t.solved}', '${t.correct}', pct(t.accuracy)];

    return LayoutBuilder(builder: (context, box) {
      final inner = math.min(box.maxWidth - l.gutter * 2, 1240.0);
      final two = inner >= 700;
      Widget pair(Widget a, Widget b) => two
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: a),
              SizedBox(width: l.wide ? 56 : 36),
              Expanded(child: b),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 40), b]);
      return ListView(
        padding: EdgeInsets.fromLTRB(
            l.gutter, embedded ? 4 : l.top, math.max(l.gutter, box.maxWidth - l.gutter - inner), 48),
        children: [
          if (!embedded) ...[const PageTitle('학습 분석'), SizedBox(height: l.short ? 12 : 22)],
          if (redo == null)
            Text(line, style: AppText.row)
          else
            FocusPanel(
              padding: l.short ? const EdgeInsets.all(16) : null,
              child: ActionRow(breakAt: 460, actions: [redo], child: Text(line, style: AppText.row)),
            ),
          SizedBox(height: l.short ? 20 : 34),
          pair(
            Section('단원별 정답률', children: [UnitStats(app: app)]),
            Section('자주 틀리는 유형', children: [OftenWrongTopics(app: app)]),
          ),
          const SizedBox(height: 40),
          Section('공부 시간', children: [StudyTimePanel(app: app)]),
          const SizedBox(height: 40),
          pair(
            Section('과목별', children: [
              if (subjects.isEmpty)
                const QuietLine('교재를 담고 문제를 풀면 과목별로 나와요')
              else
                StatTable(first: '과목', head: const ['푼 수', '맞은 수', '정답률', '진도'], lines: [
                  for (final s in subjects)
                    StatLine(s.name, [...cells(app.subjectTally(s.id)), pct(app.coverage(s))]),
                ]),
            ]),
            Section('난이도별 정답률', children: [
              StatTable(first: '난이도', head: const ['푼 수', '맞은 수', '정답률'], lines: [
                for (var d = 1; d <= 5; d++) StatLine('$d', cells(app.byDifficulty[d])),
              ]),
            ]),
          ),
          const SizedBox(height: 40),
          pair(
            _Month(app: app),
            Section('지금까지', children: [
              LedgerRow('푼 문제', value: '${app.totalSolved}'),
              LedgerRow('맞힌 문제', value: '${app.totalCorrect}'),
              LedgerRow('정답률', value: app.totalSolved == 0 ? '-' : pct(app.accuracy)),
              LedgerRow('한 문제에 걸린 시간', value: app.totalSolved == 0 ? '-' : fmtDuration(app.avgTimeMs)),
              LedgerRow('이어서 공부한 날', value: '${app.streak}일'),
            ]),
          ),
        ],
      );
    });
  }
}

/// 달력: 날짜 아래에 그날 푼 문제 수. 앞뒤 달로 넘긴다.
class _Month extends StatefulWidget {
  const _Month({required this.app});
  final AppState app;

  @override
  State<_Month> createState() => _MonthState();
}

class _MonthState extends State<_Month> {
  late DateTime _month = _first(DateTime.now());

  static DateTime _first(DateTime d) => DateTime(d.year, d.month);

  Widget _turn(String tip, IconData icon, int by, bool can) => IconButton(
        tooltip: tip,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        onPressed: can ? () => setState(() => _month = DateTime(_month.year, _month.month + by)) : null,
        icon: Icon(icon, color: can ? AppColors.inkSoft : AppColors.lineStrong),
      );

  Widget _day(int n, String today) {
    final d = DateTime(_month.year, _month.month, n);
    if (d.month != _month.month) return const SizedBox(height: 54);
    final t = widget.app.daily[dayKey(d)];
    final now = dayKey(d) == today;
    return Semantics(
      label: '${d.month}월 $n일 ${t?.solved ?? 0}문제, 맞힌 문제 ${t?.correct ?? 0}',
      excludeSemantics: true,
      child: SizedBox(
        height: 54,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('$n',
              style: now ? AppText.note.copyWith(color: AppColors.ink, fontWeight: FontWeight.w600) : AppText.note),
          Text(t == null || t.solved == 0 ? '' : '${t.solved}', style: AppText.row),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final past = widget.app.attempts;
    final from = past.isEmpty ? _first(now) : _first(DateTime.fromMillisecondsSinceEpoch(past.first.at));
    final lead = _month.weekday - 1; // 월요일부터
    final last = DateTime(_month.year, _month.month + 1, 0).day;
    final weeks = ((lead + last) / 7).ceil();
    return Section('푼 문제 달력',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          _turn('이전 달', Icons.chevron_left_rounded, -1, _month.isAfter(from)),
          Text(_month.year == now.year ? '${_month.month}월' : '${_month.year}년 ${_month.month}월', style: AppText.note),
          _turn('다음 달', Icons.chevron_right_rounded, 1, _month.isBefore(_first(now))),
        ]),
        children: [
          const SizedBox(height: 10),
          Row(children: [
            for (final d in const ['월', '화', '수', '목', '금', '토', '일'])
              Expanded(child: Text(d, textAlign: TextAlign.center, style: AppText.note)),
          ]),
          const SizedBox(height: 6),
          for (var w = 0; w < weeks; w++) ...[
            Row(children: [
              for (var d = 0; d < 7; d++) Expanded(child: _day(w * 7 + d - lead + 1, dayKey(now))),
            ]),
          ],
        ]);
  }
}
