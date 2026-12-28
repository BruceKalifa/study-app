// 이용약관·개인정보처리방침, 가입 동의, 차단, 계정 삭제. 서버가 있어야 하는 것은 COMMUNITY_SERVER=주소 를 주면 돈다.
// SHOTS=<폴더> 를 주면 그림도 남긴다: flutter test --dart-define=SHOTS=<폴더> test/legal_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/screens/blocks_screen.dart';
import 'package:study_app/screens/community_screen.dart';
import 'package:study_app/screens/feedback_screen.dart' show appShotKey;
import 'package:study_app/screens/settings_screen.dart';
import 'package:study_app/screens/welcome_screen.dart';
import 'package:study_app/services/account_api.dart';
import 'package:study_app/services/community_api.dart';
import 'package:study_app/services/legal.dart';

const _shots = String.fromEnvironment('SHOTS');
const _sizes = {'폰세로': Size(369, 905), '폰가로': Size(905, 369), '폴드세로': Size(707, 823), '폴드가로': Size(823, 707), '태블릿': Size(1480, 924)};
final String? _server = Platform.environment['COMMUNITY_SERVER'] == null ? null : 'http://${Platform.environment['COMMUNITY_SERVER']}';

class _RealHttp extends HttpOverrides {}

Future<AppState> _app() async {
  final a = AppState(storage: MemoryStorage(), baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
  await a.init();
  return a;
}

int _seq = 0;
String _id(String p) => '$p${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_seq++}';

Future<AppState> _student(String name) async {
  final a = await _app();
  await a.signup(server: _server!, role: 'student', loginId: _id('s'), password: 'stud-pass', name: name, grades: const ['한양대'], agreed: true);
  a.updateLearner((l) => l.nickname = name);
  return a;
}

Future<void> _fonts() async {
  for (final f in json.decode(await rootBundle.loadString('FontManifest.json')) as List) {
    final loader = FontLoader((f as Map)['family'] as String);
    for (final font in f['fonts'] as List) {
      loader.addFont(rootBundle.load((font as Map)['asset'] as String));
    }
    await loader.load();
  }
}

/// 진짜 서버의 답을 기다린다.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump(const Duration(milliseconds: 300));
  }
}

/// 서버의 답이 화면에 나타날 때까지 기다린다. 느린 기계에서는 답이 늦다.
Future<void> _until(WidgetTester t, bool Function() ready) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 50));
  }
  await _settle(t);
}

bool _on(Finder f) => f.evaluate().isNotEmpty;

Future<void> _shot(WidgetTester t, String name) async {
  if (_shots.isEmpty) return;
  await t.runAsync(() async {
    final ro = appShotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final png = await (await ro.toImage(pixelRatio: 1.5)).toByteData(format: ui.ImageByteFormat.png);
    Directory(_shots).createSync(recursive: true);
    File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void _view(WidgetTester t, Size size) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
}

Widget _host(AppState app, Widget child) => AppScope(
      state: app,
      child: RepaintBoundary(
        key: appShotKey,
        child: MaterialApp(key: UniqueKey(), debugShowCheckedModeBanner: false, theme: AppTheme.light(), home: child),
      ),
    );

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pump(const Duration(milliseconds: 300));
  await t.tap(f);
  await _settle(t);
}

void main() {
  setUpAll(_fonts);

  test('앱에 든 글과 서버의 글이 같다', () {
    for (final d in LegalDoc.values) {
      String read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');
      expect(read('assets/legal/${d.name}.txt'), read('server/legal/${d.name}.txt'), reason: d.label);
    }
  });

  test('앱에 든 글은 빈칸을 채워 보여 준다', () async {
    for (final d in LegalDoc.values) {
      final t = await LegalText.bundled(d, 'https://example.com/');
      expect(t.title, '솔빗 ${d.label}');
      expect(t.body, isNot(contains('{{')));
      if (d == LegalDoc.privacy) expect(t.body, contains('https://example.com/delete-account'));
    }
  });

  for (final MapEntry(key: name, value: size) in _sizes.entries) {
    testWidgets('가입 화면: 약관은 꺼진 채로 있고 읽을 수 있다 ($name)', (t) async {
      _view(t, size);
      final app = (await t.runAsync(_app))!;
      await t.pumpWidget(_host(app, const WelcomeScreen()));
      await _settle(t);
      await _tap(t, find.byKey(const Key('welcome-student')));
      final box = find.byKey(const Key('auth-agree'));
      expect(t.widget<Checkbox>(box).value, isFalse);
      await t.ensureVisible(find.byKey(const Key('auth-submit')));
      await _settle(t);
      await _shot(t, '가입_$name');
      for (final d in LegalDoc.values) {
        await _tap(t, find.byKey(Key('legal-${d.name}')));
        await _until(t, () => _on(find.byKey(const Key('legal-text'))));
        expect(find.byKey(const Key('legal-text')), findsOneWidget);
        expect(find.text('솔빗 ${d.label}'), findsOneWidget);
        await _shot(t, '${d.name}_$name');
        await t.tap(find.byType(BackButton));
        await _settle(t);
      }
      expect(t.widget<Checkbox>(box).value, isFalse, reason: '읽기만 해서는 켜지지 않는다');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('동의하지 않으면 가입하지 않는다 (추천코드는 비워도 된다)', (t) async {
    _view(t, _sizes['태블릿']!);
    final app = (await t.runAsync(_app))!;
    await t.pumpWidget(_host(app, const WelcomeScreen()));
    await _settle(t);
    await _tap(t, find.byKey(const Key('welcome-student')));
    for (final (k, v) in [('auth-id', 'agree.test'), ('auth-pw', 'secret-1'), ('auth-pw2', 'secret-1'), ('auth-name', '홍길동')]) {
      await t.enterText(find.byKey(Key(k)), v);
    }
    await _tap(t, find.byKey(const Key('auth-grade-취준')));
    await _tap(t, find.byKey(const Key('auth-submit')));
    expect(find.text('이용약관과 개인정보 수집·이용에 동의해 주세요'), findsOneWidget);
    await _tap(t, find.byKey(const Key('auth-agree')));
    await _tap(t, find.byKey(const Key('auth-submit')));
    expect(find.text('이용약관과 개인정보 수집·이용에 동의해 주세요'), findsNothing);
    expect(find.textContaining('추천코드를 입력하세요'), findsNothing);
  });

  group('진짜 서버로', () {
    setUp(() => HttpOverrides.global = _RealHttp());
    tearDown(() => HttpOverrides.global = null);

    test('약관은 서버 글을 받아 온다', () async {
      final t = await LegalText.load(LegalDoc.terms, _server!);
      expect(t.title, '솔빗 이용약관');
      expect(t.body, isNot(contains('{{')));
    });

    test('계정을 지우면 서버와 이 기기에서 모두 사라진다', () async {
      final a = await _student('떠나는이');
      final st = a.storage as MemoryStorage;
      final pid = a.profile.id, login = a.account!.loginId;
      a.attempts = [
        Attempt(id: 'att_del_1', problemId: 'x', baseId: 'x', subjectId: 'em1', unit: 'u', topic: 't', answer: '1', expected: '1', correct: true,
            timeMs: 1, at: DateTime.now().millisecondsSinceEpoch, mode: 'practice', hasInk: false),
      ];
      await a.saveNow();
      expect(st.data.keys.where((k) => k.startsWith('profiles/$pid/')), isNotEmpty);

      await expectLater(a.deleteAccount('wrong-pass'), throwsA(isA<ApiError>()));
      expect(a.signedIn, isTrue, reason: '비밀번호가 틀리면 그대로다');
      expect(a.attempts, hasLength(1));

      await a.deleteAccount('stud-pass');
      expect((a.signedIn, a.needsWelcome), (false, true));
      expect(a.attempts, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 600)); // 늦은 저장이 되살리지 않는다
      expect(st.data.keys.where((k) => k.startsWith('profiles/$pid/')), isEmpty);
      expect(st.data['profiles.json'], isNot(contains(pid)));
      expect(st.data['profiles.json'], isNot(contains('떠나는이')));
      await expectLater(AccountApi(_server!).login(login, 'stud-pass'), throwsA(isA<ApiError>()));

      // 같은 기기에서 새로 시작할 수 있다
      await a.signup(server: _server!, role: 'student', loginId: login, password: 'again-pass', name: '새사람', grades: const ['인하대'], agreed: true);
      expect((a.signedIn, a.attempts.length, a.profile.name), (true, 0, '새사람'));
    });

    testWidgets('설정에서 계정을 지운다', (t) async {
      _view(t, _sizes['폰세로']!);
      final app = (await t.runAsync(() => _student('지우는이')))!;
      await t.pumpWidget(_host(app, const Scaffold(body: SettingsScreen())));
      await _settle(t);
      final row = find.byKey(const Key('delete-account'));
      await t.scrollUntilVisible(row, 300, scrollable: find.byType(Scrollable).first);
      await _shot(t, '설정_계정');
      await _tap(t, row);
      await _tap(t, find.byKey(const Key('delete-account-go')));
      expect(find.text('비밀번호를 입력하세요'), findsOneWidget);
      await t.enterText(find.byKey(const Key('delete-account-pw')), 'nope-pass');
      await _tap(t, find.byKey(const Key('delete-account-go')));
      await _until(t, () => _on(find.textContaining('비밀번호가')));
      expect(app.signedIn, isTrue);
      expect(find.textContaining('비밀번호가'), findsOneWidget);
      await _shot(t, '계정삭제');
      await t.enterText(find.byKey(const Key('delete-account-pw')), 'stud-pass');
      await _tap(t, find.byKey(const Key('delete-account-go')));
      await _until(t, () => !app.signedIn);
      expect(app.signedIn, isFalse);
      expect(find.text('계정을 지웠어요'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('댓글과 글에서 신고하고 차단하고, 설정에서 푼다', (t) async {
      _view(t, _sizes['폰세로']!);
      final (me, mine, theirs) = (await t.runAsync(() async {
        final me = await _student('나'), other = await _student('불편한사람');
        final mine = await me.community!
            .write(author: '나', grade: '한양대생', board: 'free', title: '적분 순서를 바꾸는 문제', body: '어디부터 봐야 할지 모르겠어요');
        final theirs = await other.community!.write(author: '불편한사람', grade: '한양대생', board: 'free', title: '다른 글', body: '본문이에요');
        await other.community!.comment(mine.id, author: '불편한사람', grade: '한양대생', body: '그것도 몰라요?');
        return (me, mine, theirs);
      }))!;
      await t.pumpWidget(_host(me, PostScreen(postId: mine.id)));
      await _settle(t);
      final menu = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('comment-menu-'));
      await _until(t, () => _on(menu));
      await _tap(t, menu);
      await _shot(t, '댓글메뉴');
      await _tap(t, find.text('신고'));
      await _tap(t, find.text('욕설·비방'));
      await _until(t, () => _on(find.text('신고했어요. 운영자가 확인할게요.')));
      expect(find.text('신고했어요. 운영자가 확인할게요.'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await _tap(t, menu);
      await _tap(t, find.text('이 사람 차단'));
      await _shot(t, '차단확인');
      await _tap(t, find.byKey(const Key('block-go')));
      await _until(t, () => _on(find.text('댓글 0')));
      expect(find.text('그것도 몰라요?'), findsNothing);
      expect(find.text('댓글 0'), findsOneWidget);

      final list = (await t.runAsync(() => me.community!.posts(board: 'free')))!;
      expect(list.any((p) => p.id == theirs.id), isFalse, reason: '그 사람의 글도 목록에서 빠진다');
      final err = await t.runAsync<Object?>(() async {
        try {
          await me.community!.post(theirs.id);
          return null;
        } catch (e) {
          return e;
        }
      });
      expect((err! as CommunityError).code, 'blocked');

      await t.pumpWidget(_host(me, const BlocksScreen()));
      await _settle(t);
      await _until(t, () => _on(find.text('불편한사람')));
      expect(find.text('불편한사람'), findsOneWidget);
      await _shot(t, '차단목록');
      await _tap(t, find.text('차단 풀기'));
      await _until(t, () => _on(find.text('차단한 사람이 없어요')));
      expect(find.text('차단한 사람이 없어요'), findsOneWidget);

      // 글쓴이 차단: 글 화면이 닫힌다
      await t.pumpWidget(_host(me, Builder(builder: (c) => TextButton(
          onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => PostScreen(postId: theirs.id))), child: const Text('열기')))));
      await _tap(t, find.text('열기'));
      await _until(t, () => _on(find.byKey(const Key('post-menu'))));
      await _tap(t, find.byKey(const Key('post-menu')));
      await _tap(t, find.text('이 사람 차단'));
      await _tap(t, find.byKey(const Key('block-go')));
      await _until(t, () => _on(find.text('열기')));
      expect(find.text('열기'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }, skip: _server == null ? 'COMMUNITY_SERVER 가 없다' : false);
}
