import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 옆 도구줄의 가는 선 그림 (굵기를 하나로 맞추려고 직접 그린다).
enum InkGlyphKind { pen, highlighter, eraser, lasso, undo, redo }

class InkGlyph extends StatelessWidget {
  const InkGlyph(this.kind, {super.key, required this.color, this.size = 26});
  final InkGlyphKind kind;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _InkGlyphPainter(kind, color));
}

class _InkGlyphPainter extends CustomPainter {
  _InkGlyphPainter(this.kind, this.color);
  final InkGlyphKind kind;
  final Color color;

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
        canvas.drawPath(
            Path()
              ..moveTo(-3.2, 4)
              ..lineTo(-3.2, -10.5)
              ..quadraticBezierTo(-3.2, -12, -1.7, -12)
              ..lineTo(1.7, -12)
              ..quadraticBezierTo(3.2, -12, 3.2, -10.5)
              ..lineTo(3.2, 4)
              ..lineTo(0.7, 12)
              ..lineTo(-0.7, 12)
              ..close()
              ..moveTo(-3.2, 4)
              ..lineTo(3.2, 4)
              ..moveTo(-3.2, -7)
              ..lineTo(3.2, -7),
            p);
      case InkGlyphKind.highlighter:
        canvas.rotate(math.pi / 4);
        canvas.drawPath(
            Path()
              ..moveTo(-4, 1)
              ..lineTo(-4, -10.5)
              ..quadraticBezierTo(-4, -12, -2.5, -12)
              ..lineTo(2.5, -12)
              ..quadraticBezierTo(4, -12, 4, -10.5)
              ..lineTo(4, 1)
              ..close()
              ..moveTo(-4, 1)
              ..lineTo(-2.4, 5)
              ..lineTo(2.4, 5)
              ..lineTo(4, 1)
              ..moveTo(-2.4, 5)
              ..lineTo(-2.4, 11)
              ..lineTo(2.4, 8)
              ..lineTo(2.4, 5),
            p);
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

  @override
  bool shouldRepaint(covariant _InkGlyphPainter old) => old.kind != kind || old.color != color;
}
