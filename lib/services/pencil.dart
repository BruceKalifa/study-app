import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 펜 이름. 아이패드에서는 S펜이라고 하지 않는다.
String get kPenName => defaultTargetPlatform == TargetPlatform.iOS ? '애플펜슬' : 'S펜';

/// 지우개 도구의 도움말.
String get kEraserHint => defaultTargetPlatform == TargetPlatform.iOS
    ? '지우개 (애플펜슬을 두 번 톡 쳐도 바뀌어요)'
    : '지우개 (S펜 버튼을 누른 채 써도 지워져요)';

/// Flutter 가 버린 펜 샘플 하나 (tools/ios/AppDelegate.swift 가 보낸다).
class PencilSample {
  const PencilSample(this.timeUs, this.x, this.y, this.force);
  final int timeUs;
  final double x, y, force;
}

/// 애플펜슬 (iOS 만). 안드로이드의 같은 일은 MainActivity 가 한다.
/// - Flutter iOS 는 한 이벤트에 묶인 샘플 가운데 마지막 것만 준다 → 버려진 샘플을 받아 그 앞에 끼워 넣는다.
/// - 애플의 필압은 보통 세기가 1.0, 최대가 약 4.2 라 그대로 나누면 0.24 다. 이 앱의 펜 굵기는 보통 세기를
///   0.46 쯤으로 보고 맞춰 두었으므로 [curve] 로 편다.
/// - 두 번 톡 치기 → [taps].
class Pencil {
  Pencil._();
  static const String _channel = 'solvit/pencil';

  /// (1/4.17)^0.54 ≈ 0.46
  static const double curve = 0.54;

  /// 두 번 톡 칠 때마다 하나씩 는다.
  static final ValueNotifier<int> taps = ValueNotifier<int>(0);

  static final Queue<PencilSample> _missed = Queue<PencilSample>();

  /// main() 에서 한 번.
  static void attach() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    ServicesBinding.instance.defaultBinaryMessenger.setMessageHandler(_channel, (data) {
      if (data == null || data.lengthInBytes == 0) {
        taps.value++;
      } else {
        _missed.addAll(decode(data));
        while (_missed.length > 256) {
          _missed.removeFirst();
        }
      }
      return null;
    });
    final d = ui.PlatformDispatcher.instance;
    final next = d.onPointerDataPacket;
    if (next == null) return;
    d.onPointerDataPacket = (p) => next(ui.PointerDataPacket(data: fill(p.data, _missed)));
  }

  @visibleForTesting
  static List<PencilSample> decode(ByteData d) => [
        for (var i = 0; i + 32 <= d.lengthInBytes; i += 32)
          PencilSample(d.getFloat64(i, Endian.host).toInt(), d.getFloat64(i + 8, Endian.host),
              d.getFloat64(i + 16, Endian.host), d.getFloat64(i + 24, Endian.host)),
      ];

  /// 펜 움직임마다 그보다 먼저 잰 샘플([missed])을 앞에 끼우고, 필압을 편다. 손가락·마우스는 그대로 둔다.
  @visibleForTesting
  static List<ui.PointerData> fill(List<ui.PointerData> data, Queue<PencilSample> missed) {
    final out = <ui.PointerData>[];
    for (final d in data) {
      if (d.kind != ui.PointerDeviceKind.stylus) {
        out.add(d);
        continue;
      }
      if (d.change == ui.PointerChange.down) missed.clear(); // 앞 획에서 남은 것
      if (d.change != ui.PointerChange.move && d.change != ui.PointerChange.up) {
        out.add(_copy(d));
        continue;
      }
      // 이 이벤트가 떠난 자리에서 시작해 샘플을 하나씩 지난다
      var x = d.physicalX - d.physicalDeltaX, y = d.physicalY - d.physicalDeltaY;
      while (missed.isNotEmpty && missed.first.timeUs < d.timeStamp.inMicroseconds) {
        final s = missed.removeFirst();
        if (d.change != ui.PointerChange.move) continue; // 떼는 순간의 자투리는 버린다
        out.add(_copy(d, s: s, dx: s.x - x, dy: s.y - y));
        x = s.x;
        y = s.y;
      }
      out.add(_copy(d, dx: d.physicalX - x, dy: d.physicalY - y));
    }
    return out;
  }

  static ui.PointerData _copy(ui.PointerData d, {PencilSample? s, double? dx, double? dy}) {
    final max = d.pressureMax, force = s?.force ?? d.pressure;
    return ui.PointerData(
      viewId: d.viewId,
      embedderId: d.embedderId,
      timeStamp: s == null ? d.timeStamp : Duration(microseconds: s.timeUs),
      change: d.change,
      kind: d.kind,
      signalKind: d.signalKind,
      device: d.device,
      pointerIdentifier: d.pointerIdentifier,
      physicalX: s?.x ?? d.physicalX,
      physicalY: s?.y ?? d.physicalY,
      physicalDeltaX: dx ?? d.physicalDeltaX,
      physicalDeltaY: dy ?? d.physicalDeltaY,
      buttons: d.buttons,
      obscured: d.obscured,
      synthesized: d.synthesized,
      pressure: max > 0 ? max * math.pow((force / max).clamp(0.0, 1.0), curve) : force,
      pressureMin: d.pressureMin,
      pressureMax: max,
      distance: d.distance,
      distanceMax: d.distanceMax,
      size: d.size,
      radiusMajor: d.radiusMajor,
      radiusMinor: d.radiusMinor,
      radiusMin: d.radiusMin,
      radiusMax: d.radiusMax,
      orientation: d.orientation,
      tilt: d.tilt,
      platformData: d.platformData,
      scrollDeltaX: d.scrollDeltaX,
      scrollDeltaY: d.scrollDeltaY,
      panX: d.panX,
      panY: d.panY,
      panDeltaX: d.panDeltaX,
      panDeltaY: d.panDeltaY,
      scale: d.scale,
      rotation: d.rotation,
    );
  }
}
