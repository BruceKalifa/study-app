import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/home_line.dart';
import 'package:study_app/app/records.dart';
import 'package:study_app/app/school_look.dart';
import 'package:study_app/app/school_words.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/main.dart';
import 'package:study_app/screens/dashboard_screen.dart';
import 'package:study_app/screens/home_shell.dart';
import 'package:study_app/widgets/common.dart';
import 'package:study_app/widgets/logo.dart';
import 'package:study_app/widgets/track_picker.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

Future<AppState> _state(MemoryStorage storage, {List<String>? grades}) async {
  final s = AppState(storage: storage, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
  await s.init();
  s.useOffline();
  if (grades != null) {
    s.completeOnboarding(name: '선주', grade: grades.first, grades: grades, courses: const [], workbooks: const []);
  }
  return s;
}

SchoolLook _lookOn(WidgetTester t, Finder f) => SchoolLook.of(t.element(f));

void main() {
  group('색 묶음', () {
    test('학교 이름은 모두 앱의 학교 목록에 있고, 목록의 모든 학교가 처리된다', () {
      expect(SchoolLook.known.toSet().difference(kUniversities.toSet()), isEmpty);
      final plain = [for (final u in kUniversities) if (SchoolLook.forSchool(u) == SchoolLook.base) u];
      expect(plain, containsAll(['동국대', '한국항공대', 'DGIST']), reason: '상징색을 확인하지 못한 학교는 기본 파랑');
      expect(plain.length + SchoolLook.known.length, kUniversities.length);
    });

    test('강조색은 흰 바탕·옅은 면·메뉴·고른 칸 어디서나 읽힌다 (4.5 이상)', () {
      for (final u in kUniversities) {
        final k = SchoolLook.forSchool(u);
        for (final bg in [Colors.white, k.soft, k.menu, k.selected]) {
          expect(contrast(k.accent, bg), greaterThanOrEqualTo(4.5), reason: '$u 강조색');
          expect(contrast(k.picked, bg), greaterThanOrEqualTo(4.5), reason: '$u 고른 글자');
          expect(contrast(AppColors.inkSoft, bg), greaterThanOrEqualTo(4.5), reason: '$u 보통 글자');
        }
        // 넓은 면은 옅게만 칠한다
        expect(k.soft.computeLuminance(), greaterThan(0.85), reason: u);
        expect(k.menu.computeLuminance(), greaterThan(0.9), reason: u);
      }
    });

    test('빨강·초록 계열도 오답·정답 색보다 뚜렷이 어둡다', () {
      for (final u in SchoolLook.known) {
        final h = HSLColor.fromColor(SchoolLook.forSchool(u).accent).hue;
        final l = SchoolLook.forSchool(u).accent.computeLuminance();
        if (h < 25 || h > 320) expect(l, lessThan(AppColors.wrong.computeLuminance() / 2), reason: u);
        if (h > 90 && h < 170) expect(l, lessThan(AppColors.correct.computeLuminance() / 2), reason: u);
      }
    });

    test('여러 개를 고르면 첫 학교, 학교가 없으면 기본', () {
      expect(SchoolLook.forGrades(['편입', '고려대', '연세대']), SchoolLook.forSchool('고려대'));
      expect(SchoolLook.forGrades([kUnivGeneric, '취준']), SchoolLook.base);
      expect(SchoolLook.forGrades(const []), SchoolLook.base);
      expect(SchoolLook.forSchool('없는 학교'), SchoolLook.base);
    });

    test('기본 색은 전과 똑같다', () {
      expect(SchoolLook.base.accent, AppColors.accent);
      expect(SchoolLook.base.soft, AppColors.panel);
      expect(SchoolLook.base.selected, AppColors.paperDeep);
      expect(SchoolLook.base.picked, AppColors.ink);
      expect(AppTheme.light().extension<SchoolLook>(), SchoolLook.base);
    });
  });

  test('"학교 색 쓰기" 는 저장되고, 옛 기록은 켜짐으로 읽는다', () async {
    expect(AppSettings.fromJson(const {}).schoolColors, isTrue);
    expect(AppSettings.fromJson((jsonDecode(jsonEncode(AppSettings(schoolColors: false).toJson())) as Map).cast()).schoolColors,
        isFalse);

    final disk = MemoryStorage();
    final a = await _state(disk, grades: ['고려대']);
    expect(SchoolLook.forApp(a), SchoolLook.forSchool('고려대'));
    a.updateSettings((s) => s.schoolColors = false);
    expect(SchoolLook.forApp(a), SchoolLook.base);
    expect(SchoolLook.forApp(a, grades: ['연세대']), SchoolLook.base);
    await a.saveNow();
    final b = await _state(disk);
    expect(b.learner.grades, ['고려대']);
    expect(SchoolLook.forApp(b), SchoolLook.base);
    b.updateSettings((s) => s.schoolColors = true);
    expect(SchoolLook.forApp(b), SchoolLook.forSchool('고려대'));
  });

  testWidgets('학교를 바꾸면 앱 색이 바뀌고, 끄면 기본으로 돌아온다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1480, 924);
    addTearDown(t.view.reset);
    final s = (await t.runAsync(() => _state(MemoryStorage(), grades: ['고려대'])))!;
    await t.pumpWidget(PulinoteApp(state: s));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byType(LogoWord), findsOneWidget, reason: '옆 메뉴 맨 위에만');
    expect(find.byType(LogoMark), findsNothing);
    expect(_lookOn(t, find.byType(FocusPanel)), SchoolLook.forSchool('고려대'));

    s.updateLearner((l) => l.setGrades(['이화여대', '고려대']));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    final mid = _lookOn(t, find.byType(FocusPanel)).accent;
    expect(mid, isNot(SchoolLook.forSchool('고려대').accent), reason: '부드럽게 넘어가는 중');
    expect(mid, isNot(SchoolLook.forSchool('이화여대').accent));
    await t.pump(const Duration(milliseconds: 300));
    expect(_lookOn(t, find.byType(FocusPanel)).accent, SchoolLook.forSchool('이화여대').accent);

    s.updateSettings((x) => x.schoolColors = false);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(_lookOn(t, find.byType(FocusPanel)).accent, AppColors.accent);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 90));
  });

  testWidgets('폰 세로는 홈 맨 위에 글자 로고, 가입 중 학교를 고르면 색이 바로 바뀐다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(369, 905);
    addTearDown(t.view.reset);
    final s = (await t.runAsync(() => _state(MemoryStorage())))!;
    await t.pumpWidget(PulinoteApp(state: s));
    await t.pump(const Duration(milliseconds: 400));
    expect(_lookOn(t, find.byType(TrackPicker)).accent, AppColors.accent);
    final picker = t.widget<TrackPicker>(find.byType(TrackPicker));
    picker.grades
      ..clear()
      ..add('고려대');
    picker.onChanged();
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(_lookOn(t, find.byType(TrackPicker)).accent, SchoolLook.forSchool('고려대').accent);

    s.completeOnboarding(name: '선주', grade: '고려대', grades: ['고려대'], courses: const [], workbooks: const []);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(LogoWord), findsOneWidget);
    expect(find.byKey(const Key('home-hello')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 90));
  });

  testWidgets('구호는 폰 세로·가로 어디서도 잘리지 않고, 가로에서는 날짜 줄 높이를 넘지 않는다', (t) async {
    await t.runAsync(() async {
      for (final f in jsonDecode(await rootBundle.loadString('FontManifest.json')) as List) {
        final loader = FontLoader((f as Map)['family'] as String);
        for (final x in f['fonts'] as List) {
          loader.addFont(rootBundle.load((x as Map)['asset'] as String));
        }
        await loader.load();
      }
    });
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = (await t.runAsync(() => _state(MemoryStorage(), grades: ['한양대'])))!;
    // 시험 날짜가 있을 때가 가장 좁다
    s.updateLearner((l) => l
      ..examName = '미분적분학 중간고사'
      ..examDate = DateTime.now().add(const Duration(days: 120)).millisecondsSinceEpoch);
    for (final size in const [Size(369, 905), Size(905, 369), Size(844, 390), Size(360, 780)]) {
      t.view.physicalSize = size;
      await t.pumpWidget(PulinoteApp(state: s));
      await t.pump(const Duration(milliseconds: 400));
      expect(t.takeException(), isNull);
      final hello = find.byType(HomeHello);
      final one = t.widget<HomeHello>(hello).oneLine;
      expect(one, size.width > size.height);
      final width = t.renderObject<RenderBox>(hello).constraints.maxWidth;
      await t.pumpWidget(const SizedBox());
      for (final MapEntry(:key, :value) in kSchoolWords.entries) {
        await t.pumpWidget(MaterialApp(
            theme: AppTheme.light(),
            home: Material(
                child: SingleChildScrollView(
                    child: Column(children: [
              for (final w in value) SizedBox(width: width, child: HomeHello(HomeLine('아침 공부 시간이에요', w), oneLine: one)),
            ])))));
        for (final p in t.renderObjectList<RenderParagraph>(find.descendant(of: hello, matching: find.byType(RichText)))) {
          expect(p.didExceedMaxLines, isFalse, reason: '$key $size $width ${p.text.toPlainText()}');
          if (one) expect(p.size.height, lessThanOrEqualTo(44), reason: '$key ${p.text.toPlainText()}');
        }
      }
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 90));
  });

  group('홈 인사', () {
    DateTime at(int day, int hour) => DateTime(2026, 12, 1 + day, hour, 30);
    const hours = [6, 12, 18, 23];
    List<SchoolWord> words(int n) => [for (var i = 0; i < n; i++) SchoolWord('구호$i', from: '학과$i')];
    List<String?> dayOf(List<SchoolWord> w, int d) =>
        [for (final h in hours) HomeLine.at(at(d, h), ['한양대'], words: {'한양대': w}).word?.text];

    test('시간대 네 가지, 자정을 넘긴 밤은 전날 밤과 같다', () {
      expect([for (final h in [4, 5, 10, 11, 16, 17, 21, 22, 0]) HomeLine.partOf(h)], [3, 0, 0, 1, 1, 2, 2, 3, 3]);
      final hello = {for (final h in hours) HomeLine.at(at(0, h), const []).greeting};
      expect(hello, hasLength(4));
      final w = {'한양대': words(9)};
      final night = HomeLine.at(at(0, 23), ['한양대'], words: w), after = HomeLine.at(at(1, 2), ['한양대'], words: w);
      expect(after.word!.text, night.word!.text);
      expect(after.greeting, night.greeting);
    });

    void turns(List<SchoolWord> w, String name) {
      String? last;
      final all = {for (final x in w) x.text};
      final need = (w.length / 4).ceil();
      final days = [for (var d = 0; d < 40 + need * 2; d++) dayOf(w, d)];
      for (var d = 0; d < 40; d++) {
        final today = days[d], next = days[d + 1];
        expect(today.toSet(), hasLength(4), reason: '$name $d일');
        expect(today.first, isNot(last), reason: '$name $d일 아침이 어젯밤과 같다');
        for (var p = 0; p < 4; p++) {
          expect(next[p], isNot(today[p]), reason: '$name $d일 $p');
        }
        last = today.last;
        // 어느 날부터 세어도 길어야 두 바퀴(한 바퀴 = 개수 / 4 일) 안에 빠짐없이 나온다
        expect({for (var k = 0; k < need * 2; k++) ...days[d + k]}, all, reason: '$name $d일부터');
      }
    }

    test('하루 네 번이 겹치지 않고, 날마다 바뀌고, 며칠이면 빠짐없이 나온다', () {
      for (var n = 4; n <= 70; n++) {
        turns(words(n), '$n개');
      }
      for (final MapEntry(:key, :value) in kSchoolWords.entries) {
        if (value.length >= 4) turns(value, key);
      }
    });

    test('같은 시간대 안에서는 언제 다시 그려도 같다', () {
      for (final span in const [[5, 10], [11, 16], [17, 21], [22, 23]]) {
        final lines = {
          for (var h = span.first; h <= span.last; h++)
            for (final m in [0, 29, 59]) HomeLine.at(DateTime(2026, 12, 28, h, m), ['한양대']).word?.text,
        };
        expect(lines, hasLength(1));
      }
    });

    test('네 개보다 적으면 인사만 나오는 때를 둔다', () {
      for (var n = 1; n < 4; n++) {
        for (var d = 0; d < 12; d++) {
          final today = dayOf(words(n), d).nonNulls.toList();
          expect(today, hasLength(n));
          expect(today.toSet(), hasLength(n));
        }
      }
    });

    test('문구가 없는 학교는 인사만', () {
      for (final h in hours) {
        final line = HomeLine.at(at(0, h), ['한국항공대'], words: const {});
        expect(line.word, isNull);
        expect(line.greeting, isNotEmpty);
      }
      expect(HomeLine.at(at(0, 6), ['편입']).word, isNull);
    });

    test('들어 있는 자료: 학교 이름이 맞고, 한양대 공과대학 구호가 있다', () {
      expect(kSchoolWords.keys.toSet().difference(kUniversities.toSet()), isEmpty);
      expect(kSchoolWords['한양대']!.any((w) => w.text == '애국한양 선봉공대' && w.from == '공과대학'), isTrue);
      for (final w in kSchoolWords.values.expand((l) => l)) {
        expect(w.text.trim(), isNotEmpty);
        expect(w.text, isNot(contains('공식')));
        expect(w.from, isNot(contains('(')));
      }
    });
  });
}
