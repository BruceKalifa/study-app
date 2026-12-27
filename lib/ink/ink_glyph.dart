import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'ink_model.dart';

/// 도구줄의 가는 선 그림 (굵기를 하나로 맞추려고 직접 그린다).
enum InkGlyphKind { pen, highlighter, eraser, lasso, undo, redo }

class InkGlyph extends StatelessWidget {
  const InkGlyph(this.kind, {super.key, required this.color, this.size = 26, this.pen = PenKind.fountain, this.tip});
  final InkGlyphKind kind;
  final Color color;

  /// 펜이면 어느 펜 모양으로 그릴지.
  final PenKind pen;

  /// 펜·형광펜 촉에 칠할 색 (지금 고른 색).
  final Color? tip;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _InkGlyphPainter(kind, color, pen, tip));
}

class _InkGlyphPainter extends CustomPainter {
  _InkGlyphPainter(this.kind, this.color, this.pen, this.tip);
  final InkGlyphKind kind;
  final Color color;
  final PenKind pen;
  final Color? tip;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.width / 26); // 가운데가 (0,0) 인 26칸 그림
    switch (kind) {
      case InkGlyphKind.pen:
        canvas.rotate(math.pi / 4);
        _pen(canvas, p);
      case InkGlyphKind.highlighter:
        canvas.rotate(math.pi / 4);
        _tip(canvas, p, Path()
          ..moveTo(-2.4, 5)
          ..lineTo(-2.4, 11.5)
          ..lineTo(2.4, 8.5)
          ..lineTo(2.4, 5)
          ..close());
        canvas.drawPath(_barrel(4, 1)
          ..moveTo(-4, 1)
          ..lineTo(-2.4, 5)
          ..lineTo(2.4, 5)
          ..lineTo(4, 1), p);
      case InkGlyphKind.eraser:
        canvas.rotate(math.pi / 4);
        canvas.drawRRect(
            RRect.fromRectAndRadius(const Rect.fromLTRB(-4.6, -10.5, 4.6, 10.5), const Radius.circular(2)), p);
        canvas.drawLine(const Offset(-4.6, 2.5), const Offset(4.6, 2.5), p);
      case InkGlyphKind.lasso:
        final loop = Path()..addOval(const Rect.fromLTRB(-10, -9.5, 10, 4.5));
        for (final m in loop.computeMetrics()) {
          for (var d = 0.0; d < m.length; d += m.length / 11) {
            canvas.drawPath(m.extractPath(d, d + m.length / 11 * 0.62), p);
          }
        }
        canvas.drawPath(
            Path()
              ..moveTo(-5, 3.6)
              ..cubicTo(-8.5, 5.5, -7.5, 8.5, -5, 8)
              ..cubicTo(-2.6, 7.4, -3.4, 4.4, -5, 3.6)
              ..moveTo(-6.6, 8)
              ..quadraticBezierTo(-6.4, 10.4, -3.6, 11.4),
            p);
      case InkGlyphKind.undo:
      case InkGlyphKind.redo:
        if (kind == InkGlyphKind.redo) canvas.scale(-1, 1);
        canvas.drawPath(
            Path()
              ..moveTo(-10, -4)
              ..lineTo(3, -4)
              ..arcToPoint(const Offset(3, 9), radius: const Radius.circular(6.5))
              ..lineTo(-1.5, 9)
              ..moveTo(-5.4, -8.6)
              ..lineTo(-10, -4)
              ..lineTo(-5.4, 0.6),
            p);
    }
    canvas.restore();
  }

  /// 반 너비 [w], 위 끝 -12 에서 [bottom] 까지의 몸통.
  static Path _barrel(double w, double bottom) => Path()
    ..moveTo(-w, bottom)
    ..lineTo(-w, -10.2)
    ..quadraticBezierTo(-w, -12, 1.8 - w, -12)
    ..lineTo(w - 1.8, -12)
    ..quadraticBezierTo(w, -12, w, -10.2)
    ..lineTo(w, bottom)
    ..close();

  void _tip(Canvas canvas, Paint line, Path shape) {
    final c = tip;
    if (c != null) canvas.drawPath(shape, Paint()..color = c);
    canvas.drawPath(shape, line);
  }

  /// 펜마다 촉과 몸통이 조금씩 다르다 (촉 끝은 언제나 아래).
  void _pen(Canvas canvas, Paint p) {
    switch (pen) {
      case PenKind.fountain: // 갈라진 펜촉
        _tip(canvas, p, Path()
          ..moveTo(-2.4, 2)
          ..quadraticBezierTo(-4.2, 6, 0, 12.4)
          ..quadraticBezierTo(4.2, 6, 2.4, 2)
          ..close());
        canvas.drawPath(_barrel(3.2, 2), p);
      case PenKind.ballpoint: // 가는 심과 집게
        canvas.drawLine(const Offset(0, 9), const Offset(0, 12.4), p);
        _tip(canvas, p, Path()
          ..moveTo(-3, 4)
          ..lineTo(-1, 9.4)
          ..lineTo(1, 9.4)
          ..lineTo(3, 4)
          ..close());
        canvas.drawPath(_barrel(3, 4)
          ..moveTo(3, -8.5)
          ..lineTo(5.2, -8.5)
          ..lineTo(5.2, -2), p);
      case PenKind.pencil: // 깎은 나무와 심
        canvas.drawPath(_barrel(3.4, 3.5)
          ..moveTo(-3.4, 3.5)
          ..lineTo(0, 12.4)
          ..lineTo(3.4, 3.5)
          ..moveTo(-3.4, -8)
          ..lineTo(3.4, -8), p);
        _tip(canvas, p, Path()
          ..moveTo(-1.5, 8.6)
          ..lineTo(0, 12.4)
          ..lineTo(1.5, 8.6)
          ..close());
      case PenKind.brush: // 물방울 모양 붓털
        _tip(canvas, p, Path()
          ..moveTo(-2.2, 1.5)
          ..cubicTo(-5, 6, -1.6, 8.6, .6, 12.6)
          ..cubicTo(2, 9, 4.6, 6, 2.2, 1.5)
          ..close());
        canvas.drawPath(_barrel(2.4, 1.5), p);
      case PenKind.felt: // 뭉툭한 심
        _tip(canvas, p, Path()
          ..moveTo(-1.7, 7)
          ..lineTo(-1.7, 10.4)
          ..quadraticBezierTo(0, 12.8, 1.7, 10.4)
          ..lineTo(1.7, 7)
          ..close());
        canvas.drawPath(_barrel(3.8, 3)
          ..moveTo(-3.8, 3)
          ..lineTo(-1.7, 7)
          ..lineTo(1.7, 7)
          ..lineTo(3.8, 3), p);
    }
  }

  @override
  bool shouldRepaint(covariant _InkGlyphPainter old) =>
      old.kind != kind || old.color != color || old.pen != pen || old.tip != tip;
}
