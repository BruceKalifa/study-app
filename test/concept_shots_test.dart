// 개념책 화면 그림: SHOTS=1 flutter test test/concept_shots_test.dart → ci-out/shots/
// SHOT_PAGES=폴더 를 주면 그 안의 쪽 그림(pages.json, <doc>-<쪽>.png)으로, 없으면 지어낸 쪽으로 그린다.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app_state.dart';
import 'package:study_app/app/storage.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/problem.dart';
import 'package:study_app/core/problem_bank.dart';
import 'package:study_app/ink/ink_canvas.dart';
import 'package:study_app/pdf/pdf_view.dart';
import 'package:study_app/screens/concept_book_screen.dart';

final _boundary = GlobalKey();
final _env = Platform.environment;

class _Pages implements PdfRasterizer {
  @override
  Future<ui.Image?> render(String doc, int page, PdfBox rect, double pxPerPt) async {
    final f = File('${_env['SHOT_PAGES']}/$doc-$page.png');
    if (f.existsSync()) {
      return (await (await ui.instantiateImageCodec(f.readAsBytesSync())).getNextFrame()).image;
    }
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec)..drawColor(Colors.white, BlendMode.src);
    final line = Paint()..color = const Color(0xFFB8BCC4);
    for (var y = 60.0; y < rect.height - 60; y += 16) {
      c.drawRect(Rect.fromLTWH(53 * pxPerPt, y * pxPerPt, 489 * pxPerPt, 6 * pxPerPt), line);
    }
    return rec.endRecording().toImage((rect.width * pxPerPt).round(), (rect.height * pxPerPt).round());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('개념책 화면 그림', (t) async {
    PdfRasterizer.current = _Pages();
    addTearDown(() => PdfRasterizer.current = PdfiumRasterizer());
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      for (final f in json.decode(await rootBundle.loadString('FontManifest.json')) as List) {
        final loader = FontLoader((f as Map)['family'] as String);
        for (final font in f['fonts'] as List) {
          loader.addFont(rootBundle.load((font as Map)['asset'] as String));
        }
        await loader.load();
      }
    });
    final given = File('${_env['SHOT_PAGES']}/pages.json');
    final books = given.existsSync()
        ? json.decode(given.readAsStringSync()) as List
        : [
            {
              'doc': '지어낸 쪽',
              'pages': [1, 2],
              'examples': [
                for (final (i, y) in [200, 500].indexed) {'page': 1, 'rect': [53, y, 542, y + 90], 'problem': 'q${i + 1}'},
              ],
            }
          ];
    final s = (await t.runAsync(() async {
      final s = AppState(
          storage: MemoryStorage(),
          baseBank: ProblemBank(const [
            Subject(id: 'm', name: '수학', color: 0xFF2B59C3, problems: [
              Problem(id: 'q1', subjectId: 'm', subjectName: '수학', stem: '1+1', answer: '2'),
              Problem(id: 'q2', subjectId: 'm', subjectName: '수학', stem: '1+2', answer: '3'),
            ]),
          ]),
          enableLive: false,
          autoSyncBooks: false);
      await s.init();
      await s.record(s.problem('q2')!, answer: '3', expected: '3', correct: true, timeMs: 1000, mode: 'practice');
      return s;
    }))!;
    for (final b in books.cast<Map>()) {
      final concept = Concept.fromJson({
        'id': 'c-${b['doc']}',
        'title': '개념',
        'body': '',
        'pdf': {...b, 'sizes': [for (final _ in b['pages'] as List) [595.28, 841.89]]},
      });
      for (final (name, size, spread) in const [
        ('태블릿', Size(1480, 924), true),
        ('태블릿_한쪽', Size(1480, 924), false),
        ('태블릿세로', Size(924, 1480), true),
        ('폴드', Size(823, 707), true),
        ('폴드세로', Size(707, 823), true),
        ('폰', Size(369, 905), true),
        ('폰가로', Size(905, 369), true),
      ]) {
        s.settings.bookSpread = spread;
        t.view.devicePixelRatio = 2;
        t.view.physicalSize = size * 2;
        await t.pumpWidget(RepaintBoundary(
          key: _boundary,
          child: AppScope(
            state: s,
            child: MaterialApp(
                key: UniqueKey(),
                debugShowCheckedModeBanner: false,
                theme: AppTheme.light(),
                home: ConceptBookScreen(concepts: [concept])),
          ),
        ));
        for (var i = 0; i < 8; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(InkCanvas), findsOneWidget);
        expect(t.takeException(), isNull, reason: '$name 넘침');
        await t.runAsync(() async {
          final img = await (_boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          final dir = Directory(_env['SHOT_OUT'] ?? 'ci-out/shots')..createSync(recursive: true);
          File('${dir.path}/개념책_${b['doc']}_$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }, skip: _env['SHOTS'] != '1');
}
