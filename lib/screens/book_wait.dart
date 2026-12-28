import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/book_shelf.dart';
import '../app/theme.dart';
import '../core/subject_book.dart';
import '../widgets/book_rows.dart';
import '../widgets/common.dart';

/// 아직 받는 중인 책을 연 화면. 다 받으면 이 화면을 띄운 쪽이 저절로 책으로 바뀐다.
class BookWait extends StatelessWidget {
  const BookWait({super.key, required this.bookId});

  /// 과목 책 id 또는 문제집 id.
  final String bookId;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final g = app.waitingBookById(bookId);
    if (g == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('교재를 찾을 수 없어요')));
    final from = app.serverBookOf(g.first.id)!;
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(40),
          child: SizedBox(
            width: 320,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TaggedName(Text(g.name, style: AppText.row), tag: EditionBox.of(g)),
              const SizedBox(height: 4),
              Text(bookMeta(g), style: AppText.note),
              const SizedBox(height: 24),
              if (app.bookSyncing)
                ListenableBuilder(
                  listenable: app.bookDownloads,
                  builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    AccuracyBar(value: app.bookDownloads.progressOf(from)),
                    const SizedBox(height: 12),
                    const Text('교재를 받고 있어요. 다 받으면 바로 열려요', style: AppText.note),
                  ]),
                )
              else ...[
                Text(app.bookSyncMessage.isEmpty ? '아직 받지 않은 교재예요' : app.bookSyncMessage, style: AppText.note),
                const SizedBox(height: 12),
                FilledButton(
                    key: const Key('book-retry'), onPressed: () => app.hurryBook(g), child: const Text('다시 받기')),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// 교재를 받는 중이라는 한 줄 (교재 찾기). 다 받았으면 자리도 없다.
class BooksArriving extends StatelessWidget {
  const BooksArriving({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final left = groupBooks(app.arriving).length;
    if (left == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: app.bookSyncing
          ? Text('교재를 받고 있어요. $left권 남았고, 먼저 열어 보는 책부터 받아요', key: const Key('books-arriving'), style: AppText.note)
          : Row(children: [
              Expanded(child: Text('아직 받지 못한 교재가 $left권 있어요', style: AppText.note)),
              TextButton(onPressed: app.syncBooks, child: const Text('다시 받기')),
            ]),
    );
  }
}
