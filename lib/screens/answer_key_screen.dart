import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/records.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../widgets/answer_panel.dart' show gradeAnswer, expectedDisplay, answerDisplay, showAnswerKeypad;
import '../widgets/common.dart';
import '../widgets/study_tracked.dart';
import 'community_screen.dart' show plainLine;
import 'workbook_screen.dart' show byTableOfContents, tocRowLabel, usesTableOfContents;

/// 답안표 — 교재의 문항을 목차별로 한눈에 보는 표.
///
///  · 학생: 자기 답을 쭉 적고 한 번에 채점한다 (교재를 풀고 옮겨 적듯이).
///    이미 채점된 문항은 잠기고 O/X 와 정답이 보인다.
///  · 선생님: 정답을 보고 고친다. 고친 정답은 서버를 거쳐 학생 태블릿까지 반영된다.
class AnswerKeyScreen extends StatefulWidget {
  const AnswerKeyScreen({super.key, required this.workbookId});
  final String workbookId;

  static Future<void> open(BuildContext context, String workbookId) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => StudyTracked(workbookId: workbookId, child: AnswerKeyScreen(workbookId: workbookId))));

  @override
  State<AnswerKeyScreen> createState() => _AnswerKeyScreenState();
}

class _AnswerKeyScreenState extends State<AnswerKeyScreen> {
  final _typed = <String, String>{}; // 문항 id → 적은 답 (학생: 내 답, 선생님: 고친 정답)
  final _controllers = <String, TextEditingController>{};
  bool _busy = false;
  String _msg = '';
  bool _bad = false;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(Problem p, {required String initial}) =>
      _controllers.putIfAbsent(p.id, () => TextEditingController(text: initial));

  void _say(String msg, {bool bad = false}) {
    if (mounted) {
      setState(() {
        _msg = msg;
        _bad = bad;
      });
    }
  }

  /// 선생님: 정답 고쳐 저장.
  Future<void> _saveKey(AppState app, String bookId) async {
    FocusScope.of(context).unfocus();
    final changes = Map<String, String>.from(_typed);
    if (changes.isEmpty) {
      _say('고친 정답이 없어요');
      return;
    }
    setState(() {
      _busy = true;
      _msg = '';
    });
    try {
      final n = await app.updateAnswers(bookId, changes);
      _typed.clear();
      _say('$n개 고쳤어요 · 서버에 올리는 중이에요');
    } catch (e) {
      _say('저장하지 못했어요', bad: true);
    }
    if (mounted) setState(() => _busy = false);
  }

  /// 학생: 적어 둔 답을 한 번에 채점.
  Future<void> _grade(AppState app, List<Problem> ps) async {
    FocusScope.of(context).unfocus();
    final todo = [
      for (final p in ps)
        if ((_typed[p.id] ?? '').trim().isNotEmpty && app.stateOf(p.id).attempts == 0) p,
    ];
    if (todo.isEmpty) {
      _say('적은 답이 없어요');
      return;
    }
    setState(() {
      _busy = true;
      _msg = '';
    });
    var right = 0;
    for (final p in todo) {
      final given = _typed[p.id]!.trim();
      final g = gradeAnswer(p, given);
      if (g.correct) right++;
      await app.record(p, answer: given, expected: expectedDisplay(p), correct: g.correct, timeMs: 0, mode: 'practice');
      _typed.remove(p.id);
    }
    _say('${todo.length}문항 채점 · 맞은 개수 $right');
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final w = app.bank.workbook(widget.workbookId);
    if (w == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('교재를 찾을 수 없어요')));
    final ps = app.bank.problemsOf(w);
    final teacher = app.isTeacher;
    final bookId = teacher ? app.bookIdOfWorkbook(w.id) : null;
    final toc = usesTableOfContents(ps);
    // 학생이 적었던 답 (문항마다 마지막 풀이)
    final mine = <String, Attempt>{for (final a in app.attempts) a.problemId: a};
    final left = teacher ? 0 : ps.where((p) => app.stateOf(p.id).attempts == 0).length;

    final layout = AppLayout.of(context);
    final g = layout.gutter;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: layout.short ? 52 : 64,
        title: const Text('답안표'),
        actions: [
          if (teacher && bookId != null)
            FilledButton(
              key: const Key('answers-save'),
              onPressed: _busy ? null : () => _saveKey(app, bookId),
              style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
              child: Text(_busy ? '저장하는 중…' : (_typed.isEmpty ? '저장' : '저장 (${_typed.length})')),
            ),
          if (!teacher)
            FilledButton(
              key: const Key('answers-grade'),
              onPressed: _busy || _typed.isEmpty ? null : () => _grade(app, ps),
              style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
              child: Text(_busy ? '채점하는 중…' : (_typed.isEmpty ? '채점하기' : '채점하기 (${_typed.length})')),
            ),
          const SizedBox(width: 16),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // 결과 한 줄은 아래로 내려가 있어도 보이게 목록 밖에 둔다
          if (_msg.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(g, 0, g, 8),
              child: Text(_msg,
                  key: const Key('answers-msg'),
                  style: AppText.row.copyWith(fontSize: 15, color: _bad ? AppColors.wrong : AppColors.ink)),
            ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(g, 4, g, 40),
              children: [
                PageTitle(
                  w.title,
                  note: teacher
                      ? (bookId == null ? '이 교재는 앱에 들어 있는 문제라 여기서는 정답을 고칠 수 없어요' : '고친 정답은 저장하면 학생 기기에도 반영돼요')
                      : '아직 안 푼 $left문항${left == ps.length ? '' : ' · 채점된 문항은 고칠 수 없어요'}',
                ),
                SizedBox(height: layout.short ? 8 : 20),
                for (final (section, idx) in byTableOfContents(ps)) ...[
                  if (section.isNotEmpty)
                    SectionHeader(section, trailing: Text('${idx.length}문항', style: AppText.note)),
                  for (final k in idx)
                    _AnswerRow(
                      n: k + 1,
                      problem: ps[k],
                      teacher: teacher,
                      withUnit: toc,
                      state: app.stateOf(ps[k].id),
                      attempt: mine[ps[k].id],
                      controller: _controllerFor(ps[k], initial: teacher ? ps[k].answer : ''),
                      editable: teacher ? bookId != null : app.stateOf(ps[k].id).attempts == 0,
                      changed: _typed.containsKey(ps[k].id),
                      onChanged: (v) {
                        final p = ps[k];
                        setState(() {
                          final t = v.trim();
                          if (t.isEmpty || (teacher && t == p.answer.trim())) {
                            _typed.remove(p.id);
                          } else {
                            _typed[p.id] = t;
                          }
                        });
                      },
                    ),
                  const SizedBox(height: 24),
                ],
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

/// 답안표 한 줄: 번호, 유형(과 문제 첫머리) … 내 답이나 입력칸.
class _AnswerRow extends StatelessWidget {
  const _AnswerRow({
    required this.n,
    required this.problem,
    required this.teacher,
    required this.withUnit,
    required this.state,
    required this.attempt,
    required this.controller,
    required this.editable,
    required this.changed,
    required this.onChanged,
  });
  final int n;
  final Problem problem;
  final bool teacher;
  final bool withUnit;
  final ProblemState state;
  final Attempt? attempt;
  final TextEditingController controller;
  final bool editable;
  final bool changed;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = problem;
    final graded = !teacher && state.attempts > 0;
    return LayoutBuilder(builder: (context, box) {
      final roomy = box.maxWidth >= 860;
      final stem = plainLine(p.stem, roomy ? 120 : (box.maxWidth < 560 ? 22 : 40));
      return LedgerRow(
        tocRowLabel(p, withUnit: withUnit),
        lead: '$n',
        note: roomy || stem.isEmpty ? null : stem,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (roomy)
            SizedBox(
              width: box.maxWidth * 0.42,
              child: Text(stem, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note),
            ),
          const SizedBox(width: 16),
          SizedBox(width: 132, child: graded ? _result(p) : _input(context, p)),
        ]),
      );
    });
  }

  /// 채점된 문항: 내가 쓴 답과 O/X, 아래에 정답.
  Widget _result(Problem p) {
    final right = state.lastCorrect == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        Flexible(
          child: Text(answerDisplay(p, attempt?.answer ?? state.lastWrongAnswer ?? ''),
              key: Key('answer-done-${p.id}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.row),
        ),
        const SizedBox(width: 10),
        Text(right ? 'O' : 'X',
            style:
                AppText.row.copyWith(fontWeight: FontWeight.w600, color: right ? AppColors.correct : AppColors.wrong)),
      ]),
      if (!right) Text('정답 ${expectedDisplay(p)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note),
    ]);
  }

  Widget _input(BuildContext context, Problem p) {
    final choices = p.choices.isNotEmpty;
    return TextField(
      key: Key('answer-${p.id}'),
      controller: controller,
      enabled: editable,
      textAlign: TextAlign.center,
      keyboardType: choices ? TextInputType.number : TextInputType.text,
      inputFormatters: choices ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(1)] : null,
      style: AppText.row.copyWith(fontWeight: changed ? FontWeight.w600 : FontWeight.w500),
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        hintText: teacher ? '정답' : '내 답',
        // 복소수(i)·√·π·±·구간 기호 키패드 — 시스템 키보드에 없는 기호를 넣을 때
        suffixIcon: choices || !editable
            ? null
            : IconButton(
                key: Key('answer-keypad-${p.id}'),
                tooltip: '수학 기호 키패드 (i, √, π, ±, ∞ …)',
                iconSize: 20,
                icon: const Icon(Icons.calculate_outlined, color: AppColors.inkMuted),
                onPressed: () async {
                  final res =
                      await showAnswerKeypad(context, problem: p, initial: controller.text, color: AppColors.ink);
                  if (res == null) return;
                  controller.text = res;
                  onChanged(res);
                },
              ),
      ),
      onChanged: onChanged,
    );
  }
}
