import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/records.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../ink/ink_model.dart';
import '../widgets/analysis_panels.dart' show AnswerWord, TextChoices;
import '../widgets/billing_parts.dart' show LockedNotice;
import '../widgets/common.dart';
import '../widgets/ink_preview.dart';
import '../widgets/math_text.dart';
import 'solve_screen.dart';
import '../widgets/problem_stem.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, this.embedded = false});

  /// 학습관리 안의 한 칸으로 넣을 때: 큰 제목 없이.
  final bool embedded;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  int _filter = 0; // 0 all, 1 correct, 2 wrong
  int _limit = 80;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final all = app.attempts.reversed.where((a) {
      if (_filter == 1) return a.correct;
      if (_filter == 2) return !a.correct;
      return true;
    }).toList();
    final shown = all.take(_limit).toList();
    final groups = <String, List<Attempt>>{};
    for (final a in shown) {
      groups.putIfAbsent(dayKey(DateTime.fromMillisecondsSinceEpoch(a.at)), () => []).add(a);
    }

    final l = AppLayout.of(context);
    return LayoutBuilder(builder: (context, box) {
      // 넓은 화면은 날짜를 왼쪽 단에, 기록을 오른쪽 단에
      final beside = box.maxWidth - l.gutter * 2 >= 860;
      final inner = math.min(box.maxWidth - l.gutter * 2, beside ? 960.0 : 760.0);
      return ListView(
        padding: EdgeInsets.fromLTRB(
            l.gutter, widget.embedded ? 0 : l.top, math.max(l.gutter, box.maxWidth - l.gutter - inner), 48),
        children: [
          if (!widget.embedded) ...[const PageTitle('풀이 기록'), const SizedBox(height: 10)],
          TextChoices<int>(
            items: const [(0, '전체'), (1, '맞은 문제'), (2, '틀린 문제')],
            selected: _filter,
            onChanged: (v) => setState(() => _filter = v),
          ),
          const SizedBox(height: 12),
          if (shown.isEmpty) const EmptyState(title: '아직 기록이 없어요', message: '문제를 풀면 날짜별로 쌓여요.'),
          for (final e in groups.entries) ...[
            if (beside)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 180,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const SizedBox(height: 12),
                    Text(_dayLabel(e.key), style: AppText.section),
                    Text(_dayNote(e.value), style: AppText.note),
                  ]),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Divider(),
                    for (final a in e.value) _AttemptRow(attempt: a),
                  ]),
                ),
              ])
            else
              Section(_dayLabel(e.key), note: _dayNote(e.value), children: [for (final a in e.value) _AttemptRow(attempt: a)]),
            const SizedBox(height: 28),
          ],
          if (all.length > shown.length)
            Center(
              child: TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                  onPressed: () => setState(() => _limit += 80),
                  child: const Text('더 보기')),
            ),
        ],
      );
    });
  }

  static String _dayNote(List<Attempt> l) => '${l.length}문제 중 ${l.where((a) => a.correct).length}개 맞힘';

  String _dayLabel(String key) {
    final today = dayKey(DateTime.now());
    final yest = dayKey(DateTime.now().subtract(const Duration(days: 1)));
    if (key == today) return '오늘';
    if (key == yest) return '어제';
    final p = key.split('-');
    return '${int.parse(p[1])}월 ${int.parse(p[2])}일';
  }
}

/// 기록 한 줄: 유형, 내 답과 정답 … 맞음·틀림, 걸린 시간.
class _AttemptRow extends StatelessWidget {
  const _AttemptRow({required this.attempt});
  final Attempt attempt;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final a = attempt;
    final sub = app.bank.subject(a.subjectId);
    final p = app.problem(a.problemId);
    final given = (p?.isChoice ?? false) ? circled(int.tryParse(a.answer) ?? 0) : a.answer;
    final d = DateTime.fromMillisecondsSinceEpoch(a.at);
    final clock = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return LedgerRow(
      a.topic.isEmpty ? a.unit : a.topic,
      note: [
        clock,
        if (sub != null) sub.name,
        if (a.isVariant) '변형',
        '내 답 $given',
        if (!a.correct && !app.isLockedProblem(a.baseId)) '정답 ${a.expected}',
        if (a.hasInk) '필기 있음',
      ].join(' · '),
      trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        AnswerWord(a.correct),
        Text(fmtDuration(a.timeMs), style: AppText.note),
      ]),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AttemptDetailScreen(attempt: a))),
    );
  }
}

/// 그때 푼 문제와 필기. 넓으면 나란히, 폰 세로에서는 탭으로 나눈다.
class AttemptDetailScreen extends StatefulWidget {
  const AttemptDetailScreen({super.key, required this.attempt});
  final Attempt attempt;

  @override
  State<AttemptDetailScreen> createState() => _AttemptDetailScreenState();
}

class _AttemptDetailScreenState extends State<AttemptDetailScreen> {
  bool _ink = false;
  Future<InkDocument?>? _doc;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _doc ??= AppScope.read(context).loadAttemptInk(widget.attempt.id);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLayout.of(context);
    final a = widget.attempt;
    final p = app.problem(a.problemId);
    final replay = FutureBuilder<InkDocument?>(
      future: _doc,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        final doc = snap.data;
        return doc == null || doc.isEmpty ? const EmptyState(title: '저장된 필기가 없어요') : InkReplay(doc: doc);
      },
    );
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: l.short ? 48 : null,
        title: Text(a.topic.isEmpty ? '풀이 기록' : a.topic),
        actions: [
          if (p != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                onPressed: () => SolveScreen.open(context, title: '다시 풀기', mode: 'review', problems: [p]),
                child: const Text('다시 풀기'),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, box) {
          if (box.maxWidth >= 760) {
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                width: math.min(460, box.maxWidth * .46),
                child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(l.gutter, 8, 28, 40), child: _problem(context, app, a, p)),
              ),
              Expanded(child: Padding(padding: EdgeInsets.fromLTRB(0, 0, l.gutter, 16), child: replay)),
            ]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: l.gutter),
              child: TextTabs<bool>(
                items: const [(false, '문제와 해설'), (true, '필기')],
                selected: _ink,
                onChanged: (v) => setState(() => _ink = v),
              ),
            ),
            Expanded(
              child: _ink
                  ? Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 12), child: replay)
                  : SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(l.gutter, 16, l.gutter, 40), child: _problem(context, app, a, p)),
            ),
          ]);
        }),
      ),
    );
  }

  Widget _problem(BuildContext context, AppState app, Attempt a, Problem? p) {
    final body = AppText.row.copyWith(fontWeight: FontWeight.w400, height: 1.7);
    final given = (p?.isChoice ?? false) ? circled(int.tryParse(a.answer) ?? 0) : a.answer;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${a.correct ? '맞음' : '틀림'} · ${fmtDate(a.at)} · ${fmtDuration(a.timeMs)}', style: AppText.note),
      const SizedBox(height: 14),
      if (p != null) ...[
        ProblemStem(p, style: body),
        if (p.boxItems.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final b in p.boxItems) MathText(b, style: body.copyWith(color: AppColors.inkSoft)),
        ],
        if (p.isChoice) ...[
          const SizedBox(height: 10),
          for (var i = 0; i < p.choices.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: MathText('${circled(i + 1)} ${p.choices[i]}',
                  style: body.copyWith(color: '${i + 1}' == p.answer ? AppColors.correct : AppColors.inkSoft)),
            ),
        ],
        const SizedBox(height: 16),
      ],
      Text('내 답: $given',
          style: a.correct ? AppText.row : AppText.row.copyWith(color: AppColors.wrong)),
      if (app.isLockedProblem(a.baseId))
        const LockedNotice('잠긴 교재의 문제예요.')
      else
        Text('정답: ${a.expected}', style: AppText.row),
      if (p != null) ...[
        const SizedBox(height: 24),
        const SectionHeader('해설'),
        const SizedBox(height: 14),
        ProblemSolution(p, style: body),
      ],
    ]);
  }
}
