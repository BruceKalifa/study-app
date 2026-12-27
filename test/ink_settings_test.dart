import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/ink/ink_controller.dart';
import 'package:study_app/ink/ink_model.dart';

InkSettings _again(InkSettings s) =>
    InkSettings.fromJson((jsonDecode(jsonEncode(s.toJson())) as Map).cast<String, dynamic>());

void main() {
  group('필기 설정', () {
    test('펜 종류마다 마지막 굵기를 기억한다', () {
      final s = InkSettings();
      expect(s.penWidth, 3.2);
      s.penWidth = 4;
      s.penKind = PenKind.brush;
      expect(s.penWidth, InkSettings.defaultPenWidths[PenKind.brush]);
      s.penWidth = 11;
      s.penKind = PenKind.fountain;
      expect(s.penWidth, 4);
      final r = _again(s..penKind = PenKind.brush);
      expect(r.penKind, PenKind.brush);
      expect(r.penWidth, 11);
      r.penKind = PenKind.fountain;
      expect(r.penWidth, 4);
    });

    test('만든 색은 최근 것이 앞, 열두 개까지, 저장된다', () {
      final s = InkSettings();
      for (var i = 0; i < 15; i++) {
        s.addCustomColor(0xFF000000 + i);
      }
      s.addCustomColor(0xFF000005);
      expect(s.customColors, hasLength(12));
      expect(s.customColors.take(2), [0xFF000005, 0xFF00000E]);
      expect(_again(s).customColors, s.customColors);
      s.removeCustomColor(0xFF000005);
      expect(s.customColors, isNot(contains(0xFF000005)));
    });

    test('예전 설정: 굵기 하나, 색 일곱, 종이 단위 지우개를 그대로 읽는다', () {
      final s = InkSettings.fromJson({
        'penColor': 0xFF111111,
        'penWidth': 5.0,
        'eraserSize': 22,
        'palette': [0xFF1B2A4A, 0xFF111111, 0xFF2F6BFF, 0xFFE5484D, 0xFF16A34A, 0xFF8B5CF6, 0xFFF97316],
      });
      expect(s.penKind, PenKind.fountain);
      expect(s.penWidth, 5);
      expect(s.eraserSize, 22);
      expect(s.palette, InkSettings.defaultPalette, reason: '고친 적 없는 색은 새 기본 색으로');
      expect(s.customColors, isEmpty);
      expect(InkSettings.fromJson({'eraserSize': 400}).eraserSize, InkSettings.eraserMax);
      expect(InkSettings.fromJson({'eraserSize': 1}).eraserSize, InkSettings.eraserMin);
      expect(InkSettings.fromJson({'palette': [0xFF123456]}).palette, [0xFF123456], reason: '고친 색은 그대로');
    });

    test('기본 색은 서로 다르다', () {
      expect(InkSettings.defaultPalette.toSet(), hasLength(InkSettings.defaultPalette.length));
      expect(InkSettings.highlighterPalette.toSet(), hasLength(InkSettings.highlighterPalette.length));
      expect(InkSettings.defaultPalette.length, greaterThanOrEqualTo(12));
    });
  });
}
