import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/subject_book.dart';
import '../screens/open_book.dart';
import 'common.dart';
import 'workbook_card.dart';

const TextStyle kBookNote = AppText.note;

/// 본문 여백. 아주 넓은 창에서는 줄이 끝없이 길어지지 않게 오른쪽을 비운다. [width] 는 본문 칸의 너비.
EdgeInsets bookPagePadding(BuildContext context, double width) {
  final l = AppLayout.of(context);
  return EdgeInsets.fromLTRB(l.gutter, l.top, math.max(l.gutter, width - l.gutter - 1400), 48);
}

/// "개념 12장 · 문제 181문항"
String bookMeta(BookGroup g) => [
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

/// 줄 끝의 담기 / 담김.
class ShelfButton extends StatelessWidget {
  const ShelfButton({super.key, required this.on, required this.onPressed, this.label});
  final bool on;
  final VoidCallback onPressed;

  /// 비우면 담기 / 담김.
  final String? label;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
            minimumSize: const Size(56, 44),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.only(left: 12),
            alignment: Alignment.centerRight,
            foregroundColor: on ? AppColors.inkMuted : AppColors.ink),
        child: Text(label ?? (on ? '담김' : '담기')),
      );
}

/// 교재 목록의 한 줄: 이름, 구성, 진도, 담기.
class BookRow extends StatelessWidget {
  const BookRow({
    super.key,
    required this.group,
    this.index,
    this.quiet = false,
    this.current = false,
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

  /// 지금 풀고 있는 책 (한 화면에 하나).
  final bool current;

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
    final (done, _) = app.bookProgress(g);
    final toggle = onToggle ?? () => toggleBook(context, g);
    final meta = [bookMeta(g), if (done > 0) '$done문항 풀이'].where((s) => s.isNotEmpty).join(' · ');
    final note = meta.isEmpty ? null : meta;
    final lead = index == null ? null : '$index';
    final Widget? trailing = locked
        ? const Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.inkMuted, semanticLabel: '잠긴 교재')
        : canToggle
            ? ShelfButton(key: Key('book-add-${g.id}'), on: has, onPressed: toggle)
            : null;
    final tap = canOpen || locked ? () => openBook(context, g) : toggle;
    return LedgerRow(g.name,
        key: Key('book-${g.id}'),
        tag: EditionBox.of(g),
        lead: lead,
        note: note,
        trailing: trailing,
        accent: current && !locked,
        quiet: quiet || locked,
        onTap: tap);
  }
}

/// 목록 묶음의 머리.
class QuietHead extends StatelessWidget {
  const QuietHead(this.title, {super.key, this.note = '', this.action});
  final String title, note;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SectionHeader(title, subtitle: note.isEmpty ? null : note, trailing: action);
}

/// 진도: "28 / 88 문항 풀이" 와 가는 줄.
class MarkedProgress extends StatelessWidget {
  const MarkedProgress({super.key, required this.done, required this.total, this.unit = '문항 풀이'});
  final int done, total;
  final String unit;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('$done / $total $unit', style: AppText.note),
        const SizedBox(height: 8),
        AccuracyBar(value: total == 0 ? 0 : done / total),
      ]);
}

/// 내 교재·홈의 책 한 줄: 이름 … 푼 문항 / 전체 문항.
class BookCard extends StatelessWidget {
  const BookCard({super.key, required this.group, this.brief = false});
  final BookGroup group;

  /// 이름과 진도만 (홈).
  final bool brief;

  @override
  Widget build(BuildContext context) {
    if (!group.isBook) return WorkbookCard(workbook: group.first, brief: brief);
    final app = AppScope.of(context);
    final (done, total) = app.bookProgress(group);
    return BookProgressRow(
      key: Key('bookcard-${group.id}'),
      title: group.name,
      tag: EditionBox.of(group),
      note: app.isWaitingBook(group) ? '받는 중' : (brief ? '' : bookMeta(group)),
      done: done,
      total: total,
      onTap: () => openBook(context, group),
    );
  }
}
