// 구독·초대·잠금 화면 (HTTP 없이 가짜 서버). SHOTS=<폴더> 를 주면 그림도 남긴다:
//   flutter test --dart-define=SHOTS=<폴더> test/billing_screens_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/billing.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/main.dart';
import 'package:study_app/screens/history_screen.dart';
import 'package:study_app/screens/invite_screen.dart';
import 'package:study_app/screens/subscription_screen.dart';
import 'package:study_app/screens/welcome_screen.dart';
import 'package:study_app/screens/workbook_screen.dart';

import 'fixtures/fake_billing.dart';
import 'fixtures/sample_book.dart';

const _shots = String.fromEnvironment('SHOTS');
const _tablet = Size(1480, 924), _phone = Size(360, 740);
const _math = 'sample-type-01', _p1 = 'sample-type-01-cls-1';
final _boundary = GlobalKey();

class _Rig {
  final server = FakeServer();
  final store = FakeStore();
  final share = FakeShare();
  final storage = MemoryStorage();
  late AppState app;

  Future<void> start(WidgetTester t, {String role = 'student', bool signedIn = true, bool welcome = false, bool refresh = true}) async {
    storage.data['profiles.json'] = jsonEncode({
      'current': 'p1',
      'offline': !signedIn && !welcome,
      'list': [
        {
          'id': 'p1', 'name': '김학생', 'color': 0xFF2F6BFF, 'createdAt': 1,
          if (signedIn)
            'account': {'server': 'http://127.0.0.1:1', 'token': 't', 'userId': 'u1', 'loginId': 'stu', 'role': role, 'name': '김학생'},
        }
      ],
    });
    await t.runAsync(() async {
      app = AppState(
        storage: storage,
        baseBank: ProblemBank(const []),
        enableLive: false,
        autoSyncBooks: false,
        billing: Billing(storage: storage, store: store, share: share, api: (_) => DirectApi(server), clock: () => server.now),
      );
      await app.init();
      app.completeOnboarding(name: '김학생', grade: '고2', goal: '수능', courses: const [], workbooks: const []);
      await app.importBooks(gzip.encode(utf8.encode(jsonEncode(sampleBookJson()))));
      await app.importBooks(aptBookFile());
      final p = app.problem(_p1)!;
      await app.record(p, answer: '1', expected: p.answer, correct: false, timeMs: 61000, mode: 'set');
      if (refresh) await app.billing.refresh();
    });
    addTearDown(() => app.dispose());
  }

  Widget page(Widget home) => AppScope(
      state: app,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.light(), home: home));
}

Future<void> _fonts() async {
  final manifest = json.decode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final f in manifest) {
    final loader = FontLoader((f as Map)['family'] as String);
    for (final font in f['fonts'] as List) {
      loader.addFont(rootBundle.load((font as Map)['asset'] as String));
    }
    await loader.load();
  }
}

void _size(WidgetTester t, Size s) {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

Future<void> _show(WidgetTester t, _Rig r, Widget home) async {
  await t.pumpWidget(RepaintBoundary(key: _boundary, child: r.page(home)));
  await _settle(t);
}

Future<void> _shot(WidgetTester t, String name) async {
  if (_shots.isEmpty) return;
  await _settle(t);
  await t.runAsync(() async {
    final ro = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: 1.5);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(_shots)..createSync(recursive: true);
    File('${dir.path}/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await _settle(t);
}

/// 태블릿 가로와 폰 세로에서 똑같이 돌린다 (넘치면 시험이 저절로 실패한다).
void _both(String name, Future<void> Function(WidgetTester t, _Rig r, String size) body) {
  for (final (label, size) in [('태블릿', _tablet), ('폰', _phone)]) {
    testWidgets('$name · $label', (t) async {
      if (_shots.isNotEmpty) await t.runAsync(_fonts);
      _size(t, size);
      await body(t, _Rig(), label);
    });
  }
}

void main() {
  _both('쿠폰: 맨 위에서 권하고, 끝나는 날을 확인받은 뒤에 쓴다', (t, r, size) async {
    r.server.newCoupon(useBy: DateTime.utc(2027, 6, 30, 15).millisecondsSinceEpoch);
    await r.start(t);
    await _show(t, r, const SubscriptionScreen(subjectId: 'math'));
    expect(find.text('첫 한 달 무료 쿠폰이 있어요'), findsOneWidget);
    expect(find.text('2027년 6월 30일까지 쓸 수 있어요'), findsOneWidget);
    // 쿠폰이 요금제보다 위에 있다
    expect(t.getTopLeft(find.byKey(const Key('coupon-use'))).dy,
        lessThan(t.getTopLeft(find.byKey(const Key('plan-single_monthly'), skipOffstage: false)).dy));
    await _shot(t, '01_쿠폰_$size');
    await _tap(t, 'coupon-use');
    expect(find.textContaining('2027년 4월 10일까지'), findsOneWidget);
    expect(r.server.log, isNot(contains('POST /api/coupon/use')));
    await _shot(t, '02_쿠폰_확인_$size');
    await _tap(t, 'ask-ok');
    expect(r.server.log, contains('POST /api/coupon/use'));
    expect(r.app.bank.workbook(_math), isNotNull);
    expect(find.text('무료 쿠폰으로 전 과목 이용 중'), findsOneWidget);
    expect(find.text('2027년 4월 10일까지'), findsOneWidget);
    await _shot(t, '03_쿠폰_이용중_$size');
  });

  testWidgets('쿠폰: 취소하면 쓰지 않고, 거절되면 쉬운 말로 알린다', (t) async {
    _size(t, _tablet);
    final r = _Rig()..server.newCoupon();
    await r.start(t);
    await _show(t, r, const SubscriptionScreen());
    await _tap(t, 'coupon-use');
    await t.tap(find.text('취소'));
    await _settle(t);
    expect(r.server.log, isNot(contains('POST /api/coupon/use')));
    for (final (code, text) in [('used', '이미 쓴 쿠폰'), ('expired', '날이 지났어요'), ('subscription', '이미 이용 중'), ('none', '쓸 수 있는 쿠폰이 없어요')]) {
      r.server
        ..subscription = null
        ..newCoupon();
      await t.runAsync(() => r.app.billing.refresh());
      await _settle(t);
      await _tap(t, 'coupon-use');
      // 확인하는 사이에 다른 기기에서 바뀌었다
      if (code == 'subscription') {
        r.server.subscription = {'plan': 'all_monthly', 'status': 'active', 'autoRenew': true, 'endsAt': kT0 + kDay, 'store': 'google'};
      } else if (code == 'none') {
        r.server.coupon = null;
      } else {
        r.server.coupon = {...r.server.coupon!, 'status': code};
      }
      await _tap(t, 'ask-ok');
      expect(find.textContaining(text), findsWidgets, reason: code);
    }
  });

  testWidgets('쿠폰: 이용 중이면 단추 없이 나중에 쓰라고만 알린다', (t) async {
    _size(t, _phone);
    final r = _Rig()..server.newCoupon();
    r.server.subscription = {'plan': 'all_monthly', 'status': 'active', 'autoRenew': true, 'endsAt': kT0 + 20 * kDay, 'store': 'google'};
    r.server.all = true;
    await r.start(t);
    await _show(t, r, const SubscriptionScreen());
    expect(find.byKey(const Key('coupon-use')), findsNothing);
    expect(find.byKey(const Key('coupon-later')), findsOneWidget);
  });

  testWidgets('쿠폰: 번호 확인이 필요하면 동의 → 인증번호 → 확인 뒤에 쓴다', (t) async {
    _size(t, _phone);
    final r = _Rig()..server.newCoupon(needsPhone: true);
    await r.start(t);
    await _show(t, r, const SubscriptionScreen());
    await _tap(t, 'coupon-use');
    expect(find.byKey(const Key('phone-agree')), findsOneWidget);
    // 동의하기 전에는 번호를 넣을 수도 보낼 수도 없다
    expect(t.widget<TextField>(find.byKey(const Key('phone-number'))).enabled, isFalse);
    await _tap(t, 'phone-agree');
    await t.enterText(find.byKey(const Key('phone-number')), '010-0000-0000');
    await _settle(t); // 글자를 넣으면 화면이 스스로 조금 움직인다
    await _tap(t, 'phone-send');
    expect(r.server.lastPhone, '01000000000');
    await t.enterText(find.byKey(const Key('phone-code')), '000000');
    await _settle(t); // 글자를 넣으면 화면이 스스로 조금 움직인다
    await _tap(t, 'phone-verify');
    expect(find.byKey(const Key('phone-error')), findsOneWidget);
    await t.enterText(find.byKey(const Key('phone-code')), '123456');
    await _settle(t); // 글자를 넣으면 화면이 스스로 조금 움직인다
    await _tap(t, 'phone-verify');
    await _tap(t, 'ask-ok');
    expect(r.server.coupon!['status'], 'active');
    // 번호 원문이 기기에 남지 않는다
    expect(r.storage.data.values.where((v) => v.contains('01000000000')), isEmpty);
  });

  _both('요금제 셋: 스토어 가격만, 한 학기권은 자동 갱신 없음', (t, r, size) async {
    await r.start(t);
    await _show(t, r, const SubscriptionScreen(subjectId: 'math'));
    for (final p in ['₩A', '₩B', '₩C']) {
      expect(find.text(p), findsOneWidget);
    }
    await _shot(t, '04_요금제_$size');
    await _tap(t, 'plan-all_semester');
    expect(find.text('한 번 결제하기'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('sub-small'))).data, contains('자동 갱신이 없어서'));
    await _shot(t, '05_한학기권_$size');
    await _tap(t, 'plan-single_monthly');
    expect(find.textContaining('수학  ·  바꾸기'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('sub-small'))).data, contains('다음 결제일부터 바뀌어요'));
    await _shot(t, '06_한과목_$size');
    await _tap(t, 'sub-buy');
    expect(r.store.bought, ['p.single_monthly']);
    r.store.pay('p.single_monthly', 'tok');
    await _settle(t);
    expect(r.server.purchases.single['subjectId'], 'math');
    expect(r.store.finished, ['tok']);
    expect(find.text('한 과목 이용 중'), findsOneWidget);
    expect(find.textContaining('다음 결제일은 2027년 4월 10일'), findsOneWidget);
    await _tap(t, 'sub-subject');
    await _tap(t, 'subject-apt');
    expect(r.server.chosenSubject, 'apt');
    expect(find.text('2027년 4월 10일부터 인적성'), findsOneWidget);
    await _shot(t, '07_이용중_$size');
    await _tap(t, 'sub-manage');
    expect(r.share.managed, ['p.single_monthly']);
  });

  testWidgets('스토어 가격을 못 받으면 준비 중이고 살 수 없다', (t) async {
    _size(t, _phone);
    final r = _Rig()..store.up = false;
    await r.start(t);
    await _show(t, r, const SubscriptionScreen());
    expect(find.text('준비 중'), findsNWidgets(4));
    expect(t.widget<FilledButton>(find.byKey(const Key('sub-buy'))).onPressed, isNull);
    r.server.plansOpen = false; // 서버에 상품이 아직 없을 때도 셋은 보인다
    await _show(t, r, const SizedBox());
    await _show(t, r, const SubscriptionScreen());
    expect(find.byKey(const Key('plan-all_semester')), findsOneWidget);
    expect(find.text('준비 중'), findsNWidgets(4));
  });

  _both('전체 무료 기간: 결제 단추 없이 끝나는 날만', (t, r, size) async {
    r.server
      ..freeForAll = true
      ..freeUntil = DateTime.utc(2027, 4, 30, 15).millisecondsSinceEpoch
      ..newCoupon();
    await r.start(t);
    await _show(t, r, const SubscriptionScreen());
    expect(find.text('지금은 모두 무료예요'), findsOneWidget);
    expect(find.text('2027년 4월 30일까지'), findsOneWidget);
    expect(find.byKey(const Key('sub-buy')), findsNothing);
    expect(find.byKey(const Key('coupon-use')), findsNothing);
    await _shot(t, '08_전체무료_$size');
    r.server.freeUntil = null;
    await t.runAsync(() => r.app.billing.refresh());
    await _settle(t);
    expect(find.byKey(const Key('free-until')), findsNothing);
  });

  _both('친구 초대: 초대권·기간·상태·보상, 보내기', (t, r, size) async {
    Map<String, dynamic> inv(String id, String status, {String friend = '', int? ends}) =>
        {'id': id, 'code': 'C$id', 'url': 'https://example.test/i/C$id', 'status': status, 'sentAt': kT0 - 2 * kDay, 'friend': friend, 'passEndsAt': ends};
    r.server
      ..invites = [
        inv('1', 'sent'),
        inv('2', 'using', friend: '홍*동', ends: kT0 + 20 * kDay),
        inv('3', 'paid', friend: '이*아'),
        inv('4', 'ended', friend: '박*수'),
        inv('5', 'refunded', friend: '최*민'),
      ]
      ..rewards = [
        {'id': 'r1', 'kind': 'store_extend', 'months': 1, 'status': 'granted', 'at': kT0 - kDay},
        {'id': 'r2', 'kind': 'credit', 'months': 1, 'status': 'revoked', 'at': kT0 - kDay},
      ]
      ..phoneVerified = true
      ..shareText = '솔빗 같이 쓰자';
    await r.start(t);
    await _show(t, r, const InviteScreen());
    expect(find.text('초대권 2장이 있어요'), findsOneWidget);
    expect(find.textContaining('3월 23일까지 보낼 수 있어요'), findsOneWidget);
    for (final s in ['보냄', '사용 중', '결제함', '무료 이용 끝남', '환불함']) {
      expect(find.text(s, skipOffstage: false), findsOneWidget);
    }
    await _shot(t, '09_친구초대_$size');
    await _tap(t, 'invite-send');
    expect(r.share.texts.single, '솔빗 같이 쓰자\nhttps://example.test/i/NEWCODE1');
    expect(find.text('초대권 1장이 있어요', skipOffstage: false), findsOneWidget);
    await _tap(t, 'invite-kakao');
    expect(r.share.kakaos, hasLength(1));
    expect(find.text('지금은 보낼 초대권이 없어요', skipOffstage: false), findsOneWidget);
    // 다시 보내기는 초대권을 더 쓰지 않는다
    await _tap(t, 'invite-again-1');
    expect(r.server.ticketsLeft, 0);
    expect(r.share.texts.last, contains('C1'));
    await _tap(t, 'invite-cancel-1');
    await _tap(t, 'ask-ok');
    expect(r.server.ticketsLeft, 1);
    // 공유 창이 없는 기기: 복사로
    r.share.works = false;
    await _tap(t, 'invite-send');
    expect(r.share.copied, hasLength(1));
  });

  _both('초대 보내기: 번호 확인이 안 됐으면 확인하고 하던 보내기로 돌아온다', (t, r, size) async {
    r.server
      ..window = {'open': true, 'from': '2027-03-02', 'to': '2027-03-23', 'reason': null}
      ..ticketsLeft = 1
      ..ticketsTotal = 1;
    await r.start(t);
    await _show(t, r, const InviteScreen());
    await _tap(t, 'invite-kakao');
    expect(r.share.kakaos, isEmpty);
    expect(find.byKey(const Key('phone-agree')), findsOneWidget);
    expect(find.textContaining('자기 자신을 초대'), findsOneWidget);
    await _shot(t, '20_초대보내기_번호확인_$size');
    await _tap(t, 'phone-agree');
    await t.enterText(find.byKey(const Key('phone-number')), '01000000000');
    await _settle(t);
    await _tap(t, 'phone-send');
    await t.enterText(find.byKey(const Key('phone-code')), '123456');
    await _settle(t);
    await _tap(t, 'phone-verify');
    expect(r.share.kakaos, hasLength(1), reason: '누르던 카카오톡 보내기가 이어진다');
    expect(r.share.texts, isEmpty);
    expect(r.server.ticketsLeft, 0);
    expect(find.byKey(const Key('phone-agree')), findsNothing);
  });

  testWidgets('초대 보내기: 문자 업체가 없으면 준비 중으로 보인다', (t) async {
    _size(t, _phone);
    final r = _Rig();
    r.server
      ..window = {'open': true, 'from': '2027-03-02', 'to': '2027-03-23', 'reason': null}
      ..ticketsLeft = 1
      ..phoneAvailable = false;
    await r.start(t);
    await _show(t, r, const InviteScreen());
    expect(find.text('준비 중'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('invite-send'))).onPressed, isNull);
    expect(t.widget<OutlinedButton>(find.byKey(const Key('invite-kakao'))).onPressed, isNull);
  });

  testWidgets('결제 전에 지금 로그인한 계정을 보여 준다', (t) async {
    _size(t, _phone);
    final r = _Rig();
    await r.start(t);
    await _show(t, r, const SubscriptionScreen());
    expect(find.text('지금 로그인한 김학생(stu) 계정으로 이용해요'), findsOneWidget);
  });

  testWidgets('보낼 수 있는 기간이 아니면 단추가 꺼지고 까닭을 알린다', (t) async {
    _size(t, _phone);
    final r = _Rig()..server.window = {'open': false, 'from': '2027-03-20', 'to': '2027-04-01', 'reason': 'before'};
    await r.start(t);
    await _show(t, r, const InviteScreen());
    expect(find.text('3월 20일부터 4월 1일까지 보낼 수 있어요.'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('invite-send'))).onPressed, isNull);
    expect(t.widget<OutlinedButton>(find.byKey(const Key('invite-kakao'))).onPressed, isNull);
  });

  _both('초대 받기: 코드 → 번호 확인 → 과목 → 시작', (t, r, size) async {
    await r.start(t);
    await _show(t, r, const RedeemScreen());
    await t.enterText(find.byKey(const Key('redeem-code')), 'NOPE');
    await _tap(t, 'redeem-check');
    expect(find.textContaining('없는 초대 코드'), findsOneWidget);
    await t.enterText(find.byKey(const Key('redeem-code')), 'https://example.test/i/GOODCODE');
    await _tap(t, 'redeem-check');
    expect(find.text('홍*동님의 초대'), findsOneWidget);
    await _shot(t, '10_초대받기_동의_$size');
    await _tap(t, 'phone-agree');
    await t.enterText(find.byKey(const Key('phone-number')), '01000000000');
    await _settle(t); // 글자를 넣으면 화면이 스스로 조금 움직인다
    await _tap(t, 'phone-send');
    await _shot(t, '11_초대받기_인증번호_$size');
    await t.enterText(find.byKey(const Key('phone-code')), '123456');
    await _settle(t); // 글자를 넣으면 화면이 스스로 조금 움직인다
    await _tap(t, 'phone-verify');
    expect(t.widget<FilledButton>(find.byKey(const Key('redeem-start'))).onPressed, isNull);
    await _tap(t, 'redeem-math');
    await _shot(t, '12_초대받기_과목_$size');
    await _tap(t, 'redeem-start');
    expect(r.server.redeemed, 'GOODCODE/math');
    expect(find.text('수학 교재를 열었어요'), findsOneWidget);
    expect(r.app.bank.workbook(_math), isNotNull);
    await _shot(t, '13_초대받기_시작_$size');
  });

  testWidgets('초대 받기: 쓸 수 없는 사람에게는 번호를 묻기 전에 까닭부터', (t) async {
    _size(t, _phone);
    for (final (code, text) in [('used', '한 사람당 한 번'), ('subscribed', '구독한 적이 있으면'), ('free_for_all', '무료예요')]) {
      final r = _Rig();
      r.server
        ..canUseInvite = false
        ..canUseInviteReason = code;
      await r.start(t);
      await _show(t, r, RedeemScreen(key: UniqueKey(), code: 'GOODCODE'));
      expect(find.textContaining(text), findsOneWidget, reason: code);
      expect(find.byKey(const Key('phone-agree')), findsNothing);
    }
  });

  group('앱 전체', () {
    Future<void> run(WidgetTester t, _Rig r) async {
      await t.pumpWidget(RepaintBoundary(key: _boundary, child: PulinoteApp(state: r.app)));
      await _settle(t);
    }

    _both('잠긴 교재는 자물쇠로 남고 누르면 구독 안내로', (t, r, size) async {
      await r.start(t);
      await run(t, r);
      expect(find.byType(SnackBar), findsNothing);
      await _shot(t, '14_홈_잠김_$size');
      await t.tap(find.text('내 교재').hitTestable().first);
      await _settle(t);
      await _shot(t, '15_내교재_잠김_$size');
      await _tap(t, 'locked-$_math');
      expect(find.byType(SubscriptionScreen), findsOneWidget);
    });

    testWidgets('기록에서도 정답·해설이 나오지 않는다', (t) async {
      _size(t, _tablet);
      final r = _Rig();
      await r.start(t);
      await _show(t, r, const Scaffold(body: HistoryScreen()));
      expect(find.textContaining('정답 ', findRichText: true), findsNothing);
      await _show(t, r, AttemptDetailScreen(attempt: r.app.attempts.single));
      expect(find.textContaining('정답: '), findsNothing);
      expect(find.text('해설'), findsNothing);
      expect(find.byKey(const Key('locked-notice')), findsOneWidget);
      await _shot(t, '16_풀이기록_잠김');
    });

    testWidgets('열어 둔 교재는 앱으로 돌아왔을 때 닫힌다', (t) async {
      _size(t, _tablet);
      final r = _Rig()..server.all = true;
      await r.start(t);
      await run(t, r);
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute<void>(builder: (_) => const WorkbookScreen(workbookId: _math)));
      await _settle(t);
      expect(find.byType(WorkbookScreen), findsOneWidget);
      r.server.all = false;
      await t.runAsync(() => r.app.billing.refresh(close: true));
      await _settle(t);
      expect(find.byType(WorkbookScreen), findsNothing);
      expect(find.textContaining('필기와 기록은 그대로'), findsWidgets);
    });

    testWidgets('쿠폰이 들어오면 한 번만 조용히 알린다', (t) async {
      _size(t, _tablet);
      final r = _Rig()..server.newCoupon();
      await r.start(t);
      await run(t, r);
      expect(find.text('첫 한 달 무료 쿠폰이 들어왔어요'), findsOneWidget);
      await _shot(t, '17_쿠폰_알림');
      await t.tap(find.text('보기').hitTestable().last);
      await _settle(t);
      expect(find.byKey(const Key('coupon-use')), findsOneWidget);
      await t.pageBack();
      await _settle(t);
      await t.runAsync(() => r.app.billing.refresh());
      await _settle(t);
      expect(find.text('첫 한 달 무료 쿠폰이 들어왔어요'), findsNothing);
    });

    testWidgets('무료 이용이 끝나면 구독 안내를 한 번만 연다', (t) async {
      _size(t, _tablet);
      final r = _Rig();
      r.server.coupon = {'id': 'c1', 'status': 'ended', 'months': 1, 'startedAt': kT0 - 40 * kDay, 'endsAt': kT0 - 9 * kDay};
      await r.start(t);
      await run(t, r);
      expect(find.text('무료 이용이 끝났어요'), findsOneWidget);
      expect(find.textContaining('결제된 것은 없어요'), findsOneWidget);
      await _shot(t, '18_무료_끝남');
      await t.pageBack();
      await _settle(t);
      await t.runAsync(() => r.app.billing.refresh());
      await _settle(t);
      expect(find.byType(SubscriptionScreen), findsNothing);
    });

    testWidgets('초대 링크로 앱을 열면 로그인한 학생은 바로 이어서 한다', (t) async {
      _size(t, _phone);
      final r = _Rig()..share.link = 'solvit://invite/GOODCODE';
      await r.start(t);
      await run(t, r);
      expect(find.text('홍*동님의 초대'), findsOneWidget);
    });

    testWidgets('로그인 전이면 학생 가입의 추천코드 칸을 채워 둔다', (t) async {
      _size(t, _phone);
      final r = _Rig()..share.link = 'solvit://invite/GOODCODE';
      await r.start(t, signedIn: false, welcome: true);
      await run(t, r);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      final field = t.widget<TextField>(find.byKey(const Key('auth-student-code')));
      expect(field.controller!.text, 'GOODCODE');
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('설정에 구독·친구 초대가 있고, 선생님과 로그인 없는 사용자에게는 없다', (t) async {
      _size(t, _tablet);
      final r = _Rig()..server.newCoupon();
      await r.start(t);
      await run(t, r);
      await t.pump(const Duration(seconds: 9)); // 쿠폰 알림이 사라진 뒤
      await _settle(t);
      await t.tap(find.byType(CircleAvatar).last);
      await _settle(t);
      expect(find.byKey(const Key('open-subscription')), findsOneWidget);
      expect(find.byKey(const Key('open-invite')), findsOneWidget);
      await _shot(t, '19_설정');
      final o = _Rig();
      await o.start(t, signedIn: false);
      expect(o.app.billing.visible, isFalse);
      final s = _Rig();
      await s.start(t, role: 'teacher');
      expect(s.app.billing.visible, isFalse);
      expect(s.app.bank.workbook(_math), isNotNull);
    });
  });
}
