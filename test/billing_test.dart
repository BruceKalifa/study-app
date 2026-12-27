// 구독 권한·교재 잠금·결제 (127.0.0.1 의 가짜 서버, 가짜 스토어).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/billing.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/services/billing_api.dart';
import 'package:study_app/services/store_purchase.dart';
import 'package:study_app/services/text_share.dart';

import 'fixtures/fake_billing.dart';
import 'fixtures/sample_book.dart';

const _math = 'sample-type-01', _apt = 'apt-mock-01', _p1 = 'sample-type-01-cls-1';

List<int> _file(Map<String, dynamic> j) => gzip.encode(utf8.encode(jsonEncode(j)));

class _Rig {
  final FakeServer server = FakeServer();
  final FakeStore store = FakeStore();
  final FakeShare share = FakeShare();
  MemoryStorage storage = MemoryStorage();

  /// 기기 시계 (서버보다 1시간 느리다).
  int clock = kT0 - 3600 * 1000;
  AppState? _app;
  AppState get app => _app!;
  set app(AppState v) => _app = v;
  Billing get b => app.billing;

  Future<void> start({String role = 'student', bool signedIn = true}) async {
    await server.listen();
    server.books[_math] = (_file(sampleBookJson()), 'math', false);
    server.books[_apt] = (aptBookFile(), 'apt', false);
    storage.data['profiles.json'] = jsonEncode({
      'current': 'p1',
      'offline': !signedIn,
      'list': [
        {
          'id': 'p1', 'name': '김학생', 'color': 1, 'createdAt': 1,
          if (signedIn)
            'account': {'server': server.url, 'token': 't', 'userId': 'u1', 'loginId': 'stu', 'role': role, 'name': '김학생'},
        }
      ],
    });
    await open();
  }

  /// 앱을 새로 켠 것처럼 (기기에 남은 것으로).
  Future<void> open() async {
    app = AppState(
      storage: storage,
      baseBank: ProblemBank(const []),
      enableLive: false,
      autoSyncBooks: false,
      billing: Billing(storage: storage, store: store, share: share, clock: () => clock),
    );
    await app.init();
    app.completeOnboarding(name: '김학생', grade: '고2', goal: '수능', courses: const [], workbooks: app.learner.workbooks);
  }

  Future<void> reopen() async {
    await app.saveNow();
    app.dispose();
    await open();
  }

  void pass(int ms) {
    clock += ms;
    server.now += ms;
  }

  Future<void> stop() async {
    _app?.dispose();
    await server.close();
  }
}

void main() {
  late _Rig r;
  setUp(() => r = _Rig());
  tearDown(() => r.stop());

  /// 두 권을 받아 두고, 수학 문제를 풀어 필기·오답·북마크를 남긴다.
  Future<void> studied() async {
    r.server
      ..all = true
      ..source = 'subscription'
      ..until = kT0 + 30 * kDay;
    await r.app.syncBooks();
    expect(r.app.bank.workbook(_math), isNotNull);
    expect(r.app.bank.workbook(_apt), isNotNull);
    final p = r.app.problem(_p1)!;
    await r.app.record(p,
        answer: '1',
        expected: p.answer,
        correct: false,
        timeMs: 1000,
        mode: 'set',
        inkDoc: InkDocument(strokes: [InkStroke(id: 's', tool: InkTool.pen, color: 0xFF000000, width: 2, startedAt: 1, points: const [InkPoint(1, 1, 1, 0), InkPoint(9, 9, 1, 5)])]));
    r.app.toggleBookmark(_p1);
    expect(r.app.wrongNote, hasLength(1));
  }

  /// 어느 길로도 수학 교재의 내용이 나오지 않는다.
  void expectLocked() {
    final app = r.app;
    expect(app.bank.workbook(_math), isNull);
    expect(app.problem(_p1), isNull);
    expect(app.bank.all.where((p) => p.id.startsWith(_math)), isEmpty);
    expect(app.bank.subjects.where((s) => s.id == 'math').expand((s) => [...s.problems, ...s.twins]), isEmpty);
    expect(app.bank.subjects.where((s) => s.id == 'math').expand((s) => s.concepts), isEmpty);
    expect(app.myWorkbooks.where((w) => w.id == _math), isEmpty);
    expect(app.dailyProblems.where((p) => p.subjectId == 'math'), isEmpty);
    expect(app.wrongNote, isEmpty);
    expect(app.bookmarks, isEmpty);
    expect(app.dueCount, 0);
    expect(app.lockedNoteCount, 1);
    expect(app.isLockedProblem(_p1), isTrue);
    expect(app.myLockedBooks.map((b) => b.workbook!.id), contains(_math));
    // 기록은 그대로
    expect(app.attempts, hasLength(1));
    expect(app.learner.workbooks, contains(_math));
  }

  test('권한이 끝나면 받아 둔 교재도 모든 길에서 잠기고, 다시 열리면 필기·기록이 그대로 돌아온다', () async {
    await r.start();
    await studied();
    r.server
      ..all = false
      ..source = 'none'
      ..until = null;
    await r.b.refresh();
    expectLocked();
    expect(r.app.bank.workbook(_apt), isNull);

    // 앱을 껐다 켜도 잠겨 있다
    await r.reopen();
    expectLocked();

    // 다시 구독
    r.server
      ..all = true
      ..source = 'subscription'
      ..until = kT0 + 60 * kDay;
    await r.b.refresh();
    expect(r.app.bank.workbook(_math), isNotNull);
    expect(r.app.wrongNote.single.baseId, _p1);
    expect(r.app.bookmarks.single.baseId, _p1);
    expect(await r.app.loadAttemptInk(r.app.attempts.single.id), isNotNull);
    expect(r.app.billing.lockedBooks, isEmpty);
  });

  test('한 과목 이용권은 그 과목만 연다', () async {
    await r.start();
    await studied();
    r.server
      ..all = false
      ..open = ['apt']
      ..source = 'subscription';
    await r.b.refresh();
    expectLocked();
    expect(r.app.bank.workbook(_apt), isNotNull);
  });

  test('잠긴 교재가 섞여 있어도 나머지는 받는다', () async {
    await r.start();
    r.server
      ..open = ['apt']
      ..source = 'pass'
      ..until = kT0 + 30 * kDay;
    final msg = await r.app.syncBooks();
    expect(msg, contains('1권'));
    expect(r.app.bank.workbook(_apt), isNotNull);
    expect(r.server.log, isNot(contains('GET /api/books/$_math/file')));
    expect(r.b.lockedBooks.single.subjectId, 'math');
  });

  test('과목이 섞인 교재는 그 과목이 모두 열려야 열린다', () async {
    await r.start();
    final mixed = sampleBookJson();
    mixed['courses'] = [...(mixed['courses'] as List), ...(aptBookJson()['courses'] as List)];
    r.server.books[_math] = (_file(mixed), 'math+apt', false);
    r.server
      ..all = true
      ..source = 'subscription';
    await r.app.syncBooks();
    expect(r.app.bank.workbook(_math), isNotNull);
    r.server
      ..all = false
      ..open = ['math'];
    await r.app.syncBooks();
    expect(r.app.bank.workbook(_math), isNull);
    expect(r.app.problem(_p1), isNull);
    r.server.open = ['math', 'apt'];
    await r.b.refresh();
    expect(r.app.bank.workbook(_math), isNotNull);
  });

  test('선생님이 콕 집어 준 교재는 요금제와 상관없이 열리고, 껐다 켜도 열린다', () async {
    await r.start();
    r.server.books[_math] = (_file(sampleBookJson()), 'math', true);
    await r.app.syncBooks();
    expect(r.app.bank.workbook(_math), isNotNull);
    expect(r.app.bank.workbook(_apt), isNull);
    await r.reopen();
    expect(r.app.bank.workbook(_math), isNotNull);
  });

  test('서버가 구독을 모르면(404) 지금처럼 모두 연다', () async {
    r.server.knowsBilling = false;
    await r.start();
    await r.app.syncBooks();
    expect(r.app.bank.workbook(_math), isNotNull);
    expect(r.app.bank.workbook(_apt), isNotNull);
    expect(r.b.visible, isFalse);
    expect(r.b.lockedBooks, isEmpty);
  });

  test('구독을 알던 서버 자리에서 엉뚱한 404 가 와도 잠금이 풀리지 않는다', () async {
    await r.start();
    await studied();
    r.server
      ..all = false
      ..source = 'none'
      ..until = null;
    await r.b.refresh();
    expectLocked();
    // 꺼진 터널: 모든 주소가 404
    await r.server.close();
    final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, Uri.parse(r.app.account!.server).port);
    dead.listen((q) {
      q.response.statusCode = 404;
      q.response.close();
    });
    await r.b.refresh();
    expectLocked();
    await dead.close(force: true);
  });

  test('선생님은 권한을 묻지도 잠그지도 않는다', () async {
    await r.start(role: 'teacher');
    r.server.books[_math] = (_file(sampleBookJson()), 'math', true);
    r.server.books[_apt] = (aptBookFile(), 'apt', true);
    await r.app.syncBooks();
    expect(r.app.bank.workbook(_math), isNotNull);
    expect(r.b.visible, isFalse);
    expect(r.server.log, isNot(contains('GET /api/entitlement')));
  });

  test('로그인 없이 쓰는 사용자는 그대로', () async {
    await r.start(signedIn: false);
    await r.app.importBooks(_file(sampleBookJson()));
    await r.b.refresh();
    await r.b.tick();
    expect(r.app.bank.workbook(_math), isNotNull);
    expect(r.b.visible, isFalse);
    expect(r.server.log, isEmpty);
  });

  test('인터넷이 없으면 offlineUntil 까지만 열린다', () async {
    await r.start();
    await studied();
    r.server.down = true;
    r.pass(2 * kDay);
    await r.reopen();
    expect(r.app.bank.workbook(_math), isNotNull);
    r.pass(2 * kDay);
    await r.reopen();
    expectLocked();
    expect(r.b.lockReason, LockReason.needsOnline);
    // 다시 연결하면 바로 풀린다
    r.server.down = false;
    await r.b.refresh();
    expect(r.app.bank.workbook(_math), isNotNull);
  });

  test('기기 시계를 뒤로 돌려도 기간이 늘지 않는다', () async {
    await r.start();
    await studied();
    r.server.down = true;
    r.pass(2 * kDay);
    await r.reopen();
    expect(r.app.bank.workbook(_math), isNotNull);
    r.clock -= 2 * kDay; // 이틀 전으로
    await r.reopen();
    expectLocked();
    expect(r.b.lockReason, LockReason.needsOnline);
    r.server.down = false;
    await r.b.refresh();
    expect(r.app.bank.workbook(_math), isNotNull);
  });

  test('이용 기간이 끝나는 시각이 지나면 서버에 못 물어도 잠긴다', () async {
    await r.start();
    await studied();
    r.server
      ..until = kT0 + kDay
      ..offlineDays = 30;
    await r.b.refresh();
    r.server.down = true;
    r.pass(kDay + 1000);
    await r.reopen();
    expectLocked();
  });

  test('앱을 켜 둔 채 끝나면 바로 닫지 않고, 돌아올 때 닫는 신호를 준다', () async {
    await r.start();
    await studied();
    r.server
      ..until = kT0 + 5 * 60 * 1000
      ..offlineDays = 30;
    await r.b.refresh();
    r.pass(6 * 60 * 1000);
    await r.b.tick();
    expect(r.app.bank.workbook(_math), isNull);
    expect(r.b.closeSignal.value, 0);
    r.b.onResumed();
    expect(r.b.closeSignal.value, 1);
  });

  test('쿠폰을 쓰면 전 과목이 열리고, 끝나면 잠기면서 한 번만 알린다', () async {
    await r.start();
    r.server.newCoupon(useBy: kT0 + 60 * kDay);
    await r.app.syncBooks();
    expect(r.b.usableCoupon, isNotNull);
    expect(r.b.couponIsNews, isTrue);
    await r.b.markCouponNoticed();
    await r.reopen();
    expect(r.b.couponIsNews, isFalse);
    expect(r.b.freeJustEnded, isFalse);

    final want = r.b.couponEndsAt(r.b.usableCoupon!);
    final e = await r.b.api!.useCoupon();
    expect((e.coupon!.endsAt - want).abs(), lessThan(60 * 1000));
    await r.b.apply(e);
    expect(r.b.allows('math'), isTrue);
    expect(r.b.usableCoupon, isNull);
    await r.app.syncBooks();
    expect(r.app.bank.workbook(_math), isNotNull);

    r.pass(32 * kDay);
    r.server
      ..all = false
      ..until = null
      ..source = 'none'
      ..coupon = {...r.server.coupon!, 'status': 'ended'};
    await r.b.refresh();
    expect(r.app.bank.workbook(_math), isNull);
    expect(r.b.freeJustEnded, isTrue);
    await r.b.markFreeEndNoticed();
    await r.reopen();
    expect(r.b.freeJustEnded, isFalse);
  });

  test('쿠폰 거절: 날이 지난 쿠폰·없는 쿠폰·이미 이용 중', () async {
    await r.start();
    Future<String> code() async {
      try {
        await r.b.api!.useCoupon();
        return '';
      } on BillingError catch (e) {
        return e.code;
      }
    }

    expect(await code(), 'none');
    r.server.newCoupon(useBy: kT0 - 1000);
    await r.b.refresh();
    expect(r.b.usableCoupon, isNull);
    r.server.newCoupon();
    r.server.subscription = {'plan': 'all_monthly', 'status': 'active', 'autoRenew': true, 'endsAt': kT0 + kDay, 'store': 'google'};
    await r.b.refresh();
    expect(r.b.coupon, isNotNull);
    expect(r.b.usableCoupon, isNull);
    expect(await code(), 'already_active');
  });

  group('결제', () {
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 250));
    Future<void> ready() async {
      await r.start();
      await r.b.refresh();
      await r.b.purchases.refreshPlans();
      await settle();
    }

    PlanInfo plan(String id) => r.b.purchases.plan(id)!;

    test('서버가 확인한 뒤에만 스토어에 끝났다고 알린다', () async {
      await ready();
      await r.b.purchases.buy(plan('all_monthly'));
      expect(r.store.bought, ['p.all_monthly']);
      expect(r.store.tag, r.server.accountTag);
      r.server.purchaseBroken = true;
      r.store.pay('p.all_monthly', 'tok1');
      await settle();
      expect(r.store.finished, isEmpty);
      expect(r.b.purchases.hasWaiting, isTrue);
      expect(r.b.purchases.note, contains('다시 결제하지 마세요'));
      expect(r.b.allows('math'), isFalse);

      // 앱을 껐다 켠 뒤 서버가 살아나면 저절로 다시 보낸다
      await r.reopen();
      r.server.purchaseBroken = false;
      r.store.has = [const StorePurchase(kind: StorePurchaseKind.paid, productId: 'p.all_monthly', token: 'tok1', raw: 'tok1')];
      await r.b.refresh();
      await settle();
      expect(r.server.purchases.single['token'], 'tok1');
      expect(r.store.finished, ['tok1']);
      expect(r.b.purchases.hasWaiting, isFalse);
      expect(r.b.allows('math'), isTrue);
    });

    test('스토어가 결제를 다시 주지 않아도 적어 둔 것으로 서버에 다시 보낸다', () async {
      await ready();
      r.server.purchaseBroken = true;
      r.store.pay('p.all_monthly', 'tok2');
      await settle();
      await r.reopen();
      r.server.purchaseBroken = false;
      r.store.up = false;
      await r.b.refresh();
      await settle();
      expect(r.b.allows('math'), isTrue);
      expect(r.b.purchases.hasWaiting, isFalse);
    });

    test('서버가 거절한 결제는 끝내지 않는다 (구글이 저절로 환불한다)', () async {
      await ready();
      r.server.purchaseReject = 'other_account';
      r.store.pay('p.all_monthly', 'tok3');
      await settle();
      expect(r.store.finished, isEmpty);
      expect(r.b.allows('math'), isFalse);
      expect(r.b.purchases.noteBad, isTrue);
    });

    test('대기 중인 결제로는 아무것도 열지 않는다', () async {
      await ready();
      r.store.pay('p.all_monthly', 'tok4', kind: StorePurchaseKind.pending);
      await settle();
      expect(r.server.purchases, isEmpty);
      expect(r.store.finished, isEmpty);
    });

    test('서버가 아직 결제 대기라고 하면 버리지 않고 다음에 다시 보낸다', () async {
      await ready();
      r.server.purchaseReject = 'pending';
      r.store.pay('p.all_monthly', 'tokp');
      await settle();
      expect(r.b.purchases.hasWaiting, isTrue);
      expect(r.store.finished, isEmpty);
      expect(r.b.purchases.note, contains('기다리고 있어요'));
      expect(r.b.purchases.noteBad, isFalse, reason: '잘못된 결제가 아니라 기다리는 중이다');
      r.server.purchaseReject = null;
      await r.b.refresh();
      await settle();
      expect(r.b.allows('math'), isTrue);
    });

    test('다른 솔빗 계정의 결제는 이 계정으로 보내지 않는다', () async {
      await ready();
      r.store.pay('p.all_monthly', 'tok5', tag: 'someone-else');
      await settle();
      expect(r.server.purchases, isEmpty);
      expect(r.b.purchases.note, contains('다른 솔빗 계정'));
    });

    test('한 학기권은 다시 살 수 있게 비운다, 한 과목은 고른 과목을 함께 보낸다', () async {
      await ready();
      r.store.pay('p.all_semester', 'sem');
      await settle();
      expect(r.store.consumed, ['sem']);
      r.server.subscription = null;
      await r.b.refresh();
      await r.b.purchases.buy(plan('single_monthly'), subjectId: 'apt');
      r.store.pay('p.single_monthly', 'one');
      await settle();
      expect(r.server.purchases.last['subjectId'], 'apt');
      expect(r.store.consumed, ['sem']);
      expect(r.b.allows('apt'), isTrue);
      expect(r.b.allows('math'), isFalse);
    });

    test('요금제를 바꿀 때는 쓰던 구독을 넘기고, 못 찾으면 사지 않는다', () async {
      await ready();
      r.server.subscription = {'plan': 'single_monthly', 'status': 'active', 'autoRenew': true, 'endsAt': kT0 + 9 * kDay, 'store': 'google', 'subjectId': 'apt'};
      await r.b.refresh();
      await r.b.purchases.buy(plan('all_monthly'));
      expect(r.store.bought, isEmpty);
      expect(r.b.purchases.note, contains('스토어 계정'));
      r.store.has = [const StorePurchase(kind: StorePurchaseKind.paid, productId: 'p.single_monthly', token: 'old', unfinished: false, raw: 'old')];
      await r.b.purchases.buy(plan('all_monthly'));
      expect(r.store.replace!.old.token, 'old');
      expect(r.store.replace!.immediate, isTrue);
    });

    test('구매 복원', () async {
      await ready();
      await r.b.purchases.restore();
      expect(r.b.purchases.note, '복원할 구매가 없어요');
      r.store.has = [const StorePurchase(kind: StorePurchaseKind.paid, productId: 'p.all_monthly', token: 'mine', unfinished: false, raw: 'mine')];
      await r.b.purchases.restore();
      expect(r.b.purchases.note, '구매를 복원했어요');
      expect(r.b.allows('math'), isTrue);
    });

    test('스토어가 없는 기기에서도 멀쩡하고 가격은 비어 있다', () async {
      r.store.up = false;
      await ready();
      expect(r.b.purchases.products, isEmpty);
      await r.b.purchases.buy(plan('all_monthly'));
      expect(r.store.bought, isEmpty);
      await r.b.purchases.restore();
      expect(r.b.purchases.note, contains('스토어를 쓸 수 없어요'));
    });
  });

  test('초대 코드 읽기: 코드·앱 주소·웹 링크, 그 밖은 거절', () {
    expect(inviteCodeOf('AB12-cd'), 'AB12-cd');
    expect(inviteCodeOf('solvit://invite/AB12CD'), 'AB12CD');
    expect(inviteCodeOf('솔빗 초대장\nhttps://a.example/i/AB12CD 열어 봐'), 'AB12CD');
    expect(inviteCodeOf('안녕'), isNull);
    expect(inviteCodeOf('solvit://invite/../x'), isNull);
  });

  test('달력으로 개월 더하기 (한국 시간, 말일 맞춤)', () {
    int k(int y, int m, int d, [int h = 0]) => DateTime.utc(y, m, d, h).subtract(kKoreaOffset).millisecondsSinceEpoch;
    expect(addMonthsKorea(k(2027, 1, 31, 5), 1), k(2027, 2, 28, 5));
    expect(addMonthsKorea(k(2027, 12, 15), 1), k(2028, 1, 15));
    expect(addMonthsKorea(k(2027, 3, 1, 2), 4), k(2027, 7, 1, 2));
  });
}
