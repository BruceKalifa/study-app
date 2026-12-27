import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// PNG of what a [RepaintBoundary] (found by [key]) shows right now — e.g. the student's page with
/// their handwriting, attached to a question. Kept under ~2MB (the server limit is 2.5MB).
Future<Uint8List?> capturePng(GlobalKey key, {double pixelRatio = 1.25}) async {
  final ro = key.currentContext?.findRenderObject();
  if (ro is! RenderRepaintBoundary || !ro.attached) return null;
  var ratio = pixelRatio;
  for (var i = 0; i < 4; i++) {
    final img = await ro.toImage(pixelRatio: ratio);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (data == null) return null;
    final bytes = data.buffer.asUint8List();
    if (bytes.length <= 2 * 1024 * 1024) return bytes;
    ratio *= 0.7;
  }
  return null;
}

/// What [key] shows at this very moment, not encoded yet (null if it cannot be captured).
/// The layers are read before the first await, so the caller may open another screen right away.
Future<ui.Image?> captureImage(GlobalKey key) async {
  final ro = key.currentContext?.findRenderObject();
  if (ro is! RenderRepaintBoundary || !ro.attached) return null;
  try {
    return await ro.toImage();
  } catch (_) {
    return null; // 아직 그려지지 않은 화면
  }
}

/// PNG of [image], made smaller until it is under [maxBytes].
Future<Uint8List?> encodePng(ui.Image image, {int maxBytes = 2 * 1024 * 1024}) async {
  var scale = 1.0;
  for (var i = 0; i < 6; i++) {
    final w = (image.width * scale).round(), h = (image.height * scale).round();
    if (w < 1 || h < 1) return null;
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawImageRect(image, Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        Offset.zero & Size(w.toDouble(), h.toDouble()), ui.Paint()..filterQuality = ui.FilterQuality.medium);
    final pic = rec.endRecording();
    final small = await pic.toImage(w, h);
    pic.dispose();
    final data = await small.toByteData(format: ui.ImageByteFormat.png);
    small.dispose();
    if (data == null) return null;
    if (data.lengthInBytes <= maxBytes) return data.buffer.asUint8List();
    scale *= 0.7;
  }
  return null;
}
