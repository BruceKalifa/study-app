import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../widgets/analysis_panels.dart' show AnswerWord;
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import '../widgets/problem_card.dart' show showsOrigin;
import 'answer_key_screen.dart';
import 'book_wait.dart';
import 'open_book.dart';
import 'solve_screen.dart';
import 'subject_book_screen.dart' show BookFrame;

/// 교재 한 권: problems in order, progress, 이어 풀기 / 틀린 것만.
/// 개념 교재(CORE TYPE 처럼 개념·실전개념이 문제와 함께 든 책)는 목차마다 개념 카드가 문제 위에 나온다.
class WorkbookScreen extends StatefulWidget {
  const WorkbookScreen({super.key, required this.workbookId});
  final String workbookId;

  static Future<void> open(BuildContext context, String id) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => WorkbookScreen(workbookId: id)));

  @override
  State<WorkbookScreen> createState() => _WorkbookScreenState();
}

class _WorkbookScreenState extends State<WorkbookScreen> {
  /// 전체 | 개념 | 문제
  String _show = 'all';

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final w = app.bank.workbook(widget.workbookId);
    if (w == null) return BookWait(bookId: widget.workbookId);
    final course = app.bank.subject(w.course);
    final color = Color(course?.color ?? 0xFF5B6475);
    final ps = app.bank.problemsOf(w);
    final (done, total) = app.workbookProgress(w);
    final unsolved = [for (final p in ps) if (!app.isSolved(p.id)) p];
    final wrong = [for (final p in ps) if (app.stateOf(p.id).inWrongNote) p];
    final firstOpen = ps.indexWhere((p) => !app.isSolved(p.id));
    final onShelf = app.hasWorkbook(w.id);
    // 내 교재에 없는 책은 미리보기 — 풀기 버튼을 누르면 담고 바로 시작
    void solve(VoidCallback go) {
      if (!onShelf) {
        app.addWorkbook(w.id);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('「${w.title}」을(를) 내 교재에 담았어요')));
      }
      go();
    }

    final concepts = app.bank.conceptsOf(w);
    final groups = tocGroups(ps, concepts);
    // 목차 순서대로 펼친 개념들 — 개념 화면에서 앞뒤로 넘기는 순서
    final readOrder = [for (final g in groups) ...g.concepts];
    final showConcepts = _show != 'problem';
    final showProblems = _show != 'concept';
    void read(Concept c) => openConcept(context, concepts: readOrder, c: c, workbookId: w.id, color: color);

    return BookFrame(
      barTitle: w.series.isNotEmpty ? w.series : course?.name,
      title: w.title,
      note: [
        [
          stageLabel(w.stage),
          for (final t in [w.level, w.scope, w.publisher])
            if (t.isNotEmpty) t,
          if (concepts.isNotEmpty) '개념 ${concepts.length}편',
        ].join(' · '),
        if (w.desc.isNotEmpty) w.desc,
      ].join('\n'),
      now: total == 0
          ? null
          : done == 0
              ? '$total문항'
              : (unsolved.isEmpty ? '$total문항을 모두 풀었어요' : '$total문항 가운데 $done문항 풀이, ${firstOpen + 1}번부터'),
      button: FilledButton(
        key: const Key('wb-continue'),
        onPressed: ps.isEmpty
            ? null
            : () => solve(() => SolveScreen.open(context,
                title: w.title, problems: firstOpen <= 0 ? ps : [...ps.sublist(firstOpen), ...ps.sublist(0, firstOpen)])),
        child: Text(!onShelf
            ? '내 교재에 담고 풀기'
            : done == 0
                ? '처음부터 풀기'
                : (unsolved.isEmpty ? '다시 풀기' : '이어서 풀기')),
      ),
      links: [
        if (concepts.isNotEmpty)
          TextButton(
            key: const Key('wb-concepts'),
            style: BookFrame.link,
            onPressed: () {
              final next = readOrder.indexWhere((c) => !app.isConceptRead(c.id));
              read(readOrder[next < 0 ? 0 : next]);
            },
            child: Text(readOrder.every((c) => app.isConceptRead(c.id)) ? '개념 다시 보기' : '개념 읽기'),
          ),
        if (kEndlessEnabled && onShelf)
          TextButton(
            style: BookFrame.link,
            onPressed: () => SolveScreen.endless(context, workbookId: w.id, title: w.title),
            child: const Text('무한 풀기'),
          ),
        if (wrong.isNotEmpty)
          TextButton(
            style: BookFrame.link,
            onPressed: () => SolveScreen.open(context,
                title: '${w.title} · 오답 변형', problems: [for (final p in wrong) app.makeVariant(p)], mode: 'variant'),
            child: Text('틀린 ${wrong.length}문항 변형으로'),
          ),
        TextButton(
          style: BookFrame.link,
          onPressed: ps.isEmpty
              ? null
              : () => solve(() => SolveScreen.open(context,
                  title: '${w.title} · 시험', problems: ps, mode: 'exam', timeLimitMs: Workbook.limitMs(w.totalMinutes, ps.length))),
          child: const Text('시험처럼 풀기'),
        ),
        TextButton(
          key: const Key('wb-answers'),
          style: BookFrame.link,
          onPressed: () => AnswerKeyScreen.open(context, w.id),
          child: const Text('답안표'),
        ),
        TextButton(
          key: const Key('wb-toggle'),
          style: BookFrame.link,
          onPressed: () {
            if (onShelf) {
              app.removeWorkbook(w.id);
            } else {
              app.addWorkbook(w.id);
            }
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(onShelf ? '내 교재에서 뺐어요 · 푼 기록은 그대로 남아요' : '내 교재에 담았어요')));
          },
          child: Text(onShelf ? '내 교재에서 빼기' : '내 교재에 담기'),
        ),
      ],
      tabs: concepts.isEmpty
          ? null
          : TextTabs<String>(
              key: const Key('wb-show'),
              items: const [('all', '전체'), ('concept', '개념만'), ('problem', '문제만')],
              selected: _show,
              onChanged: (v) => setState(() => _show = v),
            ),
      contents: [
        // 단원이 여럿인 교재(FLOW·BRIDGE TYPE 처럼)는 단원별로 묶어서 — 번호는 교재 전체 번호 그대로
        for (final g in groups)
          if ((showConcepts && g.concepts.isNotEmpty) || (showProblems && g.idx.isNotEmpty)) ...[
            if (g.name.isNotEmpty)
              SectionHeader(
                g.name,
                subtitle: [
                  if (g.concepts.isNotEmpty) '개념 ${g.concepts.length}',
                  if (g.idx.isNotEmpty || g.concepts.isEmpty) '${g.idx.length}문항',
                ].join(' · '),
                trailing: g.idx.isEmpty
                    ? null
                    : SectionAction('풀기',
                        key: Key('wb-unit-${g.name}'),
                        onTap: () => solve(() => SolveScreen.open(context,
                            title: '${w.title} · ${g.name}', problems: [for (final i in g.idx) ps[i]]))),
              ),
            if (showConcepts)
              for (final c in g.concepts) _ConceptRow(concept: c, onTap: () => read(c)),
            if (showProblems)
              for (final i in g.idx)
                _ProblemRow(
                  n: i + 1,
                  problem: ps[i],
                  withUnit: usesTableOfContents(ps),
                  onTap: () => solve(() =>
                      SolveScreen.open(context, title: w.title, problems: [...ps.sublist(i), ...ps.sublist(0, i)])),
                ),
            const SizedBox(height: 28),
          ],
      ],
    );
  }
}

/// 목차 한 칸: 이름, 그 안의 문제(자리번호), 그 안의 개념.
class TocGroup {
  final String name;
  final List<int> idx;
  final List<Concept> concepts;
  const TocGroup(this.name, this.idx, this.concepts);
}

/// 교재의 목차 칸들 — 문제는 [byTableOfContents], 개념은 `section` 이 같은 목차 칸에 들어간다.
/// 목차가 비어 있으면 첫 칸에, 어느 칸과도 안 맞으면 맨 앞에 개념만 있는 칸으로 둔다 (책머리 개념).
List<TocGroup> tocGroups(List<Problem> ps, List<Concept> concepts) {
  final base = byTableOfContents(ps);
  if (concepts.isEmpty) return [for (final (name, idx) in base) TocGroup(name, idx, const <Concept>[])];
  final names = [for (final (name, _) in base) name];
  final byName = <String, List<Concept>>{for (final n in names) n: <Concept>[]};
  final lead = <String, List<Concept>>{}; // 문제 칸이 없는 목차 이름 → 개념
  final unnamedOnly = names.length == 1 && names.first.isEmpty; // 목차 없는 교재
  for (final c in concepts) {
    final key = c.section.trim();
    if (!unnamedOnly && key.isNotEmpty && byName.containsKey(key)) {
      byName[key]!.add(c);
    } else if (key.isNotEmpty) {
      lead.putIfAbsent(key, () => <Concept>[]).add(c);
    } else {
      (names.isEmpty ? lead.putIfAbsent('', () => <Concept>[]) : byName[names.first]!).add(c);
    }
  }
  return [
    for (final e in lead.entries) TocGroup(e.key, const <int>[], e.value),
    for (final (name, idx) in base) TocGroup(name, idx, byName[name] ?? const <Concept>[]),
  ];
}

final _dayRe = RegExp(r'DAY\s*(\d+)');

/// 이 교재에 목차가 있나 — 문항에 목차(section)가 적혀 있거나, 유형에 DAY 표시가 있으면.
bool usesTableOfContents(List<Problem> ps) =>
    ps.any((p) => p.section.trim().isNotEmpty || _dayRe.hasMatch(p.topic));

/// 한 문항이 들어갈 목차 이름 (목차가 없는 교재면 단원).
String sectionOf(Problem p, {required bool toc}) {
  if (!toc) return p.unit.trim();
  final s = p.section.trim();
  if (s.isNotEmpty) return s;
  final m = _dayRe.firstMatch(p.topic);
  return m == null ? '수업문항' : '숙제문항 DAY ${m.group(1)}';
}

/// 목록 한 줄에 쓸 이름 — 목차로 묶었으면 단원을 앞에 붙이고, DAY 표시는 (머리글에 있으니) 뗀다.
String tocRowLabel(Problem p, {required bool withUnit}) {
  final topic = p.topic.replaceFirst(RegExp(r'^\s*DAY\s*\d+\s*·\s*'), '').trim();
  final unit = p.unit.trim();
  if (!withUnit) return topic.isEmpty ? unit : topic;
  if (topic.isEmpty) return unit;
  return unit.isEmpty ? topic : '$unit · $topic';
}

/// 교재의 문항을 목차별로 (수업문항 · 숙제문항 DAY 1 …), 목차가 없으면 단원으로.
/// 묶을 거리가 하나뿐이면 묶지 않는다. 값은 [ps] 안의 자리번호.
List<(String, List<int>)> byTableOfContents(List<Problem> ps) {
  final toc = usesTableOfContents(ps);
  final order = <String>[];
  final by = <String, List<int>>{};
  for (var i = 0; i < ps.length; i++) {
    final k = sectionOf(ps[i], toc: toc);
    if (!by.containsKey(k)) {
      order.add(k);
      by[k] = [];
    }
    by[k]!.add(i);
  }
  if (order.length < 2) return [('', [for (var i = 0; i < ps.length; i++) i])];
  return [for (final k in order) (k, by[k]!)];
}

/// 문항 한 줄: 번호, 유형과 문제 앞머리 … 맞음·틀림, 난이도.
class _ProblemRow extends StatelessWidget {
  const _ProblemRow({required this.n, required this.problem, required this.onTap, this.withUnit = false});
  final int n;
  final Problem problem;
  final bool withUnit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = problem;
    final st = AppScope.of(context).stateOf(p.id);
    final right = st.attempts == 0 ? null : st.lastCorrect;
    final stem = MathText.plain(p.stem).replaceAll('\n', ' ').trim();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
      child: Column(children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Row(children: [
            SizedBox(width: 34, child: Text('$n', style: AppText.note)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(tocRowLabel(p, withUnit: withUnit), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.row),
                if (stem.isNotEmpty) Text(stem, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note),
              ]),
            ),
            const SizedBox(width: 16),
            Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
              if (right != null)
                AnswerWord(right, style: AppText.note),
              Text(
                  [
                    if (showsOrigin(context) && p.source != null) '기출',
                    if (p.passageId != null) '지문',
                    '난이도 ${p.difficulty}',
                  ].join(' · '),
                  style: AppText.note),
            ]),
          ]),
        ),
        const Divider(),
      ]),
    );
  }
}

/// 개념 한 줄: 이름과 유형 … 읽음, 종류.
class _ConceptRow extends StatelessWidget {
  const _ConceptRow({required this.concept, required this.onTap});
  final Concept concept;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = concept;
    final read = AppScope.of(context).isConceptRead(c.id);
    return LedgerRow(
      c.title.isEmpty ? '개념' : c.title,
      key: Key('concept-${c.id}'),
      note: c.topic.isEmpty ? null : c.topic,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (read) const Text('읽음', style: AppText.note),
        if (c.lesson3d.isNotEmpty)
          const Padding(padding: EdgeInsets.only(left: 12), child: Text('3D', style: AppText.note)),
        Padding(padding: const EdgeInsets.only(left: 12), child: Text(c.kind, style: AppText.note)),
      ]),
      onTap: onTap,
    );
  }
}
