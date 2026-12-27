import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/analysis.dart';
import '../app/app_state.dart';
import '../app/school_look.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../screens/solve_screen.dart';
import 'common.dart';

/// 공부한 길이: 초는 세지 않는다 ("3시간 20분", "28분", "1분 미만").
String studyLength(int ms) {
  final m = ms ~/ 60000;
  if (m >= 60) return m % 60 == 0 ? '${m ~/ 60}시간' : '${m ~/ 60}시간 ${m % 60}분';
  if (m > 0) return '$m분';
  return ms > 0 ? '1분 미만' : '0분';
}

/// 고르는 글자들 (거르기·설정). 고른 것만 진하게. 화면을 바꾸는 탭은 [TextTabs].
class TextChoices<T> extends StatelessWidget {
  const TextChoices({super.key, required this.items, required this.selected, required this.onChanged, this.keyOf});
  final List<(T, String)> items;
  final T selected;
  final ValueChanged<T> onChanged;
  final Key? Function(T value)? keyOf;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 18, children: [
        for (final (v, name) in items)
          Semantics(
            selected: v == selected,
            button: true,
            child: InkWell(
              key: keyOf?.call(v),
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              onTap: () => onChanged(v),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44, minWidth: 28),
                child: Align(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(name,
                      style: AppText.note.copyWith(
                          fontWeight: v == selected ? FontWeight.w600 : FontWeight.w400,
                          color: v == selected ? AppColors.ink : AppColors.inkMuted)),
                ),
              ),
            ),
          ),
      ]);
}

/// 표 한 줄: 이름(과 설명), 숫자 칸들, 맨 끝의 글자 버튼.
class StatLine {
  const StatLine(this.name, this.cells, {this.note, this.action});
  final String name;
  final String? note;
  final List<String> cells;
  final Widget? action;
}

/// 이름 … 숫자 칸들. 숫자는 오른쪽 끝에 줄을 맞춘다.
class StatTable extends StatelessWidget {
  const StatTable({super.key, required this.head, required this.lines, this.first = ''});

  /// 이름 칸의 머리글.
  final String first;
  final List<String> head;
  final List<StatLine> lines;

  static const _cell = 54.0;

  @override
  Widget build(BuildContext context) {
    final acts = lines.any((l) => l.action != null);
    Widget row(Widget name, List<String> cells, TextStyle style, Widget? action) => Row(children: [
          Expanded(child: name),
          for (final c in cells)
            SizedBox(
              width: _cell,
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: FittedBox(
                    fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: Text(c, maxLines: 1, style: style)),
              ),
            ),
          if (acts) SizedBox(width: 62, child: Align(alignment: Alignment.centerRight, child: action)),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: row(Text(first, style: AppText.note), head, AppText.note, null),
      ),
      const Divider(),
      for (final l in lines) ...[
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: row(
              Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(l.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.row),
                if (l.note != null) Text(l.note!, style: AppText.note),
              ]),
              l.cells,
              AppText.row,
              l.action,
            ),
          ),
        ),
        const Divider(),
      ],
    ]);
  }
}

/// 표 아래·목록 자리에 놓는 한 줄 안내.
class QuietLine extends StatelessWidget {
  const QuietLine(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(text, style: AppText.note));
}

/// 남은 오답 다시 풀기 (없으면 null).
Widget? _redo(BuildContext context, AppState app, StudyStat s, String id, String title) => s.wrongProblems.isEmpty
    ? null
    : TextButton(
        key: Key('redo-$id-${s.subjectId}-${s.name}'),
        style: TextButton.styleFrom(
            minimumSize: const Size(48, 44),
            padding: EdgeInsets.zero,
            alignment: Alignment.centerRight,
            foregroundColor: AppColors.inkSoft),
        onPressed: () => SolveScreen.open(context, title: '오답 · $title', mode: 'review', problems: s.wrongProblems),
        child: Text('오답 ${s.wrongProblems.length}', semanticsLabel: '남은 오답 ${s.wrongProblems.length}문제 다시 풀기'),
      );

String _subjectName(AppState app, String id) => app.bank.subject(id)?.name ?? id;

/// 이름 아래 설명: 과목은 여럿일 때만, 걸린 시간은 잰 것이 있을 때만.
String? _statNote(AppState app, StudyStat s, bool manySubjects, [List<String> more = const []]) {
  final parts = [
    if (manySubjects && s.name.isNotEmpty) _subjectName(app, s.subjectId),
    ...more,
    if (s.avgMs != null) '평균 ${fmtDuration(s.avgMs!)}',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// 자주 틀리는 유형: 이름 … 틀린 번 수.
class OftenWrongTopics extends StatelessWidget {
  const OftenWrongTopics({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final often = app.topicStats.where((s) => s.oftenWrong).take(8).toList();
    if (often.isEmpty) return const QuietLine('한 유형을 $kMinSolved번 넘게 풀고 $kMinWrong번 넘게 틀리면 여기에 나와요');
    final many = {for (final s in often) s.subjectId}.length > 1;
    return StatTable(first: '유형', head: const ['틀림'], lines: [
      for (final s in often)
        StatLine(s.name, ['${s.wrong}번'],
            note: _statNote(app, s, many, ['${s.solved}번 풀이']), action: _redo(context, app, s, 'topic', s.name)),
    ]);
  }
}

/// 단원별 정답률: 이름 … 푼 수, 맞은 수, 정답률.
class UnitStats extends StatelessWidget {
  const UnitStats({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final l = app.unitStats;
    if (l.isEmpty) return const QuietLine('아직 기록이 없어요');
    final many = {for (final s in l) s.subjectId}.length > 1;
    return StatTable(first: '단원', head: const ['푼 수', '맞은 수', '정답률'], lines: [
      for (final s in l)
        if (s.name.isEmpty ? _subjectName(app, s.subjectId) : s.name case final String name)
          StatLine(name, ['${s.solved}', '${s.correct}', pct(s.accuracy)],
              note: _statNote(app, s, many), action: _redo(context, app, s, 'unit', name)),
    ]);
  }
}

/// 요일마다 가는 세로선 하나. 길이가 그날 공부한 시간이고, 오늘만 파랑이다.
class StudyLines extends StatelessWidget {
  const StudyLines({super.key, required this.app, this.height = 120});
  final AppState app;
  final double height;

  static const _wd = ['월', '화', '수', '목', '금', '토', '일'];

  @override
  Widget build(BuildContext context) {
    final days = app.lastDays();
    final ms = [for (final d in days) app.totalStudyMsOn(dayKey(d))];
    final top = math.max(30 * 60000, ms.reduce(math.max));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 14),
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final (i, d) in days.indexed)
          Expanded(
            child: Semantics(
              label: '${_wd[d.weekday - 1]}요일 ${studyLength(ms[i])}',
              excludeSemantics: true,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (ms[i] > 0)
                  FittedBox(fit: BoxFit.scaleDown, child: Text(studyLength(ms[i]), maxLines: 1, style: AppText.note)),
                const SizedBox(height: 4),
                Container(
                  width: 6,
                  height: ms[i] == 0 ? 0 : math.max(6, height * ms[i] / top),
                  decoration: BoxDecoration(
                      color: i == days.length - 1 ? SchoolLook.of(context).accent : AppColors.lineStrong,
                      borderRadius: BorderRadius.circular(AppTheme.radiusSmall)),
                ),
              ]),
            ),
          ),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        for (final (i, d) in days.indexed)
          Expanded(
            child: ExcludeSemantics(
              child: Text(_wd[d.weekday - 1],
                  textAlign: TextAlign.center,
                  style: i == days.length - 1
                      ? AppText.note.copyWith(color: AppColors.ink, fontWeight: FontWeight.w600)
                      : AppText.note),
            ),
          ),
      ]),
    ]);
  }
}

/// 공부 시간: 오늘 · 이번 주 · 요일별 · 과목별(이번 주).
class StudyTimePanel extends StatelessWidget {
  const StudyTimePanel({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final days = [for (final d in app.lastDays()) dayKey(d)];
    final week = days.fold<int>(0, (n, d) => n + app.totalStudyMsOn(d));
    final by = app.studyClock.bySubject(days, app.attempts).entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final rows = <(String, int)>[
      for (final e in by) (app.bank.subject(e.key)?.name ?? '과목 없음', e.value),
    ];
    Widget total(String label, int ms, Key key) => Text.rich(
          TextSpan(children: [
            TextSpan(text: '$label  ', style: AppText.note),
            WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: Text(studyLength(ms), key: key, style: AppText.row)),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 24, runSpacing: 4, children: [
        total('오늘', app.todayTotalStudyMs, const Key('study-today')),
        total('이번 주', week, const Key('study-week')),
      ]),
      StudyLines(app: app),
      const SizedBox(height: 14),
      if (rows.isEmpty) const QuietLine('문제를 푸는 동안만 재요. 1분 넘게 멈추면 세지 않아요'),
      for (final (i, r) in rows.indexed) LedgerRow(r.$1, value: studyLength(r.$2), last: i == rows.length - 1),
    ]);
  }
}

/// "맞음" · "틀림" 한 마디와 그 앞의 표시.
class AnswerWord extends StatelessWidget {
  const AnswerWord(this.correct, {super.key, this.style = AppText.row});
  final bool correct;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        ExcludeSemantics(child: SolvedMark(correct: correct, size: 15)),
        const SizedBox(width: 3),
        Text(correct ? '맞음' : '틀림', style: style.copyWith(color: SolvedMark.colorOf(correct))),
      ]);
}

/// 여러 문제의 푼 표시: 맞힌 수와 틀린 수. 한 문제뿐이면 표시만. 푼 것이 없으면 아무것도 없다.
class AnswerTally extends StatelessWidget {
  AnswerTally(AppState app, Iterable<Problem> problems, {super.key})
      : _marks = [for (final p in problems) app.lastResult(p.id)];
  final List<bool?> _marks;

  @override
  Widget build(BuildContext context) {
    int count(bool c) => _marks.where((m) => m == c).length;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final (c, word) in const [(true, '맞음'), (false, '틀림')])
        if (count(c) > 0)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Semantics(
              label: _marks.length == 1 ? word : '$word ${count(c)}',
              excludeSemantics: true,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                SolvedMark(correct: c, size: 15),
                if (_marks.length > 1) Text(' ${count(c)}', style: AppText.note.copyWith(color: SolvedMark.colorOf(c))),
              ]),
            ),
          ),
    ]);
  }
}
