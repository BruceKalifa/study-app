// 필기 도구 판: 막대 끌기, 펜 고르기, 색 만들기, 저장, 도구줄이 옮겨 갈 때.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/ink/ink_model.dart';
import 'package:study_app/ink/ink_rail.dart';
import 'package:study_app/ink/ink_toolbar.dart';

final _axis = ValueNotifier(Axis.vertical);
final _canvas = GlobalKey<InkCanvasState>();

Finder _k(String k) => find.byKey(Key(k));
Future<void> _tap(WidgetTester t, String k) async {
  await t.tap(_k(k));
  await t.pump(const Duration(milliseconds: 300));
}

/// 손바닥 막기(실제 시계 450ms)가 풀릴 때까지.
Future<void> _rest(WidgetTester t) => t.runAsync(() async {
      while (InkCanvas.penBusy) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });

Future<InkController> _rail(WidgetTester t, {Size size = const Size(823, 707), InkSettings? settings, VoidCallback? onSaved}) async {
  await _rest(t);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  _axis.value = Axis.vertical;
  final c = InkController(settings: settings);
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.light(),
    home: Scaffold(
      body: ValueListenableBuilder(
        valueListenable: _axis,
        builder: (context, axis, _) => InkSideTools(
          controller: c,
          axis: axis,
          onSettingsChanged: onSaved ?? () {},
          child: InkCanvas(key: _canvas, controller: c),
        ),
      ),
    ),
  ));
  await t.pump(const Duration(milliseconds: 300));
  return c;
}

Future<void> _write(WidgetTester t, Offset at) async {
  final g = await t.startGesture(at, kind: PointerDeviceKind.stylus);
  for (var i = 1; i < 10; i++) {
    await g.moveTo(at + Offset(i * 5, (i % 3) * 6));
  }
  await g.up();
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('지우개: 막대를 끌면 바로 커지고, 저장은 손을 뗄 때 한 번', (tester) async {
    var saved = 0;
    final c = await _rail(tester, onSaved: () => saved++);
    await _tap(tester, 'rail-eraser');
    await _tap(tester, 'rail-eraser');
    final bar = tester.getRect(_k('panel-slider'));
    expect(bar.height, greaterThanOrEqualTo(44));

    // 대기만 해도 그 값, 끄는 동안에도 계속 따라온다
    final g = await tester.startGesture(bar.centerLeft + const Offset(1, 0));
    expect(c.settings.eraserSize, InkSettings.eraserMin);
    await g.moveTo(bar.center);
    await tester.pump();
    expect(c.settings.eraserSize, closeTo((InkSettings.eraserMin + InkSettings.eraserMax) / 2, .5));
    await g.moveTo(bar.centerRight + const Offset(200, 90)); // 막대를 벗어나도 놓치지 않는다
    expect(c.settings.eraserSize, InkSettings.eraserMax);
    expect(saved, 0);
    await g.up();
    expect(saved, 1);
    expect(tester.getSize(_k('eraser-preview')).height, greaterThanOrEqualTo(InkSettings.eraserMax),
        reason: '가장 큰 동그라미도 실제 크기로 보인다');

    await _tap(tester, 'panel-width-12.0');
    expect(c.settings.eraserSize, 12);
    await _tap(tester, 'panel-width-48.0');
    expect(c.settings.eraserSize, 48);
    expect(saved, 3);
    expect(_k('rail-panel'), findsOneWidget, reason: '고르는 동안 판은 열려 있다');
  });

  testWidgets('막 쓰고 난 손바닥은 막대를 움직이지 못하고, 펜은 움직인다', (tester) async {
    final c = await _rail(tester);
    await _tap(tester, 'rail-eraser');
    final before = c.settings.eraserSize;
    await _write(tester, tester.getTopLeft(find.byType(InkCanvas)) + const Offset(60, 400));
    await tester.tap(_k('rail-eraser'), kind: PointerDeviceKind.stylus); // 펜으로 판을 열고
    await tester.pump();
    final bar = tester.getRect(_k('panel-slider'));
    expect(InkCanvas.penBusy, isTrue);
    await tester.tapAt(bar.center); // 손이 스친다
    expect(c.settings.eraserSize, before);
    await tester.tapAt(bar.center, kind: PointerDeviceKind.stylus);
    expect(c.settings.eraserSize, closeTo(52, .5));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('펜 다섯 종류: 고르면 굵기가 그 펜의 것으로 돌아오고 그 펜으로 써진다', (tester) async {
    final c = await _rail(tester);
    final s = c.settings;
    await _tap(tester, 'rail-pen');
    for (final k in PenKind.values) {
      final r = tester.getRect(_k('panel-pen-${k.name}'));
      expect(r.width, greaterThanOrEqualTo(44));
      expect(r.height, greaterThanOrEqualTo(44));
      expect(find.text(penName(k)), findsOneWidget);
      await _tap(tester, 'panel-pen-${k.name}');
      expect(s.penKind, k);
      expect(s.penWidth, InkSettings.defaultPenWidths[k]);
      expect(_k('panel-width-${s.penWidth}'), findsOneWidget, reason: '처음 굵기가 아이콘에 있다');
    }
    await _tap(tester, 'panel-pen-brush');
    await _tap(tester, 'panel-width-11.0');
    await _tap(tester, 'panel-pen-pencil');
    expect(s.penWidth, 2.8);
    final bar = tester.getRect(_k('panel-slider'));
    await tester.tapAt(bar.center);
    await tester.pump();
    expect(s.penWidth, inInclusiveRange(4, 9));
    await _tap(tester, 'panel-pen-brush');
    expect(s.penWidth, 11);

    // 판이 열린 채 펜을 대면 닫히고, 그 획이 그대로 써진다
    await _write(tester, tester.getTopLeft(find.byType(InkCanvas)) + const Offset(60, 300));
    expect(_k('rail-panel'), findsNothing);
    expect(c.strokes.single.pen, PenKind.brush);
    expect(c.strokes.single.width, 11);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('색 만들기: 만들면 바로 쓰이고 맨 앞에 남고, 고치고 지울 수 있다', (tester) async {
    final c = await _rail(tester);
    final s = c.settings;
    await _tap(tester, 'rail-pen');
    await _tap(tester, 'panel-color-add');
    final hue = tester.getRect(_k('mix-hue')), area = tester.getRect(_k('mix-area'));
    await tester.tapAt(hue.center); // 색상 180
    await tester.dragFrom(area.topLeft + const Offset(5, 5), Offset(area.width, 0)); // 채도 끝, 밝기 거의 끝
    await tester.pump();
    await _tap(tester, 'mix-done');
    expect(s.customColors, hasLength(1));
    final made = s.customColors.single;
    expect(s.penColor, made);
    expect(made >> 24 & 0xFF, 0xFF);
    final hsv = HSVColor.fromColor(Color(made));
    expect(hsv.hue, closeTo(180, 3));
    expect(hsv.saturation, closeTo(1, .02));
    expect(hsv.value, greaterThan(.95));

    // 고른 채로 한 번 더 누르면 고친다
    await _tap(tester, 'panel-custom-${made.toRadixString(16)}');
    await tester.tapAt(hue.centerLeft + const Offset(2, 0));
    await tester.pump();
    await _tap(tester, 'mix-done');
    expect(s.customColors, hasLength(1));
    expect(s.customColors.single, isNot(made));
    expect(s.penColor, s.customColors.single);

    // 취소하면 그대로
    await _tap(tester, 'panel-color-add');
    await tester.tapAt(hue.center);
    await tester.pump();
    await _tap(tester, 'mix-cancel');
    expect(s.customColors, hasLength(1));

    await tester.longPress(_k('panel-custom-${s.customColors.single.toRadixString(16)}'));
    await tester.pump(const Duration(milliseconds: 300));
    await _tap(tester, 'mix-delete');
    expect(s.customColors, isEmpty);
  });

  testWidgets('형광펜: 막대로 굵기, 만든 색은 비치게 쓴다', (tester) async {
    final c = await _rail(tester, settings: InkSettings(customColors: [0xFF3E7C59]));
    final s = c.settings, pen = s.penColor;
    await _tap(tester, 'rail-highlighter');
    await _tap(tester, 'rail-highlighter');
    await tester.tapAt(tester.getCenter(_k('panel-slider')));
    await tester.pump();
    expect(s.highlighterWidth, closeTo(28, .5));
    await _tap(tester, 'panel-custom-ff3e7c59');
    expect(s.highlighterColor, 0x553E7C59);
    expect(s.penColor, pen);
    expect(find.byKey(const Key('rail-color-553e7c59')), findsOneWidget, reason: '도구줄에도 지금 색이 보인다');
  });

  testWidgets('앱을 다시 켜도 펜·굵기·지우개·만든 색이 남는다', (tester) async {
    final storage = MemoryStorage();
    Future<AppState> open() async {
      final a = AppState(storage: storage, baseBank: ProblemBank(const []), enableLive: false, autoSyncBooks: false);
      await a.init();
      return a;
    }

    final app = (await tester.runAsync(open))!;
    await _rail(tester, settings: app.ink, onSaved: () => app.updateInk((_) {}));
    await _tap(tester, 'rail-pen');
    await _tap(tester, 'panel-pen-felt');
    await _tap(tester, 'panel-width-8.0');
    await _tap(tester, 'panel-color-add');
    await tester.tapAt(tester.getCenter(_k('mix-hue')));
    await tester.pump();
    await _tap(tester, 'mix-done');
    await _tap(tester, 'rail-eraser');
    await _tap(tester, 'rail-eraser');
    await tester.tapAt(tester.getCenter(_k('panel-slider')));
    await tester.pump(const Duration(seconds: 1)); // 미뤄 둔 저장
    final again = (await tester.runAsync(open))!.ink;
    expect(again.penKind, PenKind.felt);
    expect(again.penWidth, 8);
    expect(again.customColors, hasLength(1));
    expect(again.customColors, app.ink.customColors);
    expect(again.penColor, again.customColors.single);
    expect(again.eraserSize, closeTo(52, .5));
  });

  testWidgets('도구줄이 옆에서 아래로 옮겨 가면: 판만 닫히고 도구와 종이는 그대로', (tester) async {
    final c = await _rail(tester);
    final paper = _canvas.currentState;
    await _tap(tester, 'rail-highlighter');
    await _tap(tester, 'rail-highlighter');
    expect(_k('rail-panel'), findsOneWidget);
    _axis.value = Axis.horizontal;
    await tester.pump(const Duration(milliseconds: 300));
    expect(_k('rail-panel'), findsNothing);
    expect(c.tool, InkTool.highlighter);
    expect(_canvas.currentState, same(paper));
    await _tap(tester, 'rail-highlighter');
    final panel = tester.getRect(_k('rail-panel'));
    expect(panel.bottom, lessThanOrEqualTo(tester.getRect(_k('rail-highlighter')).top));
    _axis.value = Axis.vertical;
    await tester.pump(const Duration(milliseconds: 300));
    expect(_k('rail-panel'), findsNothing);

    // 화면을 접거나 돌려도 닫힌다
    await _tap(tester, 'rail-highlighter');
    tester.view.physicalSize = const Size(905, 369);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_k('rail-panel'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(905, 300), Size(905, 369), Size(369, 700), Size(823, 707)]) {
    testWidgets('${size.width.round()}×${size.height.round()}: 도구가 모두 보이고 판은 화면 안에', (tester) async {
      await _rail(tester, size: size, settings: InkSettings(customColors: [for (var i = 1; i <= 12; i++) 0xFF000000 + i * 4000]));
      if (size.width < size.height) {
        _axis.value = Axis.horizontal;
        await tester.pump();
      }
      final screen = Offset.zero & size;
      bool inside(Rect r) => r.left >= 0 && r.top >= 0 && r.right <= screen.right && r.bottom <= screen.bottom;
      final more = tester.getRect(_k('rail-more'));
      for (final k in ['pen', 'highlighter', 'eraser', 'lasso', 'undo', 'more']) {
        final r = tester.getRect(_k('rail-$k'));
        expect(inside(r), isTrue, reason: k);
        expect(r.width >= 43.9 && r.height >= 43.9, isTrue, reason: k);
        expect(k == 'more' || !r.deflate(.1).overlaps(more), isTrue, reason: k);
      }
      for (final k in ['pen', 'highlighter', 'eraser', 'more']) {
        await _tap(tester, 'rail-$k');
        if (_k('rail-panel').evaluate().isEmpty) await _tap(tester, 'rail-$k');
        final r = tester.getRect(_k('rail-panel'));
        expect(inside(r), isTrue, reason: k);
        for (final t in ['pen', 'highlighter', 'eraser', 'lasso', 'undo', 'more']) {
          expect(r.deflate(1).overlaps(tester.getRect(_k('rail-$t'))), isFalse, reason: '$k 판이 $t 를 가린다');
        }
        if (k == 'pen') {
          await tester.ensureVisible(_k('panel-color-add'));
          await tester.pump();
          await _tap(tester, 'panel-color-add');
          expect(inside(tester.getRect(_k('rail-panel'))), isTrue);
          await tester.ensureVisible(_k('mix-done'));
          await tester.pump();
          await _tap(tester, 'mix-cancel');
        }
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('위 도구줄: 같은 판이 아래로 열리고, 밖에 펜을 대면 닫히며 써진다', (tester) async {
    for (final size in const [Size(369, 805), Size(905, 369), Size(1480, 924)]) {
      await _rest(tester);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = InkController();
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        theme: AppTheme.light(),
        home: Scaffold(
          body: Stack(children: [
            Positioned.fill(child: InkCanvas(controller: c)),
            Positioned(left: 14, right: 14, top: 12, child: InkToolbar(controller: c, onSettingsChanged: () {})),
          ]),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await _tap(tester, 'bar-pen');
      final panel = tester.getRect(_k('rail-panel'));
      expect(panel.top, greaterThan(tester.getRect(_k('bar-pen')).bottom));
      expect(panel.left >= 0 && panel.right <= size.width && panel.bottom <= size.height, isTrue);
      await _tap(tester, 'panel-pen-felt');
      expect(c.settings.penKind, PenKind.felt);
      await tester.tapAt(tester.getCenter(_k('panel-slider')));
      await tester.pump();
      expect(c.settings.penWidth, isNot(5));
      expect(_k('rail-panel'), findsOneWidget);
      final out = size.width > 600 ? Offset(size.width - 120, size.height - 100) : Offset(60, size.height - 60);
      await _write(tester, out);
      expect(_k('rail-panel'), findsNothing);
      expect(c.strokes.single.pen, PenKind.felt);
      await _rest(tester);

      await _tap(tester, 'bar-more');
      expect(find.text('손가락으로 쓰기'), findsOneWidget);
      expect(find.byKey(const Key('rail-redo')), findsNothing, reason: '도구줄에 다시 실행이 있다');
      await tester.ensureVisible(_k('rail-clear'));
      await _tap(tester, 'rail-clear');
      expect(c.strokes, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
    }
  });
}
