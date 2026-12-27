import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/theme.dart';
import '../core/subject_book.dart';
import '../screens/open_book.dart';
import 'workbook_card.dart';

const TextStyle kBookNote =
    TextStyle(fontSize: 13, height: 1.45, fontWeight: FontWeight.w500, color: AppColors.inkMuted, fontFeatures: AppColors.tabular);

/// "한양대판 · 개념 12장 · 문제 181문항"
String bookMeta(BookGroup g) => [
      for (final s in g.schools)
        if (!g.title.contains(s)) '$s판',
      if (g.isSeries) '${g.workbooks.length}회차',
      if (g.conceptCount > 0) '개념 ${g.conceptCount}장',
      if (g.problemCount > 0) '문제 ${g.problemCount}문항',
    ].join(' · ');

/// 교재 한 권을 담거나 뺀다 (안내 글까지).
void toggleBook(BuildContext context, BookGroup g) {
  final app = AppScope.read(context);
  final had = app.hasBook(g);
  had ? app.removeBook(g) : app.addBook(g);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: const Duration(seconds: 2),
      content: Text(had ? '「${g.title}」을(를) 내 교재에서 뺐어요. 푼 기록은 그대로 있어요' : '「${g.title}」을(를) 내 교재에 담았어요'),
    ));
}

/// 교재 목록의 한 줄: 이름, 구성, 진도, 담기. 카드 없이 가는 선으로만 나눈다.
class BookRow extends StatelessWidget {
  const BookRow({
    super.key,
    required this.group,
    this.index,
    this.quiet = false,
    this.selected,
    this.onToggle,
    this.canToggle = true,
    this.canOpen = true,
  });
  final BookGroup group;

  /// 코스에서 몇 번째인지 (1부터).
  final int? index;

  /// 같은 과목의 다른 판처럼, 한 단계 옅게 보일 줄.
  final bool quiet;

  /// 비우면 내 교재에 담겼는지를 쓴다 (가입할 때 고르는 화면은 아직 담기 전이라 따로 준다).
  final bool? selected;
  final VoidCallback? onToggle;
  final bool canToggle;

  /// false 면 누를 때 열지 않고 담는다 (가입할 때).
  final bool canOpen;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final g = group;
    final locked = app.isLockedBook(g);
    final has = selected ?? app.hasBook(g);
    final (done, total) = app.bookProgress(g);
    final toggle = onToggle ?? () => toggleBook(context, g);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: Key('book-${g.id}'),
        onTap: canOpen || locked ? () => openBook(context, g) : toggle,
        child: Container(
          constraints: const BoxConstraints(minHeight: 72),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            if (index != null)
              SizedBox(
                width: 40,
                child: Text('$index',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.inkMuted, fontFeatures: AppColors.tabular)),
              ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(g.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 16.5,
                        height: 1.3,
                        letterSpacing: -0.3,
                        fontWeight: quiet ? FontWeight.w500 : FontWeight.w700,
                        color: quiet || locked ? AppColors.inkSoft : AppColors.ink)),
                const SizedBox(height: 2),
                Text([bookMeta(g), if (done > 0) '$done문항 풀이'].where((s) => s.isNotEmpty).join(' · '), style: kBookNote),
              ]),
            ),
            const SizedBox(width: 12),
            if (locked)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Icon(Icons.lock_outline_rounded, size: 19, color: AppColors.inkMuted, semanticLabel: '잠긴 교재'),
              )
            else if (canToggle)
              TextButton(
                key: Key('book-add-${g.id}'),
                onPressed: toggle,
                style: TextButton.styleFrom(
                    minimumSize: const Size(72, 48), foregroundColor: has ? AppColors.inkMuted : AppColors.accent),
                child: Text(has ? '담김' : '담기'),
              )
            else
              const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
          ]),
        ),
      ),
    );
  }
}

/// 작은 제목 하나와 오른쪽 글 — 목록 묶음의 머리.
class QuietHead extends StatelessWidget {
  const QuietHead(this.title, {super.key, this.note = '', this.action});
  final String title, note;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 48),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.ink))),
        child: Row(children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
          const SizedBox(width: 12),
          Expanded(child: Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: kBookNote)),
          if (action != null) action!,
        ]),
      );
}

/// 형광펜 진도 — 한 화면에 하나.
class MarkedProgress extends StatelessWidget {
  const MarkedProgress({super.key, required this.done, required this.total, this.unit = '문항 풀이'});
  final int done, total;
  final String unit;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text.rich(
          TextSpan(children: [
            TextSpan(text: '$done', style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: -1.2)),
            TextSpan(
                text: ' / $total $unit',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.inkMuted)),
          ]),
          style: const TextStyle(height: 1.1, fontFeatures: AppColors.tabular),
        ),
        const SizedBox(height: 10),
        Container(
          height: 8,
          color: AppColors.paperDeep,
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: total == 0 ? 0 : (done / total).clamp(0.0, 1.0),
            heightFactor: 1,
            child: const ColoredBox(color: AppColors.highlight),
          ),
        ),
      ]);
}

/// 내 교재·홈의 책 표지 한 칸. 과목 책은 한 권으로, 나머지는 예전 칸 그대로.
class BookCard extends StatelessWidget {
  const BookCard({super.key, required this.group});
  final BookGroup group;

  @override
  Widget build(BuildContext context) {
    if (!group.isBook) return WorkbookCard(workbook: group.first);
    final app = AppScope.of(context);
    final s = app.bank.subject(group.course);
    final (done, total) = app.bookProgress(group);
    return KeyedSubtree(
      key: Key('bookcard-${group.id}'),
      child: BookCover(
        color: Color(s?.color ?? 0xFF5B6475),
        stage: '',
        meta: s?.name ?? '',
        title: group.title,
        subtitle: bookMeta(group),
        done: done,
        total: total,
        onTap: () => openBook(context, group),
      ),
    );
  }
}
