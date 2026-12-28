// "AI 학습에 활용" 선택 동의와 고친 답 남기기 (가짜 서버). SHOTS=<폴더> 를 주면 그림도 남긴다:
//   flutter test --dart-define=SHOTS=<폴더> test/learning_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/learning_consent.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/screens/feedback_screen.dart' show appShotKey;
import 'package:study_app/screens/settings_screen.dart';
import 'package:study_app/screens/solve_screen.dart';
import 'package:study_app/screens/welcome_screen.dart';
import 'package:study_app/services/account_api.dart';
import 'package:study_app/services/learning.dart';
import 'package:study_app/widgets/problem_card.dart';
import 'support/turn.dart';

const _shots = String.fromEnvironment('SHOTS');
const _sizes = {'폰세로': Size(369, 905), '폰가로': Size(905, 369), '폴드세로': Size(707, 823), '폴드가로': Size(823, 707), '태블릿': Size(1480, 924)};

/// 서버의 계정 하나. [learning] 이 null 이면 이 기능을 모르는 옛 서버.
class _Server {
  _Server(this.learning, {this.role = 'student'});
  bool? learning;
  final String role;
  final List<Map<String, dynamic>> got = [];
  final List<int> sizes = [];
  int asked = 0, fail = 0;
  bool down = false;
  final List<(bool, int)> said = [];
}

class _Api implements AccountApi {
  _Api(this.sv);
  final _Server sv;

  MeInfo get _me => MeInfo.fromJson({
        'user': {'id': 'u_1', 'loginId': 'gildong99', 'role': sv.role, 'name': '홍길동'},
        if (sv.learning != null) 'learning': {'on': sv.learning, 'version': 1, 'at': 1},
      });
  void _net() {
    if (sv.down) throw const ApiError('서버에 연결할 수 없어요');
  }

  @override
  Future<MeInfo> me() async {
    _net();
    sv.asked++;
    return _me;
  }

  @override
  Future<MeInfo> setLearning(bool on, int version) async {
    _net();
    sv.said.add((on, version));
    sv.learning = on;
    if (!on) sv.got.clear();
    return _me;
  }

  @override
  Future<void> sendLearning(List<Object?> items) async {
    _net();
    if (sv.fail != 0) throw ApiError('거절', sv.fail);
    if (sv.learning != true) throw const ApiError('동의', 403);
    sv.sizes.add(items.length);
    sv.got.addAll([for (final i in items) (jsonDecode(jsonEncode(i)) as Map).cast<String, dynamic>()]);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<AppState> _app(_Server sv, {MemoryStorage? storage, bool signedIn = true, bool? known}) async {
  final st = storage ?? MemoryStorage();
  final learning = known ?? sv.learning;
  st.data['profiles.json'] = jsonEncode({
    'current': 'p1', 'offline': !signedIn,
    'list': [
      {
        'id': 'p1', 'name': '홍길동', 'color': 0xFF2F6BFF, 'createdAt': 1,
        if (signedIn)
          'account': {
            'server': 'http://127.0.0.1:1', 'token': 't', 'userId': 'u_1', 'loginId': 'gildong99', 'role': sv.role, 'name': '홍길동',
            if (learning != null) 'learning': learning,
          },
      }
    ],
  });
  final a = AppState(storage: st, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false, accountApi: (_) => _Api(sv));
  await a.init();
  return a;
}

List<Map<String, dynamic>> _queued(AppState app) => [
      for (final e in (app.storage as MemoryStorage).data.entries)
        if (e.key.contains('/learning/')) (jsonDecode(e.value) as Map)['item'] as Map<String, dynamic>
    ];

Problem _p(String id) => Problem.fromJson(
    {'id': id, 'stem': '지어낸 문제 글입니다. 값을 구하시오.', 'answer': '3/8', 'points': 3, 'unit': '1단원', 'topic': '유형 하나'},
    subjectId: 'em1', subjectName: '공업수학1');

AnswerRead _read([String id = 's']) => AnswerRead(sig: id, width: 200, height: 60, cands: const ['3', '8'], strokes: [
      InkStroke(id: id, tool: InkTool.pen, color: 0xFF000000, width: 3, startedAt: 500, points: const [InkPoint(1.23, 2, .5, 0), InkPoint(5, 9, .61234, 12)]),
    ]);

Future<void> _addN(AppState app, int n, {int from = 0}) async {
  for (var i = from; i < from + n; i++) {
    final a = Attempt(id: 'att_${1000 + i}', problemId: 'x', baseId: 'x', subjectId: 'em1', unit: 'u', topic: 't', answer: '3', expected: '3/8', correct: false,
        timeMs: 1, at: 1000000 + i, mode: 'practice', hasInk: true);
    await LearningService.of(app).add(_p('x'), a, _read());
  }
}

// ---------------------------------------------------------------- 화면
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
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 300));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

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
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.light(), home: child),
      ),
    );

Future<AppState> _solve(WidgetTester t, _Server sv, List<Problem> ps, {String mode = 'practice', bool signedIn = true}) async {
  _view(t, _sizes['태블릿']!);
  addTearDown(() => SolveScreen.recognizerForTest = null);
  final app = (await t.runAsync(() async {
    while (InkCanvas.penBusy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return _app(sv, signedIn: signedIn);
  }))!;
  await t.pumpWidget(_host(app, SolveScreen(title: '시험용', problems: ps, mode: mode)));
  await _settle(t);
  return app;
}

/// 답칸에 한 획 쓰고 읽을 때까지 기다린다.
Future<void> _write(WidgetTester t, {double dx = 30}) async {
  final box = t.widget<ProblemSheet>(find.byType(ProblemSheet)).keys.answerRect!;
  final c = t.state<InkCanvasState>(find.byType(InkCanvas));
  final origin = t.getTopLeft(find.byType(InkCanvas)), zero = c.toPage(Offset.zero);
  Offset at(int i) => origin + (box.topLeft + Offset(dx + i * 3, 12 + i * 4) - zero) * c.scale;
  final g = await t.startGesture(at(0), kind: PointerDeviceKind.stylus);
  for (var i = 1; i < 10; i++) {
    await g.moveTo(at(i));
  }
  await g.up();
  await t.pump(const Duration(seconds: 1));
  await _settle(t);
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600))); // 손바닥 막기
}

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pump();
  await t.tap(find.byKey(Key(key)), warnIfMissed: false);
  await _settle(t);
}

Future<void> _close(WidgetTester t, AppState app) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 5));
  app.dispose();
}

void main() {
  setUpAll(_fonts);

  group('남기기', () {
    testWidgets('켜지 않으면 아무것도 남지 않는다 (꺼짐 · 옛 서버 · 로그인 없음 · 선생님)', (t) async {
      for (final (sv, signedIn) in [(_Server(false), true), (_Server(null), true), (_Server(true), false), (_Server(true, role: 'teacher'), true)]) {
        SolveScreen.recognizerForTest = (_, __) async => ['3/8'];
        final app = await _solve(t, sv, [_p('a')], signedIn: signedIn);
        await _write(t);
        await _tap(t, 'submit');
        expect(app.attempts.single.correct, isTrue);
        await t.runAsync(() => LearningService.of(app).flush());
        expect(_queued(app), isEmpty);
        expect(sv.got, isEmpty);
        await _close(t, app);
      }
    });

    testWidgets('읽은 그대로: 처음 읽은 것과 낸 답, 답칸 안의 획만', (t) async {
      SolveScreen.recognizerForTest = (_, __) async => ['3/8', '8/3'];
      final app = await _solve(t, _Server(true), [_p('a')]);
      final box = t.widget<ProblemSheet>(find.byType(ProblemSheet)).keys.answerRect!;
      // 풀이 공간에 쓴 것
      final c = t.state<InkCanvasState>(find.byType(InkCanvas)).c;
      c.load(InkDocument(strokes: [
        InkStroke(id: '풀이', tool: InkTool.pen, color: 0xFF000000, width: 3, startedAt: 0, points: const [InkPoint(700, 300, .5, 0), InkPoint(720, 320, .5, 9)])
      ]));
      await _write(t);
      await _tap(t, 'submit');
      final x = _queued(app).single;
      final a = app.attempts.single;
      expect(x.keys.toSet(), {'id', 'at', 'pid', 'sub', 'unit', 'topic', 'mode', 'box', 'strokes', 'cands', 'answer', 'how', 'ok', 'build'});
      expect((x['id'], x['pid'], x['sub'], x['unit'], x['topic'], x['mode']), (a.id, 'a', 'em1', '1단원', '유형 하나', 'practice'));
      expect((x['how'], x['answer'], x['ok'], '${x['cands']}'), ('kept', '3/8', true, '[3/8, 8/3]'));
      expect((x['box'] as List).first, closeTo(box.width, .1));
      final points = ((x['strokes'] as List).single as Map)['points'] as List;
      expect(points.first[0], closeTo(30, 1.5), reason: '답칸 왼쪽 위에서 잰 자리');
      expect(points.first[1], closeTo(12, 1.5));
      expect(points.first.length, 4);
      expect(jsonEncode(x), isNot(contains('지어낸')));
      await _close(t, app);
    });

    testWidgets('후보에서 고름과 직접 고침 — 처음 읽은 것이 그대로 남는다', (t) async {
      SolveScreen.recognizerForTest = (_, __) async => ['8/3', '3/8'];
      var app = await _solve(t, _Server(true), [_p('a')]);
      await _write(t);
      await _tap(t, 'cand-0');
      await _tap(t, 'submit');
      expect((_queued(app).single['how'], _queued(app).single['answer'], '${_queued(app).single['cands']}', _queued(app).single['ok']), ('picked', '3/8', '[8/3, 3/8]', true));
      await _close(t, app);

      SolveScreen.recognizerForTest = (_, __) async => []; // 하나도 못 읽었다
      app = await _solve(t, _Server(true), [_p('b')]);
      await _write(t);
      await _tap(t, 'answer-edit');
      await _tap(t, 'key-3');
      await _tap(t, 'keypad-grade');
      expect(app.attempts.single.answer, '3');
      expect((_queued(app).single['how'], _queued(app).single['answer'], '${_queued(app).single['cands']}', _queued(app).single['ok']), ('typed', '3', '[]', false));
      await _close(t, app);
    });

    testWidgets('필기 없이 키패드로만 답하면 남기지 않는다', (t) async {
      final app = await _solve(t, _Server(true), [_p('a')]);
      await _tap(t, 'answer-edit');
      await _tap(t, 'key-3');
      await _tap(t, 'keypad-grade');
      expect(app.attempts, hasLength(1));
      expect(_queued(app), isEmpty);
      await _close(t, app);
    });

    testWidgets('시험은 끝나고 채점할 때 문제마다 하나씩', (t) async {
      SolveScreen.recognizerForTest = (p, _) async => p.id == 'a' ? ['8', '3'] : ['3/8'];
      final app = await _solve(t, _Server(true), [_p('a'), _p('b')], mode: 'exam');
      await _write(t);
      await _tap(t, 'cand-0');
      expect(_queued(app), isEmpty);
      await tapTurn(t, 'next');
      await _write(t);
      await t.tap(find.textContaining('시험 종료').first, warnIfMissed: false);
      await _settle(t);
      await _tap(t, 'exam-finish-ok');
      await _settle(t);
      final got = {for (final x in _queued(app)) x['pid']: (x['how'], x['answer'], x['mode'], (x['strokes'] as List).length)};
      expect(got, {'a': ('picked', '3', 'exam', 1), 'b': ('kept', '3/8', 'exam', 1)});
      await _close(t, app);
    });
  });

  group('보내기', () {
    test('작은 묶음으로 보내고, 보내기 직전에 동의를 다시 본다', () async {
      final sv = _Server(true);
      final app = await _app(sv);
      await _addN(app, 23);
      sv.asked = 0;
      await LearningService.of(app).flush();
      expect(sv.asked, 1);
      expect(sv.sizes, [10, 10, 3]);
      expect(sv.got.map((x) => x['id']).toSet(), hasLength(23));
      expect(_queued(app), isEmpty);
      await LearningService.of(app).flush();
      expect(sv.asked, 1, reason: '보낼 것이 없으면 묻지도 않는다');
      expect(sv.got.first['strokes'], [
        {'at': 0, 'points': [[1.2, 2.0, .5, 0], [5.0, 9.0, .612, 12]]}
      ]);
    });

    test('끊기면 두었다가 다음에. 앱을 다시 켜도 남아 있다', () async {
      final sv = _Server(true);
      final app = await _app(sv);
      await _addN(app, 3);
      for (final fail in [503, 429, 401]) {
        sv.fail = fail;
        await LearningService.of(app).flush();
        expect(_queued(app), hasLength(3), reason: '$fail');
      }
      sv
        ..fail = 0
        ..down = true;
      await LearningService.of(app).flush();
      expect(_queued(app), hasLength(3));
      sv.down = false;
      final again = await _app(sv, storage: app.storage as MemoryStorage);
      await LearningService.of(again).flush();
      expect(sv.got, hasLength(3));
      expect(_queued(again), isEmpty);
    });

    test('줄은 300건까지, 오래된 것부터 버린다. 서버가 못 받는 것은 다시 보내지 않는다', () async {
      final sv = _Server(true);
      final app = await _app(sv);
      await _addN(app, 305);
      final ids = _queued(app).map((x) => x['id']).toSet();
      expect(ids, hasLength(300));
      expect(ids.contains('att_1004'), isFalse);
      expect(ids.contains('att_1005') && ids.contains('att_1304'), isTrue);
      sv.fail = 413;
      await LearningService.of(app).flush();
      expect(_queued(app), isEmpty);
    });

    test('거두면 서버와 이 기기에서 지우고, 다른 기기에서 거둔 것도 따라간다', () async {
      final sv = _Server(true);
      final app = await _app(sv);
      await _addN(app, 2);
      await LearningService.of(app).flush();
      sv.down = true;
      await _addN(app, 2, from: 10);
      await expectLater(LearningService.of(app).set(false), throwsA(isA<ApiError>()));
      expect(app.learningOn, isTrue, reason: '서버가 못 들었으면 꺼진 척하지 않는다');
      sv.down = false;
      await LearningService.of(app).set(false);
      expect((sv.got.length, _queued(app).length, app.learningOn), (0, 0, false));
      expect(sv.said, [(false, LearningConsent.version)]);
      await _addN(app, 1, from: 20);
      expect(_queued(app), isEmpty);
      final saved = jsonDecode((app.storage as MemoryStorage).data['profiles.json']!) as Map;
      expect(((saved['list'] as List).single as Map)['account']['learning'], isFalse);

      await LearningService.of(app).set(true);
      await _addN(app, 2, from: 30);
      sv.learning = false; // 다른 기기에서 껐다
      await LearningService.of(app).flush();
      expect((sv.got.length, _queued(app).length, app.learningOn), (0, 0, false));
    });

    test('기록을 초기화하면 안 보낸 것도 지운다', () async {
      final app = await _app(_Server(true));
      await _addN(app, 2);
      await app.resetRecords();
      expect(_queued(app), isEmpty);
      expect(app.learningOn, isTrue);
    });

    test('가입할 때 켠 것만 문구 판과 함께 보내고, 모르는 서버면 null', () async {
      HttpOverrides.global = null;
      final bodies = <Map<String, dynamic>>[];
      final srv = await HttpServer.bind('127.0.0.1', 0);
      srv.listen((q) async {
        bodies.add(jsonDecode(await utf8.decoder.bind(q).join()) as Map<String, dynamic>);
        q.response.write(jsonEncode({
          'token': 't', 'user': {'id': 'u', 'role': 'student'},
          if (bodies.length == 1) 'learning': {'on': true, 'version': 1, 'at': 5},
        }));
        await q.response.close();
      });
      final api = AccountApi('http://127.0.0.1:${srv.port}');
      final (_, on) = await api.signup(role: 'student', loginId: 'a', password: 'b', name: 'c', learningVersion: LearningConsent.version);
      final (_, old) = await api.signup(role: 'student', loginId: 'a', password: 'b', name: 'c');
      expect(bodies[0]['learning'], {'on': true, 'version': LearningConsent.version});
      expect(bodies[1].containsKey('learning'), isFalse);
      expect((on.learning, old.learning), (true, null));
      expect(Account.fromJson({'token': 't', 'userId': 'u'})!.learning, isNull, reason: '예전에 저장한 계정');
      await srv.close(force: true);
    });
  });

  for (final MapEntry(key: name, value: size) in _sizes.entries) {
    testWidgets('가입 화면: 꺼진 채로 있고, 넘침이 없다 ($name)', (t) async {
      _view(t, size);
      final app = (await t.runAsync(() => _app(_Server(null), signedIn: false)))!;
      await t.pumpWidget(_host(app, const WelcomeScreen()));
      await _settle(t);
      await _tap(t, 'welcome-teacher');
      expect(find.byKey(const Key('auth-learning')), findsNothing);
      await _tap(t, 'welcome-back');
      await _tap(t, 'welcome-student');
      final box = find.byKey(const Key('auth-learning'));
      expect(t.widget<Checkbox>(box).value, isFalse);
      expect(find.text(LearningConsent.signup), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('auth-submit')));
      await _settle(t);
      expect(t.widget<FilledButton>(find.byKey(const Key('auth-submit'))).onPressed, isNotNull);
      await _shot(t, '가입_$name');
      await t.ensureVisible(find.byKey(const Key('auth-learning-more')));
      await t.pump();
      await _tap(t, 'auth-learning-more');
      for (final (k, v) in LearningConsent.details) {
        expect(find.text(k), findsOneWidget);
        expect(find.text(v), findsOneWidget);
      }
      await _shot(t, '자세히_$name');
      await t.tap(find.text('확인'));
      await _settle(t);
      expect(t.widget<Checkbox>(box).value, isFalse, reason: '읽기만 해서는 켜지지 않는다');
      await _tap(t, 'auth-learning');
      expect(t.widget<Checkbox>(box).value, isTrue);
      await _tap(t, 'auth-tab-login');
      expect(box, findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('설정: 읽고 켜고, 물어보고 끈다 ($name)', (t) async {
      _view(t, size);
      final sv = _Server(false);
      final app = (await t.runAsync(() => _app(sv)))!;
      await t.pumpWidget(_host(app, const Scaffold(body: SafeArea(child: SettingsScreen()))));
      await _settle(t);
      final sw = find.byKey(const Key('learning-switch'));
      bool on() => t.widget<Switch>(sw).value;
      expect(on(), isFalse);
      await Scrollable.ensureVisible(t.element(sw), alignment: .4);
      await _settle(t);
      await _shot(t, '설정_$name');
      await _tap(t, 'learning-switch');
      await t.tap(find.text('취소'));
      await _settle(t);
      expect((on(), sv.said.length), (false, 0));
      await _tap(t, 'learning-switch');
      await _shot(t, '켜기_$name');
      await _tap(t, 'learning-agree');
      expect((on(), sv.said.single), (true, (true, LearningConsent.version)));
      await t.runAsync(() => _addN(app, 2));
      expect(_queued(app), hasLength(2));
      await _tap(t, 'learning-switch');
      await _shot(t, '끄기_$name');
      await _tap(t, 'learning-off');
      expect((on(), _queued(app).length, sv.said.last), (false, 0, (false, LearningConsent.version)));
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('옛 서버 · 선생님 · 로그인 없음: 설정에 보이지 않는다. 인터넷이 끊겼으면 그대로 두고 알린다', (t) async {
    _view(t, _sizes['태블릿']!);
    for (final (sv, signedIn) in [(_Server(null), true), (_Server(true, role: 'teacher'), true), (_Server(true), false)]) {
      final app = (await t.runAsync(() => _app(sv, signedIn: signedIn)))!;
      await t.pumpWidget(_host(app, const Scaffold(body: SettingsScreen())));
      await _settle(t);
      expect(find.byKey(const Key('learning-switch')), findsNothing);
      expect(find.byKey(const Key('learning-more')), findsNothing);
      await t.pumpWidget(const SizedBox());
    }
    final sv = _Server(true);
    final app = (await t.runAsync(() => _app(sv)))!;
    await t.pumpWidget(_host(app, const Scaffold(body: SettingsScreen())));
    await _settle(t);
    sv.down = true;
    await t.ensureVisible(find.byKey(const Key('learning-switch')));
    await _tap(t, 'learning-switch');
    await _tap(t, 'learning-off');
    expect(find.text('인터넷에 연결한 뒤 다시 꺼 주세요'), findsOneWidget);
    expect(t.widget<Switch>(find.byKey(const Key('learning-switch'))).value, isTrue);
    await t.pump(const Duration(seconds: 5));
  });
}
