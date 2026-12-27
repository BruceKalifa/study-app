import 'package:flutter/services.dart';

/// 글자만 밖으로 보내는 통로 (MainActivity, channel `solvit/share`).
/// 파일이나 주소(content://)를 넘기는 길은 일부러 만들지 않았다 — 교재가 나가면 안 된다.
class TextShare {
  const TextShare();
  static const MethodChannel _ch = MethodChannel('solvit/share');

  /// 카카오톡으로 바로. 카카오톡이 없으면 기본 공유 창으로 넘어간다.
  Future<bool> kakao(String text) async => await _call('kakao', text) || await system(text);

  /// 안드로이드 기본 공유 창.
  Future<bool> system(String text) => _call('text', text);

  Future<bool> copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 스토어의 구독 관리 화면.
  Future<bool> manageSubscriptions(String productId) => _call('subscriptions', productId);

  /// `solvit://invite/<코드>` 로 앱이 열렸으면 그 코드 (한 번만).
  Future<String?> takeInvite() async {
    try {
      return inviteCodeOf(await _ch.invokeMethod<String>('takeLink'));
    } catch (_) {
      return null;
    }
  }

  Future<bool> _call(String method, String arg) async {
    try {
      return await _ch.invokeMethod<bool>(method, arg) ?? false;
    } catch (_) {
      return false; // 이 통로가 없는 기기
    }
  }
}

final RegExp _codeShape = RegExp(r'^[A-Za-z0-9_-]{4,64}$');

/// 붙여 넣은 글에서 초대 코드를 찾는다: 코드 그대로, `solvit://invite/코드`, `https://…/i/코드`.
String? inviteCodeOf(String? text) {
  final t = (text ?? '').trim();
  if (t.isEmpty) return null;
  final link = RegExp(r'(?:solvit://invite/|https?://[^\s/]+/i/)([A-Za-z0-9_-]+)').firstMatch(t);
  final code = link?.group(1) ?? t;
  return _codeShape.hasMatch(code) ? code : null;
}
