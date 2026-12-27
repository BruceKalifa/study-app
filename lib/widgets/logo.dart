import 'package:flutter/material.dart';

import '../app/school_look.dart';
import '../app/theme.dart';
import 'logo_paths.dart';

/// SVG 경로(M, C, Z 만, 절대 좌표)를 읽는다.
Path _parse(String d) {
  final path = Path()..fillType = PathFillType.evenOdd;
  for (final sub in d.split('Z')) {
    if (sub.isEmpty) continue;
    final n = [for (final m in RegExp(r'-?\d+(\.\d+)?').allMatches(sub)) double.parse(m[0]!)];
    path.moveTo(n[0], n[1]);
    for (var i = 2; i + 5 < n.length; i += 6) {
      path.cubicTo(n[i], n[i + 1], n[i + 2], n[i + 3], n[i + 4], n[i + 5]);
    }
    path.close();
  }
  return path;
}

final Path _ink = _parse(kLogoWordInk), _accent = _parse(kLogoWordAccent), _mark = _parse(kLogoMark);

/// 글자 로고: l 은 적분 기호, i 는 허수 i. [onDark] 는 어두운 바탕 위.
class LogoWord extends StatelessWidget {
  const LogoWord({super.key, required this.height, this.onDark = false});
  final double height;
  final bool onDark;

  @override
  Widget build(BuildContext context) => _Logo(
        width: height * kLogoWordWidth / kLogoHeight,
        height: height,
        layers: [(_ink, onDark ? Colors.white : AppColors.ink), (_accent, onDark ? AppColors.logoOnDark : SchoolLook.of(context).accent)],
      );
}

/// 로고에서 적분 기호만 (좁은 자리). 앱 아이콘과 같은 모양.
class LogoMark extends StatelessWidget {
  const LogoMark({super.key, required this.height, this.color = Colors.white});
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      _Logo(width: height * kLogoMarkWidth / kLogoHeight, height: height, layers: [(_mark, color)]);
}

class _Logo extends StatelessWidget {
  const _Logo({required this.width, required this.height, required this.layers});
  final double width, height;
  final List<(Path, Color)> layers;

  @override
  Widget build(BuildContext context) =>
      Semantics(label: kAppName, image: true, child: CustomPaint(size: Size(width, height), painter: _LogoPainter(layers)));
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.layers);
  final List<(Path, Color)> layers;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.height / kLogoHeight);
    for (final (path, color) in layers) {
      canvas.drawPath(path, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_LogoPainter old) => [for (final l in old.layers) l.$2].toString() != [for (final l in layers) l.$2].toString();
}
