// 불편한 점 알리기 (HTTP 없이 가짜 서버). SHOTS=<폴더> 를 주면 그림도 남긴다:
//   flutter test --dart-define=SHOTS=<폴더> test/feedback_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/services/account_api.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/screens/feedback_screen.dart';
import 'package:study_app/services/error_log.dart';
import 'package:study_app/services/feedback.dart';

const _shots = String.fromEnvironment('SHOTS');
const _sizes = {'폰세로': Size(369, 905), '폰가로': Size(905, 369), '폴드세로': Size(707, 823), '폴드가로': Size(823, 707), '태블릿': Size(1480, 924)};

/// 서버: 같은 id 는 한 번만 받는다.
class _Server {
  final Map<String, Map<String, dynamic>> got = {};
  final List<String> by = [];
  final List<Map<String, dynamic>> errorPosts = [];
  int posts = 0;
  int? fail; // 이 상태로 거절
  bool loseAnswer = false; // 받기는 했는데 답이 끊긴다

  Map<String, dynamic> view(Map<String, dynamic> r) => {
        'id': r['id'], 'kind': r['kind'], 'text': r['text'], 'status': r['status'] ?? 'open', 'at': r['at'], 'updatedAt': r['at'],
        'photo': r['photo'] != null, 'replies': r['replies'] ?? const [],
      };
}

class _Api implements AccountApi {
  _Api(this.sv, this.account);
  final _Server sv;
  final Account account;

  void _gate() {
    if (sv.fail != null) throw ApiError('거절', sv.fail!);
  }

  @override
  Future<Map<String, dynamic>> sendFeedback(Map<String, Object?> report) async {
    sv.posts++;
    _gate();
    final r = (jsonDecode(jsonEncode(report)) as Map).cast<String, dynamic>();
    final again = sv.got.containsKey(r['id']);
    if (!again) {
      sv.got['${r['id']}'] = r;
      sv.by.add(account.userId);
    }
    if (sv.loseAnswer) throw const ApiError('끊김', 0);
    return {'ok': true, 'report': sv.view(sv.got[r['id']]!), if (again) 'again': true};
  }

  @override
  Future<List<Map<String, dynamic>>> myFeedback() async {
    _gate();
    return [for (final r in sv.got.values.toList().reversed) sv.view(r)];
  }

  @override
  Future<void> sendErrors(Map<String, Object?> body) async {
    _gate();
    sv.errorPosts.add((jsonDecode(jsonEncode(body)) as Map).cast<String, dynamic>());
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

const _name = '홍길동', _login = 'gildong99', _token = 'tok_9f8e7d6c5b4a39281706f5e4d3c2b1a0';

Future<AppState> _app(_Server sv, {MemoryStorage? storage, bool signedIn = true, String userId = 'u_1'}) async {
  final st = storage ?? MemoryStorage();
  st.data['profiles.json'] = jsonEncode({
    'current': 'p1', 'offline': !signedIn,
    'list': [
      {
        'id': 'p1', 'name': _name, 'color': 0xFF2F6BFF, 'createdAt': 1,
        if (signedIn) 'account': {'server': 'http://127.0.0.1:1', 'token': _token, 'userId': userId, 'loginId': _login, 'role': 'student', 'name': _name},
      }
    ],
  });
  final a = AppState(storage: st, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false, accountApi: (acc) => _Api(sv, acc));
  await a.init();
  return a;
}

const _info = FeedbackInfo(build: 7, device: '안드로이드 시험', size: '369×905', where: '문제 풀기', problemId: 'calc-1');
ErrorEntry _err(String id, {String profile = 'p1', int n = 1, int? at, String message = 'StateError'}) =>
    ErrorEntry(id: id, message: message, stack: '#0 f (package:study_app/a.dart:1:1)', where: '문제 풀기', build: 7, at: at ?? DateTime.now().millisecondsSinceEpoch, n: n, profile: profile);

Future<void> _fonts() async {
  for (final f in json.decode(await rootBundle.loadString('FontManifest.json')) as List) {
    final loader = FontLoader((f as Map)['family'] as String);
    for (final font in f['fonts'] as List) {
      loader.addFont(rootBundle.load((font as Map)['asset'] as String));
    }
    await loader.load();
  }
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

Future<void> _shot(WidgetTester t, String name) async {
  if (_shots.isEmpty) return;
  await t.runAsync(() async {
    final ro = appShotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: 1.5);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(_shots).createSync(recursive: true);
    File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void _view(WidgetTester t, String k) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = _sizes[k]!;
  t.view.padding = t.view.viewPadding = k == '폰가로' ? const FakeViewPadding(left: 34, bottom: 20) : const FakeViewPadding(top: 34, bottom: 20);
  addTearDown(t.view.reset);
}

/// 신고를 여는 단추 하나와 설정 구획이 있는 화면.
Widget _host(AppState app, {String where = '문제 풀기'}) => AppScope(
      state: app,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        navigatorObservers: [ErrorLog.instance.screens],
        builder: (_, child) => RepaintBoundary(key: appShotKey, child: child),
        home: Scaffold(
          body: SafeArea(
            child: Builder(
              builder: (context) => ListView(padding: const EdgeInsets.all(20), children: [
                const Text('풀이 화면'),
                TextButton(
                    key: const Key('go'), onPressed: () => showFeedback(context, where: where, problemId: 'calc-1'), child: const Text('열기')),
                const FeedbackSection(),
              ]),
            ),
          ),
        ),
      ),
    );

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await _settle(t); // 글 칸으로 스스로 넘어가는 것이 끝난 다음
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await _settle(t);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    ErrorLog.instance.entries.clear();
    ErrorLog.instance
      ..profileId = (() => 'p1')
      ..secrets = (() => const []);
  });

  group('보내기', () {
    test('보낸 신고가 목록에 남고, 정해 둔 것만 간다', () async {
      final sv = _Server(), app = await _app(sv);
      final box = FeedbackService(app);
      final r = await box.submit(kind: FeedbackKind.annoying, text: ' 바가 움직여요 ', info: _info, errors: [_err('e_00000001')]);
      expect(r.state, SendState.sent);
      final got = sv.got.values.single;
      expect(got.keys.toSet(), {'id', 'kind', 'text', 'at', 'info', 'errors'});
      expect((got['info'] as Map).keys.toSet(), {'version', 'build', 'device', 'size', 'where', 'problemId'});
      expect(((got['errors'] as List).single as Map).keys.toSet(), {'id', 'message', 'stack', 'where', 'version', 'build', 'n', 'at'});
      expect(got['text'], '바가 움직여요');
      final all = jsonEncode(got);
      for (final secret in [_name, _login, _token, 'u_1', 'p1']) {
        expect(all, isNot(contains(secret)));
      }
      expect(box.reports.single.statusLabel, '접수');
    });

    test('인터넷이 없으면 두었다가, 앱을 다시 켜도 이어서 한 번만 보낸다', () async {
      final sv = _Server()..fail = 0, st = MemoryStorage();
      final a = await _app(sv, storage: st);
      final photo = Uint8List.fromList([0x89, 0x50, 1, 2, 3]);
      final box = FeedbackService(a);
      expect((await box.submit(kind: FeedbackKind.broken, text: '안 돼요', info: _info, photo: photo)).state, SendState.waiting);
      expect(box.reports.single.statusLabel, '보내기 전');
      final b = await _app(sv, storage: st);
      final again = FeedbackService(b);
      await again.load();
      final id = again.reports.single.id;
      sv.fail = null;
      await again.flush();
      expect(sv.got.keys, [id]);
      expect(base64Decode(sv.got[id]!['photo'] as String), photo);
      expect(again.reports.single.waiting, isFalse);
      expect(st.data.keys.where((k) => k.contains('feedback_photos')), isEmpty, reason: '보낸 사진은 기기에서 지운다');
      final n = sv.posts;
      await again.flush();
      expect(sv.posts, n);
    });

    test('서버는 받았는데 답이 끊겨도 같은 id 로 다시 보내 하나만 남는다', () async {
      final sv = _Server()..loseAnswer = true, app = await _app(sv);
      final box = FeedbackService(app);
      await box.submit(kind: FeedbackKind.wish, text: '바라는 것', info: _info);
      sv.loseAnswer = false;
      await Future.wait([box.flush(), box.flush()]);
      expect(sv.posts, 2);
      expect(sv.got, hasLength(1));
      expect(box.reports, hasLength(1));
    });

    test('잠깐의 거절은 남겨 두고, 받을 수 없는 것은 까닭을 보이고 지울 수 있다', () async {
      final sv = _Server(), app = await _app(sv);
      final box = FeedbackService(app);
      for (final code in [401, 404, 429, 503]) {
        sv.fail = code;
        expect((await box.submit(kind: FeedbackKind.broken, text: '$code', info: _info)).state, SendState.waiting, reason: '$code');
      }
      sv.fail = 413;
      await box.flush();
      expect(box.reports.map((r) => r.statusLabel).toSet(), {'못 보냄'});
      for (final r in box.reports) {
        await box.discard(r.id);
      }
      expect(box.reports, isEmpty);
      expect(sv.got, isEmpty);
    });

    test('다른 계정으로 바꿔 로그인하면 앞 계정의 신고가 보이지도, 그 이름으로 가지도 않는다', () async {
      final sv = _Server()..fail = 0, st = MemoryStorage();
      await FeedbackService(await _app(sv, storage: st)).submit(kind: FeedbackKind.broken, text: '앞 사람 글', info: _info);
      sv.fail = null;
      final box = FeedbackService(await _app(sv, storage: st, userId: 'u_2'));
      await box.load();
      await box.flush();
      expect(box.reports, isEmpty);
      expect(sv.posts, 1);
      final back = FeedbackService(await _app(sv, storage: st));
      await back.flush();
      expect(sv.by, ['u_1']);
    });

    test('상태와 답장을 받고, 새 답장은 볼 때까지 표시한다', () async {
      final sv = _Server(), app = await _app(sv);
      final box = FeedbackService(app);
      await box.submit(kind: FeedbackKind.broken, text: '글', info: _info);
      expect(box.hasNewReply, isFalse);
      sv.got.values.single
        ..['status'] = 'done'
        ..['replies'] = [{'text': '고쳤어요', 'at': 99}];
      expect(await box.refresh(), isNull);
      expect(box.reports.single.statusLabel, '고쳤어요');
      expect(box.hasNewReply, isTrue);
      await box.markSeen();
      expect(box.hasNewReply, isFalse);
      sv.fail = 0;
      expect(await box.refresh(), '거절');
      expect(box.reports.single.replies.single.text, '고쳤어요', reason: '못 받아도 전에 받은 것은 남는다');
    });
  });

  group('오류 자동으로 보내기', () {
    test('기본은 꺼짐: 오류가 나도 아무것도 가지 않는다', () async {
      final sv = _Server(), app = await _app(sv), log = ErrorLog()..entries.add(_err('e_00000001'));
      final box = FeedbackService(app, log: log);
      await box.load();
      expect(box.autoErrors, isFalse);
      await box.flush();
      await box.resume();
      expect(sv.errorPosts, isEmpty);
    });

    test('켠 뒤 이 프로필에서 난 것만, 늘어난 만큼 다시 보내고, 끄면 멈춘다', () async {
      final sv = _Server(), st = MemoryStorage(), log = ErrorLog();
      final before = DateTime.now().millisecondsSinceEpoch - 60000;
      log.entries.addAll([_err('e_before01', at: before), _err('e_other001', profile: 'p2')]);
      final box = FeedbackService(await _app(sv, storage: st), log: log);
      await box.setAutoErrors(true);
      final mine = _err('e_mine0001', at: DateTime.now().millisecondsSinceEpoch + 5);
      log.entries.add(mine);
      await box.flush();
      expect([for (final e in sv.errorPosts.single['errors'] as List) (e as Map)['id']], ['e_mine0001']);
      expect((sv.errorPosts.single['info'] as Map).keys.toSet(), {'version', 'build', 'device'});
      final next = FeedbackService(await _app(sv, storage: st), log: log); // 앱을 다시 켬
      await next.load();
      expect(next.autoErrors, isTrue);
      await next.flush();
      expect(sv.errorPosts, hasLength(1), reason: '같은 횟수는 다시 보내지 않는다');
      mine.n = 3;
      await next.flush();
      expect(((sv.errorPosts.last['errors'] as List).single as Map)['n'], 3);
      await next.setAutoErrors(false);
      mine.n = 9;
      await FeedbackService(await _app(sv, storage: st), log: log).flush();
      expect(sv.errorPosts, hasLength(2));
    });
  });

  group('오류 기록', () {
    test('쓰던 글·답·계정 정보가 남지 않는다', () {
      const mine = [_name, _login, _token, 'u_1'];
      final cases = <Object>[
        FormatException('bad', '내가 쓴 답 3x+2=7'),
        const ApiError('홍길동 님의 답이 틀렸어요', 409),
        PlatformException(code: 'E1', message: '010-1234-5678', details: '홍길동'),
        ArgumentError.value('x^2+3', 'expr'),
        StateError('user gildong99 at https://example.com/a?token=abc with "3x+2" tel 010-1234-5678 me@example.com $_token'),
        StateError(r'open C:\Users\someone\a.txt /data/user/0/app/files/b.json 홍길동'),
        FlutterError('답: 42/7 이 틀림\n둘째 줄 비밀'),
        RangeError.range(42, 0, 3),
        Exception('자유 글 gildong99'),
        const SocketException('Failed host lookup: example.com'),
        '그냥 글 3x+2',
      ];
      for (final e in cases) {
        final m = ErrorLog.describe(e, hide: mine);
        for (final bad in ['3x+2', 'x^2', '길동', _login, _token, 'example.com', '010-1234', 'someone', 'b.json', '비밀', '답', '쓴', '42']) {
          expect(m, isNot(contains(bad)), reason: '${e.runtimeType} → $m');
        }
        expect(m, isNotEmpty);
      }
      expect(ErrorLog.describe(StateError('No element')), 'Bad state: No element', reason: '고치는 데 쓸 말은 남는다');
      try {
        (null as dynamic).foo();
      } catch (e) {
        expect(ErrorLog.describe(e), contains('foo'));
      }
    });

    test('스택은 코드 자리만, 열두 줄까지', () {
      final s = StackTrace.fromString([
        '홍길동의 답 3x+2',
        '#0      _A.b (package:study_app/a.dart:3:4)',
        r'#1      main (file:///C:/Users/someone/x.dart:1:1)',
        for (var i = 2; i < 40; i++) '#$i      f$i (dart:async/zone.dart:$i:1)',
      ].join('\n'));
      final out = ErrorLog.frames(s).split('\n');
      expect(out, hasLength(12));
      expect(out.first, '#0 _A.b (package:study_app/a.dart:3:4)');
      expect(out.join(), isNot(contains('someone')));
      expect(out.join(), isNot(contains('길동')));
      expect(ErrorLog.frames(null), '');
    });

    test('서른 개까지만, 같은 오류는 횟수만 늘고, 저장했다가 읽는다', () async {
      final st = MemoryStorage(), log = ErrorLog();
      await log.open(st);
      final at = StackTrace.fromString('#0 f (package:study_app/a.dart:1:1)');
      for (var i = 0; i < 40; i++) {
        log.note(StateError('kind ${String.fromCharCodes([65 + i % 26, 65 + i ~/ 26])}'), at);
      }
      expect(log.entries, hasLength(ErrorLog.maxEntries));
      for (var i = 0; i < 5; i++) {
        log.note(StateError('same'), at);
      }
      expect(log.entries.last.n, 5);
      await log.save();
      final next = ErrorLog();
      next.note(StateError('same'), at); // 저장소를 열기 전에 난 오류도 잃지 않는다
      await next.open(st);
      expect(next.entries, hasLength(ErrorLog.maxEntries));
      expect(next.recent('p2'), hasLength(10));
      st.data['errors.json'] = '깨진 파일';
      await ErrorLog().open(st);
    });

    test('전에 있던 오류 처리를 이어서 부른다', () {
      final log = ErrorLog(), seen = <String>[];
      final f = FlutterError.onError, p = ui.PlatformDispatcher.instance.onError;
      addTearDown(() {
        FlutterError.onError = f;
        ui.PlatformDispatcher.instance.onError = p;
      });
      FlutterError.onError = (d) => seen.add('flutter');
      ui.PlatformDispatcher.instance.onError = (e, s) {
        seen.add('platform');
        return true;
      };
      log.install();
      FlutterError.onError!(FlutterErrorDetails(exception: StateError('one')));
      expect(ui.PlatformDispatcher.instance.onError!(StateError('two'), StackTrace.current), isTrue);
      expect(seen, ['flutter', 'platform']);
      expect([for (final e in log.entries) e.message], ['Bad state: one', 'Bad state: two']);
      ui.PlatformDispatcher.instance.onError = null;
      ErrorLog().install();
      expect(ui.PlatformDispatcher.instance.onError!(StateError('x'), StackTrace.current), isFalse, reason: '삼키지 않는다');
    });
  });

  group('화면', () {
    testWidgets('글이 있어야 보내지고, 사진은 기본 꺼짐, 오류 기록은 뺄 수 있다', (t) async {
      _view(t, '폰세로');
      final sv = _Server(), app = (await t.runAsync(() => _app(sv)))!;
      ErrorLog.instance.entries.add(_err('e_00000001'));
      await t.pumpWidget(_host(app));
      await _settle(t);
      await _tap(t, 'go');
      FilledButton send() => t.widget(find.byKey(const Key('fb-send'), skipOffstage: false));
      expect(send().onPressed, isNull);
      expect(t.widget<Switch>(find.byKey(const Key('fb-photo'))).value, isFalse);
      expect(find.byKey(const Key('fb-preview')), findsNothing);
      for (final (name, value) in FeedbackInfo(build: 0, device: FeedbackInfo.thisDevice, size: '369×905, 1.0배', where: '문제 풀기', problemId: 'calc-1').lines) {
        expect(find.text(name, skipOffstage: false), findsOneWidget);
        expect(find.text(value, skipOffstage: false), findsOneWidget);
      }
      await t.enterText(find.byKey(const Key('fb-text')), '가' * 2001);
      await t.pump();
      expect(send().onPressed, isNull);
      await t.enterText(find.byKey(const Key('fb-text')), '펜을 떼면 글씨가 써져요');
      await _tap(t, 'fb-kind-wish');
      await _tap(t, 'fb-errors');
      await _tap(t, 'fb-send');
      expect(find.byType(FeedbackScreen), findsNothing);
      final got = sv.got.values.single;
      expect(got['kind'], 'wish');
      expect(got.containsKey('photo'), isFalse);
      expect(got.containsKey('errors'), isFalse);
      expect((got['info'] as Map)['problemId'], 'calc-1');
    });

    testWidgets('사진을 켜면 미리 보이고, 여는 순간의 화면이 PNG 로 간다', (t) async {
      _view(t, '폰세로');
      final sv = _Server(), app = (await t.runAsync(() => _app(sv)))!;
      await t.pumpWidget(_host(app));
      await _settle(t);
      await _tap(t, 'go');
      await _tap(t, 'fb-photo');
      expect(find.byKey(const Key('fb-preview')), findsOneWidget);
      expect(t.widget<RawImage>(find.byKey(const Key('fb-preview'))).image!.width, 369);
      await t.enterText(find.byKey(const Key('fb-text')), '사진 봐 주세요');
      await _tap(t, 'fb-send');
      for (var i = 0; i < 20 && sv.got.isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await t.pump();
      }
      final png = base64Decode(sv.got.values.single['photo'] as String);
      expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      await _settle(t);
    });

    testWidgets('쓰던 글이 있으면 나갈 때 묻는다', (t) async {
      _view(t, '폰세로');
      final app = (await t.runAsync(() => _app(_Server())))!;
      await t.pumpWidget(_host(app));
      await _settle(t);
      await _tap(t, 'go');
      await t.enterText(find.byKey(const Key('fb-text')), '쓰는 중');
      await t.pump();
      await t.tap(find.byType(BackButton));
      await _settle(t);
      expect(find.text('쓰던 글을 버릴까요?'), findsOneWidget);
      await t.tap(find.text('취소'));
      await _settle(t);
      expect(find.text('쓰는 중'), findsOneWidget);
    });

    testWidgets('로그인하지 않으면 보내는 화면을 열지 않는다', (t) async {
      _view(t, '폰세로');
      final app = (await t.runAsync(() => _app(_Server(), signedIn: false)))!;
      await t.pumpWidget(_host(app));
      await _settle(t);
      expect(find.byKey(const Key('auto-errors')), findsNothing);
      await _tap(t, 'go');
      expect(find.byType(FeedbackScreen), findsNothing);
      expect(find.text('로그인하면 보낼 수 있어요'), findsWidgets);
    });

    testWidgets('이름 없이 연 화면도 이름을 안다', (t) async {
      final trace = ScreenTrace();
      await t.pumpWidget(MaterialApp(navigatorObservers: [trace], home: const SizedBox()));
      expect(trace.current, '첫 화면');
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      final app = (await t.runAsync(() => _app(_Server())))!;
      nav.push(MaterialPageRoute<void>(builder: (_) => FeedbackDetailScreenProbe(app)));
      await t.pumpAndSettle();
      expect(trace.current, 'FeedbackDetailScreenProbe');
      nav.pop();
      await t.pumpAndSettle();
      expect(trace.current, '첫 화면');
    });

    for (final k in _sizes.keys) {
      testWidgets('넘치지 않는다 · $k', (t) async {
        if (_shots.isNotEmpty) await t.runAsync(_fonts);
        _view(t, k);
        final sv = _Server(), app = (await t.runAsync(() => _app(sv)))!;
        ErrorLog.instance.entries.addAll([_err('e_00000001', message: 'Null check operator used on a null value'), _err('e_00000002', n: 12, message: 'RangeError (index): Invalid value: Not in inclusive range 0..3')]);
        await t.pumpWidget(_host(app));
        await _settle(t);
        await _shot(t, '설정_$k');
        await _tap(t, 'go');
        await t.enterText(find.byKey(const Key('fb-text')), '지우개 버튼을 누른 채로 지우다가 펜을 떼면 갑자기 글씨가 써져요.');
        FocusManager.instance.primaryFocus?.unfocus();
        await _settle(t);
        await _shot(t, '쓰기_$k');
        await _tap(t, 'fb-photo');
        await _shot(t, '쓰기_사진_$k');
        await _tap(t, 'fb-errors-show');
        await _shot(t, '오류_$k');
        await t.tap(find.text('닫기'));
        await _settle(t);
        await _tap(t, 'fb-photo');
        await _tap(t, 'fb-send');
        sv.got.values.single
          ..['status'] = 'fixing'
          ..['replies'] = [{'text': '찾았어요. 다음 버전에서 고칠게요.', 'at': 1798300000000}];
        sv.fail = 0;
        unawaited(FeedbackService.of(app).submit(kind: FeedbackKind.book, text: '3단원 예제 4번 답이 해설과 달라요. 풀이 둘째 줄의 부호도 확인해 주세요.', info: _info));
        await _settle(t);
        await _tap(t, 'open-my-feedback');
        await _shot(t, '목록_끊김_$k');
        sv.fail = null;
        await t.tap(find.text('다시 불러오기'));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await _settle(t);
        await t.pump(const Duration(seconds: 5));
        await _settle(t);
        await _shot(t, '목록_$k');
        await t.tap(find.textContaining('지우개 버튼'));
        await _settle(t);
        expect(find.text('찾았어요. 다음 버전에서 고칠게요.'), findsOneWidget);
        await _shot(t, '답장_$k');
      });
    }
  });
}

class FeedbackDetailScreenProbe extends StatelessWidget {
  const FeedbackDetailScreenProbe(this.app, {super.key});
  final AppState app;
  @override
  Widget build(BuildContext context) => const SizedBox();
}
