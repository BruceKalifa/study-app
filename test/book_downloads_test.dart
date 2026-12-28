// 가입 뒤 교재가 보이기까지: 이름은 목록을 받자마자 모두 보이고, 파일은 여러 권을 함께, 학생이 연 책부터 받는다.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpOverrides;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/billing.dart';
import 'package:study_app/app/book_downloads.dart';
import 'package:study_app/app/book_shelf.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/core/subject_book.dart';
import 'package:study_app/screens/book_wait.dart';
import 'package:study_app/screens/subject_book_screen.dart';
import 'package:study_app/screens/workbook_store_screen.dart';
import 'package:study_app/services/account_api.dart';

import 'fixtures/fake_billing.dart';
import 'fixtures/sample_book.dart';
import 'fixtures/subject_books.dart';

/// 서버의 outlineOf (server/books.js) 가 보내는 모양.
Map<String, dynamic> _outline(Map<String, dynamic> j) => {
      'id': j['id'],
      'title': j['title'],
      'courses': [
        for (final c in j['courses'] as List)
          {for (final k in ['subjectId', 'subject', 'color', 'group', 'level', 'grades']) k: (c as Map)[k]},
      ],
      'workbooks': [
        for (final w in j['workbooks'] as List)
          {...w as Map, 'problems': (w['problems'] as List).length, 'concepts': (w['concepts'] as List? ?? const []).length},
      ],
    };

class _Rig {
  final server = FakeServer();
  final storage = MemoryStorage();
  late AppState app;
  final gates = <String, Completer<void>>{};

  void book(String id, String subjectId, String subject, {String school = '', bool gate = true}) {
    final j = subjectBookJson(id: id, subjectId: subjectId, subject: subject, school: school);
    server.books[id] = (subjectBooksFile([j]), subjectId, false);
    server.outlines[id] = _outline(j);
    if (gate) gates[id] = Completer<void>();
  }

  Future<void> start() async {
    await server.listen();
    server
      ..all = true
      ..source = 'subscription'
      ..until = kT0 + 30 * kDay
      ..beforeFile = (id) async {
        asked.add(id);
        await gates[id]?.future;
      };
    storage.data['profiles.json'] = jsonEncode({
      'current': 'p1',
      'offline': false,
      'list': [
        {
          'id': 'p1', 'name': '김학생', 'color': 1, 'createdAt': 1,
          'account': {'server': server.url, 'token': 't', 'userId': 'u1', 'loginId': 'stu', 'role': 'student', 'name': '김학생'},
        }
      ],
    });
    app = AppState(
      storage: storage,
      baseBank: ProblemBank(const []),
      enableLive: false,
      autoSyncBooks: false,
      billing: Billing(storage: storage, store: FakeStore(), share: FakeShare(), clock: () => server.now),
    );
    await app.init();
    app.completeOnboarding(name: '김학생', grade: '한양대', courses: const [], workbooks: const []);
  }

  /// 파일을 달라고 한 차례.
  final asked = <String>[];

  BookGroup group(String id) => groupBooks(app.catalog).firstWhere((g) => g.id == id);

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 300 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ok(), isTrue);
  }

  Future<void> stop() async {
    for (final g in gates.values) {
      if (!g.isCompleted) g.complete();
    }
    app.dispose();
    await server.close();
  }
}

void main() {
  setUp(() => HttpOverrides.global = null); // 화면 시험의 틀이 가짜 서버까지 막지 않게

  test('다른 학교 판은 받지 않고, 학교를 바꾸면 보인다', () async {
    final r = _Rig()
      ..book('calc', 'calc', '미분적분학I', gate: false)
      ..book('calc-hyu', 'calc', '미분적분학I', school: '한양대', gate: false)
      ..book('calc-inha', 'calc', '미분적분학I', school: '인하대', gate: false);
    await r.start();
    expect(await r.app.syncBooks(), contains('2권'));
    expect(r.asked.toSet(), {'calc', 'calc-hyu'});
    expect(r.app.arriving, isEmpty, reason: '남은 책이 있다고 하지 않는다');
    expect({for (final g in groupBooks(r.app.catalog)) g.id}, {'calc', 'calc-hyu'});

    r.app.updateLearner((l) => l.setGrades(['인하대']));
    expect({for (final g in groupBooks(r.app.catalog)) g.id}, {'calc', 'calc-inha'});
    await r.app.syncBooks();
    expect(r.asked, contains('calc-inha'));
    await r.stop();
  });

  test('파일이 하나도 오지 않았어도 이름과 문항 수가 모두 보이고, 미리 담을 수 있다', () async {
    final r = _Rig()
      ..book('phys', 'phys', '일반물리학I')
      ..book('calc-hyu', 'calc', '미분적분학I', school: '한양대');
    await r.start();
    final sync = r.app.syncBooks();
    await r.until(() => r.app.waitingWorkbooks.isNotEmpty);

    expect(r.app.bank.workbooks, isEmpty);
    expect({for (final g in groupBooks(r.app.catalog)) g.title}, {'일반물리학I', '미분적분학I 한양대판'});
    final g = r.group('calc-hyu');
    expect(g.edition, '한양대');
    expect(g.problemCount, greaterThan(0));
    expect(r.app.isWaitingBook(g), isTrue);
    expect(r.app.isLockedBook(g), isFalse);
    expect(r.app.recommendedBooks(), hasLength(2));

    r.app.addBook(g);
    expect(r.app.myBooks.single.id, 'calc-hyu');
    expect(r.app.dailyProblems, isEmpty);

    for (final c in r.gates.values) {
      c.complete();
    }
    expect(await sync, contains('2권'));
    expect(r.app.waitingWorkbooks, isEmpty);
    expect(r.app.isWaitingBook(r.group('calc-hyu')), isFalse);
    expect(r.group('calc-hyu').problemCount, g.problemCount); // 미리 보인 개수가 맞았다
    expect(r.app.myBooks.single.id, 'calc-hyu');
    expect(r.app.hasBook(r.group('phys')), isFalse); // 고르지 않은 책은 담기지 않는다
    expect(r.app.dailyProblems, isNotEmpty); // 받기 전에 담은 책으로 오늘의 세트가 만들어진다
    await r.stop();
  });

  test('내 학교 판을 먼저 세 권씩 받고, 연 책은 줄을 서지 않는다', () async {
    final r = _Rig();
    for (var i = 1; i <= 5; i++) {
      r.book('all$i', 's$i', '과목$i');
    }
    r
      ..book('other', 's8', '과목8', school: '연세대')
      ..book('mine', 's9', '과목9', school: '한양대');
    await r.start();
    final sync = r.app.syncBooks();
    await r.until(() => r.asked.length == BookDownloads.lanes);
    expect(r.asked, contains('mine'));
    expect(r.asked, isNot(contains('all5')));

    r.app.hurryBook(r.group('all5'));
    await r.until(() => r.asked.contains('all5'));
    r.gates['all5']!.complete();
    await r.until(() => !r.app.isWaitingBook(r.group('all5')));
    expect(r.app.bookSyncing, isTrue);

    for (final c in r.gates.values) {
      if (!c.isCompleted) c.complete();
    }
    expect(await sync, contains('6권'));
    expect(r.asked.toSet(), hasLength(6));
    expect(r.asked, hasLength(6));
    await r.stop();
  });

  test('이용권이 없으면 자물쇠로 보이다가, 열리면 파일을 받기 전에 바로 담을 수 있다', () async {
    final r = _Rig()..book('phys', 'phys', '일반물리학I');
    await r.start();
    r.server
      ..all = false
      ..until = null
      ..source = 'none'
      ..newCoupon();
    await r.app.syncBooks();
    expect(r.app.waitingWorkbooks, isEmpty);
    expect(r.app.billing.lockedBooks, hasLength(1));

    r.server.useCoupon();
    await r.app.billing.refresh();
    expect(r.app.billing.lockedBooks, isEmpty);
    expect(r.app.isWaitingBook(r.group('phys')), isTrue);
    await r.stop();
  });

  test('한 번 끊긴 책은 다시 받고, 잘못된 파일 하나가 나머지를 막지 않는다', () async {
    ServerBook b(String id) => ServerBook(id: id, title: id);
    final tries = <String, int>{};
    final stored = <String>[];
    final d = BookDownloads(
      retryAfter: Duration.zero,
      urgency: (_) => 0,
      fetch: (b, _) async {
        final n = tries[b.id] = (tries[b.id] ?? 0) + 1;
        if (b.id == 'cut' && n == 1) throw const ApiError('끊김');
        if (b.id == 'shut') throw const ApiError('잠김', 402);
        return [1];
      },
      store: (b, _) async => b.id == 'bad' ? throw const FormatException('x') : stored.add(b.id),
    );
    await expectLater(d.run([b('bad'), b('cut'), b('shut'), b('a'), b('c')]), throwsFormatException);
    expect(stored, unorderedEquals(['cut', 'a', 'c']));
    expect(tries, {'bad': 1, 'cut': 2, 'shut': 1, 'a': 1, 'c': 1});
  });

  test('책으로 묶이지 않은 문제집(인적성 모의고사 등)도 이름이 먼저 보이고, 오면 내 교재에 담긴다', () async {
    final r = _Rig();
    final j = aptBookJson();
    final id = '${j['id']}';
    r.server.books[id] = (aptBookFile(), 'apt', false);
    r.server.outlines[id] = _outline(j);
    r.gates[id] = Completer<void>();
    await r.start();
    final sync = r.app.syncBooks();
    await r.until(() => r.app.waitingWorkbooks.isNotEmpty);
    final w = r.app.waitingWorkbooks.first;
    expect(r.app.waitingBookById(w.id)!.title, w.title);
    r.gates[id]!.complete();
    await sync;
    expect(r.app.myBooks.map((g) => g.id), contains(w.id));
    expect(r.app.bank.workbook(w.id)!.book, isEmpty);
    await r.stop();
  });

  testWidgets('받는 중인 책을 열면 기다리는 화면이 보이고, 다 받으면 그 자리에서 책이 열린다', (t) async {
    t.view.physicalSize = const Size(800, 1600);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final r = _Rig()..book('phys', 'phys', '일반물리학I', gate: false);
    late AppState app;
    await t.runAsync(() async {
      final storage = r.storage;
      app = AppState(storage: storage, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
      await app.init();
      app.completeOnboarding(name: '김학생', grade: '한양대', courses: const [], workbooks: const []);
    });
    app.showServerBooks([
      ServerBook.fromJson({'id': 'phys', 'title': '일반물리학I', 'bookIds': ['phys'], 'bytes': 100, 'outline': [r.server.outlines['phys']]}),
    ]);
    app.bookSyncing = true;
    await t.pumpWidget(AppScope(state: app, child: MaterialApp(theme: AppTheme.light(), home: const WorkbookStoreScreen())));
    await t.pump();
    expect(find.byKey(const Key('books-arriving')), findsOneWidget);
    expect(find.text('일반물리학I'), findsOneWidget);
    expect(find.text('담기'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);

    await t.tap(find.byKey(const Key('book-phys')));
    await t.pumpAndSettle();
    expect(find.byType(BookWait), findsOneWidget);
    expect(find.textContaining('다 받으면 바로 열려요'), findsOneWidget);

    app.bookSyncing = false;
    await t.runAsync(() => app.importBooks(r.server.books['phys']!.$1, sha: 's1'));
    await t.pumpAndSettle();
    expect(find.byType(BookWait), findsNothing);
    expect(find.byType(SubjectBookScreen), findsOneWidget);
    expect(find.byKey(const Key('book-continue')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    app.dispose();
  });
}
