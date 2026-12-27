import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/analysis.dart';
import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../widgets/analysis_panels.dart';
import '../widgets/common.dart';
import 'dashboard_screen.dart' show fmtStudy;
import 'history_screen.dart';
import 'stats_screen.dart';

/// 학습관리 — 세 칸:
/// 플래너 (시험 · 오늘 할 일 · 공부 시간 · 이번 주) / 분석 / 풀이 기록.
class PlannerScreen extends StatefulWidget {
  const PlannerScreen({super.key, this.initialView = 0});

  /// 0 플래너 · 1 분석 · 2 풀이 기록
  final int initialView;

  @override
  State<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends State<PlannerScreen> {
  Timer? _tick;
  final _todo = TextEditingController();
  late int _view = widget.initialView;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && AppScope.read(context).studying) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _todo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLayout.of(context);
    final tabs = TextTabs<int>(
      key: const Key('planner-view'),
      items: const [(0, '플래너'), (1, '분석'), (2, '풀이 기록')],
      selected: _view,
      onChanged: (v) => setState(() => _view = v),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(l.gutter, l.short ? 4 : l.top, l.gutter, l.short ? 8 : 20),
        child: l.short
            // 가로로 든 폰: 제목과 탭을 한 줄에
            ? Row(children: [const Text('학습 관리', style: AppText.titleSmall), const SizedBox(width: 32), Expanded(child: tabs)])
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const PageTitle('학습 관리'),
                const SizedBox(height: 10),
                tabs,
              ]),
      ),
      Expanded(
        child: switch (_view) {
          1 => const StatsScreen(embedded: true),
          2 => const HistoryScreen(embedded: true),
          _ => _planner(context),
        },
      ),
    ]);
  }

  Widget _planner(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLayout.of(context);
    return LayoutBuilder(builder: (context, box) {
      final inner = math.min(box.maxWidth - l.gutter * 2, 1240.0);
      const gap = SizedBox(height: 36);
      return ListView(
        padding: EdgeInsets.fromLTRB(l.gutter, 4, math.max(l.gutter, box.maxWidth - l.gutter - inner), 48),
        children: inner >= 640
            ? [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_exam(app), gap, _todos(app)]),
                  ),
                  SizedBox(width: l.wide ? 56 : 36),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_time(app), gap, _week(app)]),
                  ),
                ]),
              ]
            : [_exam(app), gap, _todos(app), gap, _time(app), gap, _week(app)],
      );
    });
  }

  // ---------------------------------------------------------------- 시험
  Widget _exam(AppState app) {
    final l = app.learner;
    final d = app.dDay;
    final date = l.examDate == 0 ? null : DateTime.fromMillisecondsSinceEpoch(l.examDate);
    final wrong = app.wrongNote.length;
    return Section('시험', children: [
      LedgerRow(
        date == null ? '시험 날짜 정하기' : l.examName,
        key: const Key('dday-edit'),
        note: date == null ? null : '${date.year}년 ${date.month}월 ${date.day}일',
        value: date == null ? null : (d > 0 ? 'D-$d' : (d == 0 ? 'D-DAY' : 'D+${-d}')),
        onTap: () => _editDday(app),
      ),
      if (date != null && d > 0 && wrong > 0) QuietLine('오답 $wrong개는 하루 ${(wrong / d).ceil()}개씩 풀면 시험 전에 끝나요.'),
    ]);
  }

  Future<void> _editDday(AppState app) async {
    final name = TextEditingController(text: app.learner.examName);
    var date = app.learner.examDate == 0
        ? DateTime.now().add(const Duration(days: 28))
        : DateTime.fromMillisecondsSinceEpoch(app.learner.examDate);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          scrollable: true,
          title: const Text('목표 시험'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: name, decoration: const InputDecoration(hintText: '시험 이름 (예: 공업수학 중간고사)')),
            const SizedBox(height: 8),
            TextChoices<String>(
              items: const [('중간고사', '중간고사'), ('기말고사', '기말고사'), ('인적성', '인적성'), ('NCS', 'NCS'), ('편입시험', '편입시험'), ('퀴즈', '퀴즈')],
              selected: name.text,
              onChanged: (n) => set(() => name.text = n),
            ),
            const SizedBox(height: 8),
            LedgerRow(
              '날짜',
              value: '${date.year}년 ${date.month}월 ${date.day}일',
              onTap: () async {
                final picked = await showDatePicker(
                  context: ctx,
                  initialDate: date,
                  firstDate: DateTime.now().subtract(const Duration(days: 1)),
                  lastDate: DateTime.now().add(const Duration(days: 800)),
                );
                if (picked != null) set(() => date = picked);
              },
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('저장')),
          ],
        ),
      ),
    );
    if (ok == true) {
      app.updateLearner((l) {
        l.examName = name.text.trim().isEmpty ? '시험' : name.text.trim();
        l.examDate = DateTime(date.year, date.month, date.day).millisecondsSinceEpoch;
      });
    }
  }

  // ---------------------------------------------------------------- 공부 시간
  Widget _time(AppState app) {
    final on = app.studying;
    final today = app.todayStudyMs;
    final inApp = app.appStudyMsOn(dayKey(DateTime.now()));
    final running = on ? DateTime.now().millisecondsSinceEpoch - (app.studyStartedAt ?? 0) : 0;
    return Section('공부 시간', children: [
      FocusPanel(
        padding: const EdgeInsets.fromLTRB(20, 16, 16, 16),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(on ? '재는 중 ${fmtStudy(running)}' : '타이머', style: AppText.note),
              Text(on ? fmtStudy(today) : studyLength(today), style: AppText.section),
            ]),
          ),
          const SizedBox(width: 12),
          FilledButton(
            key: const Key('planner-study-toggle'),
            onPressed: on ? app.stopStudy : app.startStudy,
            child: Text(on ? '멈추기' : '공부 시작'),
          ),
        ]),
      ),
      const SizedBox(height: 4),
      LedgerRow('문제 푼 시간', value: studyLength(inApp), last: true),
    ]);
  }

  // ---------------------------------------------------------------- 할 일
  Widget _todos(AppState app) {
    final todos = app.todayTodos;
    final set = app.dailySet;
    final done = todos.where((t) => t.done).length;
    void add() {
      app.addTodo(_todo.text);
      _todo.clear();
    }

    return Section('오늘 할 일', trailing: todos.isEmpty ? null : Text('$done / ${todos.length}', style: AppText.note), children: [
      // 앱이 정해 주는 할 일
      if (set.problemIds.isNotEmpty)
        LedgerRow('오늘의 오답 변형 세트', value: '${set.doneCount} / ${set.problemIds.length}', quiet: set.complete),
      for (final t in todos)
        Dismissible(
          key: ValueKey(t.id),
          onDismissed: (_) => app.removeTodo(t.id),
          background: const ColoredBox(color: AppColors.paperDeep),
          child: InkWell(
            onTap: () => app.toggleTodo(t.id),
            child: Column(children: [
              Row(children: [
                SizedBox(
                  width: 44,
                  height: 52,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Checkbox(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      value: t.done,
                      onChanged: (_) => app.toggleTodo(t.id),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(t.text,
                        style: t.done
                            ? AppText.row.copyWith(color: AppColors.inkMuted, decoration: TextDecoration.lineThrough)
                            : AppText.row),
                  ),
                ),
                IconButton(
                  tooltip: '지우기',
                  icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.inkMuted),
                  onPressed: () => app.removeTodo(t.id),
                ),
              ]),
              const Divider(),
            ]),
          ),
        ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: TextField(
            key: const Key('todo-input'),
            controller: _todo,
            decoration: const InputDecoration(hintText: '할 일 적기', isDense: true),
            onSubmitted: (_) => add(),
          ),
        ),
        const SizedBox(width: 8),
        TextButton(
          key: const Key('todo-add'),
          style: TextButton.styleFrom(minimumSize: const Size(56, 48)),
          onPressed: add,
          child: const Text('추가'),
        ),
      ]),
      if (todos.isEmpty) const QuietLine('끝내지 못한 할 일은 다음 날로 넘어가요.'),
    ]);
  }

  // ---------------------------------------------------------------- 이번 주
  Widget _week(AppState app) {
    final days = [for (final d in app.lastDays()) dayKey(d)];
    final timer = days.fold<int>(0, (n, d) => n + app.studyMsOn(d));
    final inApp = days.fold<int>(0, (n, d) => n + app.appStudyMsOn(d));
    final solved = days.fold<int>(0, (n, d) => n + (app.daily[d]?.solved ?? 0));
    return Section('이번 주', children: [
      StudyLines(app: app, height: 84),
      const SizedBox(height: 14),
      LedgerRow('문제 푼 시간', value: studyLength(inApp)),
      LedgerRow('타이머', value: studyLength(timer)),
      LedgerRow('푼 문제', value: '$solved', last: true),
    ]);
  }
}
