// 앱 코드로 진짜 서버(server/server.js)와 맞는지 본다. 127.0.0.1 에 임시 폴더로 켠 서버에서만:
//   BILLING_SERVER=127.0.0.1:<포트> BILLING_TEACHER_CODE=… BILLING_STUDENT_CODE=… BILLING_ADMIN_KEY=…
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/billing.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/screens/invite_screen.dart';
import 'package:study_app/services/account_api.dart';
import 'package:study_app/services/billing_api.dart';
import 'package:study_app/widgets/billing_parts.dart';

import 'fixtures/fake_billing.dart';
import 'fixtures/sample_book.dart';

class _RealHttp extends HttpOverrides {}

Matcher _code(int status, [String? code]) =>
    isA<ApiError>().having((e) => e.status, 'status', status).having((e) => e is BillingError ? e.code : null, 'code', code ?? anything);

void main() {
  final env = Platform.environment;
  final server = env['BILLING_SERVER'];
  final skip = server == null ? 'BILLING_SERVER not set' : false;

  Future<dynamic> admin(String teacherToken, String path, Map<String, Object?> body) async {
    final q = await HttpClient().putUrl(Uri.parse('http://$server$path'));
    q.headers
      ..set('authorization', 'Bearer $teacherToken')
      ..set('x-admin-key', env['BILLING_ADMIN_KEY'] ?? '')
      ..contentType = ContentType.json;
    q.write(jsonEncode(body));
    final r = await q.close();
    final text = await utf8.decodeStream(r);
    expect(r.statusCode, 200, reason: text);
    return jsonDecode(text);
  }

  testWidgets('진짜 서버: 가입 → 쿠폰 → 잠긴 교재 → 쿠폰 쓰기 → 교재 받기 → 초대 화면', (t) async {
    late AppState app;
    await t.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
          final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
          final (tToken, _) = await AccountApi(server!).signup(
              role: 'teacher', loginId: 't$stamp', password: 'teach-pass', name: '시험 선생님', teacherCode: env['BILLING_TEACHER_CODE']!);
          final teacher = AccountApi(server, tToken);
          await teacher.uploadBook(Uint8List.fromList(sampleBookFile()));
          final apt = await teacher.uploadBook(Uint8List.fromList(aptBookFile()));
          final now = DateTime.now();
          String day(int add) => now.add(Duration(days: add)).toIso8601String().substring(0, 10);
          await admin(tToken, '/api/admin/billing/config', {
            'signupCoupon': {'useBy': day(40)},
            'invite': {'semesterStart': day(-5), 'examDate': day(60)},
          });

          final store = FakeStore();
          final storage = MemoryStorage();
          app = AppState(
              storage: storage,
              baseBank: ProblemBank(const []),
              enableLive: false,
              autoSyncBooks: false,
              billing: Billing(storage: storage, store: store, share: FakeShare()));
          await app.init();
          await app.signup(
              server: server,
              role: 'student',
              loginId: 's$stamp',
              password: 'stud-pass',
              name: '오예진',
              grade: '대학생',
              studentCode: env['BILLING_STUDENT_CODE']!);
          app.completeOnboarding(name: '오예진', grade: '대학생', goal: '중간고사', courses: const [], workbooks: const []);
          final b = app.billing;
          await b.refresh();

          // 쿠폰이 와 있고, 쓰기 전에는 모두 잠겨 있다
          final c = b.usableCoupon!;
          expect(c.months, 1);
          expect(fmtLastDay(c.useBy!), fmtLastDay(DateTime.parse('${day(40)}T23:59:59+09:00').millisecondsSinceEpoch));
          expect(b.enforced, isTrue);
          expect(b.allows('math'), isFalse);
          await app.syncBooks();
          expect(app.importedBooks, isEmpty);
          expect(b.lockedBooks, hasLength(2));

          // 402 · 409 · 503
          await expectLater(app.api!.bookBytes(apt.id), throwsA(isA<ApiError>().having((e) => e.status, 'status', 402)));
          final api = BillingApi(server, app.api!.token);
          await expectLater(api.createInvite(), throwsA(_code(409, 'no_tickets')));
          await expectLater(api.chooseSubject('math'), throwsA(_code(409, 'no_subscription')));
          await expectLater(api.purchase(store: 'google', productId: 'p', token: 'tok'), throwsA(_code(503, 'not_ready')));
          await expectLater(api.requestPhoneCode('01000000000'), throwsA(_code(503, 'sms_off')));
          await expectLater(api.redeem('ZZZZZZZZ', 'math'), throwsA(isA<BillingError>().having((e) => billingMessage(e), '말', isNotEmpty)));
          expect((await api.inviteCode('ZZZZZZZZ')).valid, isFalse);

          // 쿠폰을 쓰면 열리고 교재를 받는다. 끝나는 날은 미리 보여 준 날과 같다
          final preview = b.couponEndsAt(c);
          await b.api!.useCoupon();
          await b.refresh();
          expect(b.allows('math'), isTrue);
          expect(b.entitlement!.coupon!.status, 'active');
          expect(fmtLastDay(b.entitlement!.coupon!.endsAt), fmtLastDay(preview));
          expect(await app.syncBooks(), '교재 2권을 받았어요');
          expect(app.bank.workbook('sample-type-01'), isNotNull);
          expect(b.lockedBooks, isEmpty);
          await expectLater(api.useCoupon(), throwsA(_code(409, 'used')));
        }, _RealHttp()));
    addTearDown(() => app.dispose());

    // 초대 화면: 구독 전이라 초대권은 없고 기간은 보인다
    await t.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
          await t.pumpWidget(AppScope(state: app, child: MaterialApp(theme: AppTheme.light(), home: const InviteScreen())));
          for (var i = 0; i < 20 && find.byKey(const Key('invite-left')).evaluate().isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            await t.pump();
          }
        }, _RealHttp()));
    expect(find.byKey(const Key('invite-left')), findsOneWidget);
    expect(find.byKey(const Key('invite-window')), findsOneWidget);
    expect(find.text('지금은 보낼 초대권이 없어요'), findsOneWidget);
  }, skip: server == null);

  test('BILLING_SERVER', () {}, skip: skip);
}
