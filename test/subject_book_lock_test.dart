// 과목 책과 구독 잠금: 목록·코스에는 자물쇠로 보이고, 여는 길(openBook)에서 구독 안내로 간다.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/billing.dart';
import 'package:study_app/app/book_shelf.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/screens/course_screen.dart';
import 'package:study_app/screens/subject_book_screen.dart';
import 'package:study_app/screens/subscription_screen.dart';
import 'package:study_app/screens/workbook_store_screen.dart';

import 'package:study_app/services/account_api.dart';
import 'fixtures/fake_billing.dart';
import 'fixtures/subject_books.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('한 과목 이용자: 열린 책은 열리고, 받아 둔 책·안 받은 책은 잠긴 줄로 보인다', (t) async {
    t.view.physicalSize = const Size(2960, 1848);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final server = FakeServer();
    final storage = MemoryStorage();
    storage.data['profiles.json'] = jsonEncode({
      'current': 'p1',
      'offline': false,
      'list': [
        {
          'id': 'p1', 'name': '김학생', 'color': 0xFF2F6BFF, 'createdAt': 1,
          'account': {'server': 'http://127.0.0.1:1', 'token': 't', 'userId': 'u1', 'loginId': 'stu', 'role': 'student', 'name': '김학생'},
        }
      ],
    });
    late AppState app;
    await t.runAsync(() async {
      app = AppState(
        storage: storage,
        baseBank: ProblemBank(const []),
        enableLive: false,
        autoSyncBooks: false,
        billing: Billing(
            storage: storage, store: FakeStore(), share: FakeShare(), api: (_) => DirectApi(server), clock: () => server.now),
      );
      await app.init();
      app.completeOnboarding(name: '김학생', grade: '한양대', courses: const [], workbooks: const []);
      await app.importBooks(subjectBooksFile([
        subjectBookJson(id: 'calc-hyu', subjectId: 'calc', subject: '미분적분학I', school: '한양대'),
        subjectBookJson(id: 'phys-hyu', subjectId: 'phys', subject: '일반물리학I', school: '한양대'),
      ]));
      server
        ..all = false
        ..source = 'subscription'
        ..until = server.now + 30 * 86400000
        ..open = ['calc'];
      await app.billing.refresh();
      await app.billing.noteServerBooks([
        ServerBook.fromJson({'id': 'chem', 'title': '일반화학I 한양대판', 'locked': true, 'subjects': [{'id': 'chem', 'name': '일반화학I'}]}),
      ], {'calc-hyu', 'phys-hyu'});
    });
    addTearDown(() => app.dispose());
    Future<void> show(Widget home) async {
      await t.pumpWidget(AppScope(state: app, child: MaterialApp(key: UniqueKey(), theme: AppTheme.light(), home: home)));
      await t.pumpAndSettle();
    }

    expect([for (final g in app.courses.single.books) (g.title, app.isLockedBook(g))],
        [('미분적분학I 한양대판', false), ('일반물리학I 한양대판', true), ('일반화학I 한양대판', true)]);
    expect(app.myLockedBooks.length, 1, reason: '잠긴 과목 책도 한 권으로 센다');

    await show(const CourseScreen(school: '한양대'));
    expect(find.byIcon(Icons.lock_outline_rounded), findsNWidgets(2));
    await t.tap(find.byKey(const Key('book-phys-hyu')));
    await t.pumpAndSettle();
    expect(find.byType(SubscriptionScreen), findsOneWidget);
    expect(find.byType(SubjectBookScreen), findsNothing);

    await show(const WorkbookStoreScreen());
    expect(find.byKey(const Key('book-calc-hyu')), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline_rounded), findsNWidgets(2));
    await t.tap(find.byKey(const Key('book-locked:일반화학I 한양대판')));
    await t.pumpAndSettle();
    expect(find.byType(SubscriptionScreen), findsOneWidget);
  });
}
