import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../core/problem.dart';
import '../widgets/common.dart';
import 'solve_screen.dart';
import 'subject_book_screen.dart' show BookFrame;
import 'workbook_screen.dart';

/// 같은 시리즈끼리 묶는다 (시리즈가 없는 교재는 혼자). 처음 나온 순서를 지킨다.
/// 교재 고르기·내 교재가 같은 기준으로 "한 권" 을 센다.
List<List<Workbook>> groupBySeries(Iterable<Workbook> books) {
  final order = <String>[];
  final by = <String, List<Workbook>>{};
  for (final w in books) {
    final k = w.series.trim().isEmpty ? 'id:${w.id}' : 'series:${w.series.trim()}';
    if (!by.containsKey(k)) {
      order.add(k);
      by[k] = [];
    }
    by[k]!.add(w);
  }
  return [for (final k in order) by[k]!];
}

/// 시리즈 안의 회차 고르기 — 내 교재에서 "FLOW TYPE" 을 누르면 1회차·2회차… 가 나온다.
class SeriesScreen extends StatelessWidget {
  const SeriesScreen({super.key, required this.series, this.onlyMine = true});
  final String series;

  /// 내 교재에 담은 회차만 (false 면 그 시리즈 전부).
  final bool onlyMine;

  static Future<void> open(BuildContext context, String series, {bool onlyMine = true}) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => SeriesScreen(series: series, onlyMine: onlyMine)));

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final books = [
      for (final w in app.bank.workbooks)
        if (w.series == series && w.book.isEmpty && (onlyMine ? app.hasWorkbook(w.id) : app.canSee(w))) w,
    ];
    final done = books.fold<int>(0, (n, w) => n + app.workbookProgress(w).$1);
    final total = books.fold<int>(0, (n, w) => n + app.workbookProgress(w).$2);
    final first = books.firstOrNull;
    return BookFrame(
      title: series,
      note: first == null
          ? null
          : [
              '${books.length}회차 · $total문항 가운데 $done문항 풀이',
              [
                stageLabel(first.stage),
                for (final t in [first.level, first.scope, first.publisher])
                  if (t.isNotEmpty) t,
              ].join(' · '),
            ].join('\n'),
      contents: [
        if (books.isEmpty) const EmptyState(title: '이 시리즈에 담은 회차가 없어요'),
        for (final w in books) _RoundRow(workbook: w, series: series),
      ],
    );
  }
}

/// 회차 한 줄: 이름과 설명 … 푼 수, 풀기.
class _RoundRow extends StatelessWidget {
  const _RoundRow({required this.workbook, required this.series});
  final Workbook workbook;
  final String series;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final w = workbook;
    final (done, total) = app.workbookProgress(w);
    final ps = app.bank.problemsOf(w);
    final firstOpen = ps.indexWhere((p) => !app.isSolved(p.id));
    return LedgerRow(
      roundName(w, series),
      key: Key('round-${w.id}'),
      note: w.desc.isEmpty ? null : w.desc,
      value: '$done / $total',
      trailing: TextButton(
        key: Key('round-solve-${w.id}'),
        style: TextButton.styleFrom(
            minimumSize: const Size(64, 48), padding: EdgeInsets.zero, alignment: Alignment.centerRight),
        onPressed: ps.isEmpty
            ? null
            : () => SolveScreen.open(context,
                title: w.title,
                problems: firstOpen <= 0 ? ps : [...ps.sublist(firstOpen), ...ps.sublist(0, firstOpen)]),
        child: Text(done == 0 ? '풀기' : (done == total ? '다시 풀기' : '이어서')),
      ),
      onTap: () => WorkbookScreen.open(context, w.id),
    );
  }
}

/// 시리즈 이름을 뗀 회차 이름 ("FLOW TYPE 1회차" → "1회차").
String roundName(Workbook w, String series) {
  final t = w.title.trim();
  if (series.isNotEmpty && t.startsWith(series)) {
    final rest = t.substring(series.length).trim();
    if (rest.isNotEmpty) return rest;
  }
  return t;
}
