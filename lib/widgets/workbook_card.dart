import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../screens/open_book.dart';
import 'common.dart';

/// 난이도·단계는 색으로 나누지 않는다. 모두 같은 옅은 글자다.
Color workbookLevelColor(String level) => AppColors.inkMuted;
Color stageColor(String stage) => AppColors.inkMuted;

/// 교재 한 줄: 이름(과 구성) … 푼 문항 / 전체 문항. [WorkbookCard] 와 시리즈 묶음 줄이 같이 쓴다.
class BookProgressRow extends StatelessWidget {
  const BookProgressRow({super.key, required this.title, this.tag, this.note = '', required this.done, required this.total, required this.onTap});
  final String title;
  final Widget? tag;
  final String note;
  final int done, total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => LedgerRow(
        title,
        tag: tag,
        note: note.isEmpty ? null : note,
        value: total == 0 ? null : '$done / $total',
        onTap: onTap,
      );
}

/// 문제집 하나.
class WorkbookCard extends StatelessWidget {
  const WorkbookCard({super.key, required this.workbook, this.brief = false});
  final Workbook workbook;

  /// 이름과 진도만 (홈).
  final bool brief;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final (done, total) = app.workbookProgress(workbook);
    return BookProgressRow(
      key: Key('wbcard-${workbook.id}'),
      title: workbook.title,
      note: brief
          ? ''
          : [
              if (workbook.series.isNotEmpty) workbook.series,
              if (workbook.stage.isNotEmpty) stageLabel(workbook.stage),
              if (workbook.desc.isNotEmpty) workbook.desc,
            ].join(' · '),
      done: done,
      total: total,
      onTap: () => openWorkbook(context, workbook),
    );
  }
}
