import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../core/subject_book.dart';
import '../widgets/answer_panel.dart' show expectedDisplay;
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import '../widgets/problem_brief.dart';
import '../widgets/solution_pages.dart';
import 'solve_screen.dart';
import '../widgets/page_turn.dart';

/// 2권 — 문항 번호 순으로 넘겨 보는 해설. 문제는 왼쪽, 해설은 오른쪽(좁은 화면은 위아래)이고 글자 크기가 같다.
/// 긴 해설은 옆으로 밀어 다음 쪽을 보고, 마지막 쪽에서 더 밀면 다음 문항이다.
/// 아직 안 푼 문항은 해설을 바로 보여 주지 않고 한 번 물어본다.
class SolutionScreen extends StatefulWidget {
  const SolutionScreen({super.key, required this.book, required this.section, required this.index});
  final SubjectBook book;
  final BookSection section;
  final int index;

  static Future<void> open(BuildContext context,
          {required SubjectBook book, required BookSection section, required int index}) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => SolutionScreen(book: book, section: section, index: index)));

  @override
  State<SolutionScreen> createState() => _SolutionScreenState();
}

class _SolutionScreenState extends State<SolutionScreen> {
  /// 책 순서대로, 해설이 있는 문항만: (묶음, 번호, 문항).
  late final List<(BookSection, String, Problem)> _all = [
    for (final s in widget.book.sections)
      for (final (i, p) in s.problems.indexed)
        if (p.hasSolution) (s, s.numbers[i], p)
  ];
  late int _at = _all.indexWhere((e) => e.$3.id == widget.section.problems[widget.index].id).clamp(0, _all.length - 1);

  /// 지금 문항에서 보고 있는 해설 쪽 (0부터).
  int _page = 0;

  /// 지나온 문항에서 보던 (쪽, 쪽 수) — 잘못 넘겼다 돌아오면 보던 쪽이 나오게.
  final Map<int, (int, int)> _left = {};

  /// 안 풀었지만 보겠다고 한 문항.
  final Set<String> _agreed = {};

  // 지금 화면 크기에서 나눈 쪽들
  Size _size = Size.zero;
  final Map<int, _Spread> _spreads = {};

  void _go(int at, [int page = 0]) => setState(() {
        if (at > _at) _left[_at] = (_page, _spread(_at).count);
        _left.removeWhere((i, _) => i >= at);
        _at = at;
        _page = page;
        _spreads.removeWhere((i, _) => (i - at).abs() > 1);
      });

  static int _rescale(int page, int from, int to) => from <= 0 ? 0 : (page * to / from).floor().clamp(0, to - 1);

  /// 그쪽 장: (문항, 쪽). 해설 쪽을 먼저 넘기고, 끝이면 옆 문항으로.
  (int, int)? _target(int dir) {
    if (dir > 0) {
      if (_page + 1 < _spread(_at).count) return (_at, _page + 1);
      return _at + 1 < _all.length ? (_at + 1, 0) : null;
    }
    if (_page > 0) return (_at, _page - 1);
    if (_at == 0) return null;
    final (page, count) = _left[_at - 1] ?? (0, 1);
    return (_at - 1, _rescale(page, count, _spread(_at - 1).count));
  }

  bool _asks(Problem p) {
    final app = AppScope.read(context);
    return !app.isTeacher && !app.isSolved(p.id) && !_agreed.contains(p.id);
  }

  Widget _problem(Problem p, ReadScale s) => ProblemBrief(problem: p, showAnswer: false, bare: true, fontSize: s.problemFont);

  static const double _top = 8, _bottom = 20, _between = 28;

  /// [i] 번째 문항을 지금 화면에 놓는 법. 크기가 바뀌거나 물음에 답하면 새로 정한다.
  _Spread _spread(int i) => _spreads[i] ??= () {
        final p = _all[i].$3;
        final scale = ReadScale.of(MediaQuery.sizeOf(context), _size.width, p);
        if (_asks(p)) return _Spread(scale, null);
        final height = _size.height - _top - _bottom - SolutionHeader.heightOf(context);
        final lead =
            scale.side ? 0.0 : measureHeights(context, [_problem(p, scale)], scale.left).first + _between;
        return _Spread(
          scale,
          SolutionPlan.of(context, p,
              fontSize: scale.solutionFont,
              column: scale.column,
              columns: scale.columns,
              height: height,
              first: height - lead, onReady: () {
            if (mounted) setState(() => _spreads.remove(i));
          }),
        );
      }();

  @override
  Widget build(BuildContext context) {
    AppScope.of(context); // 풀고 돌아오면 물음을 거둔다
    final (section, number, _) = _all[_at];
    final l = AppLayout.of(context);
    final prev = TextButton(
      key: const Key('solution-prev'),
      style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
      onPressed: _at > 0 ? () => _go(_at - 1) : null,
      child: const Text('이전'),
    );
    final next = TextButton(
      key: const Key('solution-next'),
      style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
      onPressed: _at < _all.length - 1 ? () => _go(_at + 1) : null,
      child: const Text('다음'),
    );
    final count = Text('${_at + 1} / ${_all.length}', style: AppText.note);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: l.short ? 48 : null,
        title: Text('${section.fullTitle}  $number번', maxLines: 1, overflow: TextOverflow.ellipsis),
        // 가로로 든 폰: 아래 줄을 없애고 위로 올려 글 자리를 넓힌다
        actions: l.short ? [prev, count, next, const SizedBox(width: 12)] : null,
      ),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              final was = _spreads[_at]?.count ?? 1;
              if (box.biggest != _size) {
                _size = box.biggest;
                _spreads.clear();
              }
              _spreads.removeWhere((i, s) => (s.plan == null) != _asks(_all[i].$3));
              final now = _spread(_at).count;
              if (now != was) _page = _rescale(_page, was, now);
              // ── 넘기기: 지금 장 · 넘길 수 있나 · 그쪽 장 · 넘기기 ──
              return PageTurner(
                pageKey: (_at, _page),
                canTurn: (dir) => _target(dir) != null,
                peek: (context, dir) {
                  final to = _target(dir);
                  return to == null ? null : _sheet(to.$1, to.$2);
                },
                onTurn: (dir) {
                  final to = _target(dir);
                  if (to == null) return;
                  to.$1 == _at ? setState(() => _page = to.$2) : _go(to.$1, to.$2);
                },
                child: _sheet(_at, _page),
              );
            }),
          ),
          if (!l.short) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [prev, count, next]),
            ),
          ],
        ]),
      ),
    );
  }

  /// 한 장: 문제와 해설 [page] 쪽. 나란히 놓으면 문제는 어느 쪽에서나 왼쪽에, 위아래면 첫 쪽에만.
  Widget _sheet(int i, int page) {
    final p = _all[i].$3;
    final s = _spread(i), scale = s.scale, plan = s.plan;
    final solution = plan == null
        ? _question(_all[i].$1, p)
        : Column(key: const Key('solution-body'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SolutionHeader(
              page: page,
              count: plan.count,
              trailing: p.answer.isEmpty
                  ? null
                  : MathText('정답 ${expectedDisplay(p)}', maxLines: 1, textAlign: TextAlign.end, style: AppText.section),
            ),
            SolutionPageBody(p, plan.pages[page], fontSize: scale.solutionFont, gap: scale.gap),
          ]);
    final key = ValueKey((p.id, page, plan == null));
    if (!scale.side) {
      return SingleChildScrollView(
        key: key,
        padding: EdgeInsets.fromLTRB(scale.gutter, _top, scale.gutter, _bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (page == 0) ...[_problem(p, scale), const SizedBox(height: _between)],
          solution,
        ]),
      );
    }
    return Row(key: key, crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: scale.gutter + scale.left + scale.gap / 2,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(scale.gutter, _top + 10, scale.gap / 2, _bottom),
          child: _problem(p, scale),
        ),
      ),
      Expanded(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(scale.gap / 2, _top, scale.gutter, _bottom),
          child: solution,
        ),
      ),
    ]);
  }

  Widget _question(BookSection section, Problem p) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader('해설'),
        const SizedBox(height: 14),
        const Text('아직 안 푼 문항이에요. 해설을 먼저 볼까요?', style: AppText.row),
        const SizedBox(height: 16),
        Wrap(spacing: 12, runSpacing: 8, children: [
          FilledButton(
            key: const Key('solution-solve-first'),
            onPressed: () => SolveScreen.open(context, title: section.fullTitle, problems: [p]),
            child: const Text('먼저 풀어 볼게요'),
          ),
          TextButton(
            key: const Key('solution-show'),
            style: TextButton.styleFrom(minimumSize: const Size(64, 52)),
            onPressed: () => setState(() => _agreed.add(p.id)),
            child: const Text('해설 보기'),
          ),
        ]),
      ]);
}

/// 한 문항을 놓는 법: 크기와, 나눈 해설 쪽 (아직 물어보는 문항이면 null).
class _Spread {
  const _Spread(this.scale, this.plan);
  final ReadScale scale;
  final SolutionPlan? plan;
  int get count => plan?.count ?? 1;
}
