import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/records.dart';
import '../app/school_look.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../widgets/analysis_panels.dart' show TextChoices;
import '../widgets/answer_panel.dart' show expectedDisplay;
import '../widgets/billing_parts.dart' show LockedNotice;
import '../widgets/common.dart';
import '../widgets/ink_preview.dart';
import 'questions_screen.dart' show AskTeacherScreen;
import 'solve_screen.dart';
import '../widgets/problem_stem.dart';

class WrongNoteScreen extends StatefulWidget {
  const WrongNoteScreen({super.key});

  @override
  State<WrongNoteScreen> createState() => _WrongNoteScreenState();
}

class _WrongNoteScreenState extends State<WrongNoteScreen> {
  int _tab = 0; // 0 due, 1 all, 2 resolved, 3 bookmarks
  String? _subject;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final now = DateTime.now().millisecondsSinceEpoch;
    List<ProblemState> list;
    switch (_tab) {
      case 0:
        list = app.wrongNote.where((s) => s.isDue(now)).toList();
        break;
      case 1:
        list = app.wrongNote;
        break;
      case 2:
        list = app.resolvedWrong;
        break;
      default:
        list = app.bookmarks;
    }
    list = list.where((s) {
      if (_subject == null) return true;
      return app.problem(s.baseId)?.subjectId == _subject;
    }).toList();
    final shown = [
      for (final s in list)
        if (app.problem(s.baseId) case final Problem p) p,
    ];
    final due = app.wrongNote.where((s) => s.isDue(now)).toList();
    // only the courses the student has actually solved problems in
    final solvedIds = {for (final a in app.attempts) a.subjectId};
    final solvedCourses = [
      for (final s in app.bank.subjects)
        if (solvedIds.contains(s.id)) s
    ];

    final counts = {
      0: due.length,
      1: app.wrongNote.length,
      2: app.resolvedWrong.length,
      3: app.bookmarks.length,
    };

    final l = AppLayout.of(context);
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth - l.gutter * 2 >= 1040 ? 2 : 1;
      final inner = math.min(box.maxWidth - l.gutter * 2, cols == 2 ? 1400.0 : 760.0);
      return ListView(
        padding: EdgeInsets.fromLTRB(l.gutter, l.top, math.max(l.gutter, box.maxWidth - l.gutter - inner), 48),
        children: [
          const PageTitle('오답노트', note: '1일, 3일, 7일 뒤에 다시 맞히면 졸업해요.'),
          if (due.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: l.short ? 12 : 22),
              child: FocusPanel(
                padding: l.short ? const EdgeInsets.all(16) : null,
                child: ActionRow(
                  breakAt: 320,
                  actions: [
                    FilledButton(
                      key: const Key('wn-start'),
                      onPressed: () => SolveScreen.open(
                        context,
                        title: '오답 복습',
                        mode: 'review',
                        problems: [
                          for (final s in due)
                            if (app.problem(s.baseId) case final Problem p) app.hasVariant(p) ? app.makeVariant(p) : p,
                        ],
                      ),
                      child: const Text('복습 시작'),
                    ),
                  ],
                  child: Text('오늘 복습할 문제 ${due.length}개', style: AppText.row),
                ),
              ),
            ),
          SizedBox(height: l.short ? 8 : 20),
          TextTabs<int>(
            key: const Key('wn-tabs'),
            items: [
              for (final (i, label) in [(0, '오늘 복습'), (1, '전체 오답'), (2, '졸업'), (3, '북마크')])
                (i, counts[i]! > 0 ? '$label ${counts[i]}' : label),
            ],
            selected: _tab,
            onChanged: (v) => setState(() => _tab = v),
          ),
          if (solvedCourses.isNotEmpty) ...[
            const SizedBox(height: 6),
            TextChoices<String?>(
              items: [(null, '모든 과목'), for (final s in solvedCourses) (s.id, s.name)],
              selected: _subject,
              onChanged: (v) => setState(() => _subject = v),
              keyOf: (v) => v == null ? null : Key('wn-subject-$v'),
            ),
          ],
          // 지금 보이는 목록을 그대로 다시 풀기 (오늘 복습을 모두 볼 때는 위의 버튼이 같은 일을 한다)
          if (shown.isNotEmpty && (_tab != 0 || _subject != null))
            Align(
              alignment: Alignment.centerLeft,
              child: _TextAction(
                '보이는 ${shown.length}문제 모두 다시 풀기',
                key: const Key('wn-redo-all'),
                onTap: () => SolveScreen.open(context, title: '다시 풀기', mode: 'review', problems: shown),
              ),
            ),
          if (app.lockedNoteCount > 0) LockedNotice('잠긴 교재의 오답·북마크가 ${app.lockedNoteCount}개 있어요.'),
          const SizedBox(height: 12),
          if (list.isEmpty)
            EmptyState(
              title: _tab == 0
                  ? '지금 복습할 문제가 없어요'
                  : _tab == 3
                      ? '북마크한 문제가 없어요'
                      : '여기는 비어 있어요',
              message: _tab == 0 ? '오늘 틀린 문제는 내일 이곳에 다시 나와요.' : null,
            )
          else
            Wrap(spacing: 56, children: [
              for (final s in list)
                SizedBox(width: (inner - (cols - 1) * 56) / cols, child: _WrongEntry(key: ValueKey(s.baseId), state: s)),
            ]),
        ],
      );
    });
  }
}

/// 왼쪽 끝을 본문에 맞춘 글자 버튼.
class _TextAction extends StatelessWidget {
  const _TextAction(this.label, {super.key, required this.onTap, this.strong = true});
  final String label;
  final VoidCallback onTap;
  final bool strong;

  @override
  Widget build(BuildContext context) => TextButton(
        style: TextButton.styleFrom(
            minimumSize: const Size(44, 48),
            padding: const EdgeInsets.only(right: 20),
            alignment: Alignment.centerLeft,
            foregroundColor: strong ? SchoolLook.of(context).accent : AppColors.inkSoft),
        onPressed: onTap,
        child: Text(label),
      );
}

/// 오답 하나. 위에 가는 줄을 긋고 유형 … 복습할 날, 문제, 내 답과 정답, 할 수 있는 일.
class _WrongEntry extends StatelessWidget {
  const _WrongEntry({super.key, required this.state});
  final ProblemState state;

  String _when(int? at) {
    if (at == null) return '';
    final now = DateTime.now();
    final d = DateTime.fromMillisecondsSinceEpoch(at);
    final days = DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
    if (days <= 0) return '오늘 복습';
    if (days == 1) return '내일 복습';
    return '$days일 후 복습';
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.problem(state.baseId);
    if (p == null) return const SizedBox();
    final wrongAns = state.lastWrongAnswer;
    final hasInk =
        state.lastWrongAttemptId != null && app.attempts.any((a) => a.id == state.lastWrongAttemptId && a.hasInk);
    final right = p.isEssay
        ? expectedDisplay(p)
        : p.isChoice
            ? circled(int.tryParse(p.answer) ?? 0)
            : '${p.answer} ${p.answerUnit ?? ''}'.trim();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(),
      const SizedBox(height: 16),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(p.topic.isEmpty ? p.unit : p.topic, style: AppText.section)),
              const SizedBox(width: 6),
              SolvedMark(correct: app.lastResult(state.baseId)),
            ]),
            Text('${p.subjectName} · ${state.attempts}번 풀어 ${state.wrong}번 틀림', style: AppText.note),
          ]),
        ),
        const SizedBox(width: 16),
        if (state.inWrongNote)
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(_when(state.nextReviewAt), style: AppText.note.copyWith(color: AppColors.ink)),
            Text('복습 ${state.reviewStage} / 3', style: AppText.note),
          ])
        else if (state.resolvedAt != null)
          const Text('졸업', style: AppText.note),
      ]),
      const SizedBox(height: 10),
      ProblemStem(p, maxLines: 4, style: AppText.row.copyWith(fontWeight: FontWeight.w400, height: 1.6)),
      const SizedBox(height: 12),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (wrongAns != null)
              _kv('내 답', p.isChoice ? circled(int.tryParse(wrongAns) ?? 0) : wrongAns, AppColors.wrong),
            _kv(p.isEssay ? '모범' : '정답', right, AppColors.ink),
            if (state.note.isNotEmpty) _kv('메모', state.note, AppColors.ink),
          ]),
        ),
        if (hasInk) ...[
          const SizedBox(width: 12),
          SizedBox(width: 150, child: InkThumbnail(attemptId: state.lastWrongAttemptId!, height: 88)),
        ],
      ]),
      const SizedBox(height: 4),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        _TextAction('다시 풀기', onTap: () => SolveScreen.open(context, title: '다시 풀기', mode: 'review', problems: [p])),
        if (p.hasTemplate)
          _TextAction('변형 3문제',
              strong: false,
              onTap: () =>
                  SolveScreen.open(context, title: '변형으로 복습', mode: 'variant', problems: app.variantsFor(p, 3))),
        _TextAction('해설', strong: false, onTap: () => _showSolution(context, p)),
        _TextAction('메모', strong: false, onTap: () => _editNote(context, app, state)),
        if (app.signedIn && !app.isTeacher)
          _TextAction('선생님께 질문',
              key: Key('wn-ask-${p.id}'), strong: false, onTap: () => AskTeacherScreen.open(context, problem: p)),
        if (state.inWrongNote)
          _TextAction('이해했어요', strong: false, onTap: () => app.markResolved(state.baseId)),
      ]),
      const SizedBox(height: 14),
    ]);
  }

  Widget _kv(String k, String v, Color c) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          SizedBox(width: 44, child: Text(k, style: AppText.note)),
          Flexible(child: Text(v, style: AppText.row.copyWith(color: c))),
        ]),
      );

  void _editNote(BuildContext context, AppState app, ProblemState s) {
    final ctl = TextEditingController(text: s.note);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('오답 메모'),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: ctl,
            maxLines: 4,
            autofocus: true,
            decoration: const InputDecoration(hintText: '왜 틀렸는지, 다음엔 무엇을 조심할지 적어 두세요'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(
            onPressed: () {
              app.setNote(s.baseId, ctl.text.trim());
              Navigator.pop(ctx);
            },
            child: const Text('저장'),
          ),
        ],
      ),
    );
  }

  void _showSolution(BuildContext context, Problem p) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('해설'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: ProblemSolution(p,
                style: AppText.row.copyWith(
                    fontWeight: FontWeight.w400, height: 1.7, fontFamily: p.texStyle ? AppTheme.texSerif : null)),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('닫기'))],
      ),
    );
  }
}
