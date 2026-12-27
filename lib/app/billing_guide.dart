import 'dart:async';

import 'package:flutter/material.dart';

import '../screens/invite_screen.dart';
import '../screens/subscription_screen.dart';
import 'app_state.dart';
import 'billing.dart';

/// 화면이 스스로 열리는 일 넷만 맡는다: 잠긴 교재 닫기, 받은 초대 이어 하기,
/// 무료 이용이 끝났을 때 안내 한 번, 쿠폰이 들어왔을 때 한 번.
/// 문제를 푸는 중에는 끼어들지 않는다 (첫 화면에 있을 때만).
class BillingGuide {
  BillingGuide(this.state, this.nav, this.messenger) {
    state.addListener(_soon);
    _b.addListener(_soon);
    _b.closeSignal.addListener(_close);
  }

  final AppState state;
  final GlobalKey<NavigatorState> nav;
  final GlobalKey<ScaffoldMessengerState> messenger;
  Billing get _b => state.billing;

  bool _waiting = false, _open = false, _gone = false;
  String? _shownInvite;

  void dispose() {
    _gone = true;
    state.removeListener(_soon);
    _b.removeListener(_soon);
    _b.closeSignal.removeListener(_close);
  }

  /// 앱을 켜거나 돌아왔을 때: `solvit://invite/코드` 로 열렸는지 본다.
  Future<void> checkLink() async {
    final code = await _b.share.takeInvite();
    _soon(); // 켜기 전에 이미 받아 둔 권한도 한 번 본다
    if (code == null || _gone) return;
    _shownInvite = null;
    await _b.setInvite(code);
    _soon();
  }

  void _say(String text, {SnackBarAction? action, int seconds = 5}) => messenger.currentState
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), action: action, persist: false, duration: Duration(seconds: seconds)));

  void _close() {
    final n = nav.currentState;
    if (n == null || !n.canPop()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_gone || !n.mounted) return;
      n.popUntil((r) => r.isFirst);
      _say('이용 기간이 끝나 교재를 닫았어요. 필기와 기록은 그대로 있어요');
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _soon() {
    if (_waiting || _gone) return;
    _waiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _waiting = false;
      if (!_gone) unawaited(_look());
    });
  }

  Future<void> _look() async {
    final n = nav.currentState;
    if (_open || n == null || n.canPop() || !state.ready || state.needsWelcome) return;
    final invite = _b.pendingInvite;
    if (invite != null && invite != _shownInvite) {
      if (state.isTeacher) {
        _shownInvite = invite;
        await _b.setInvite(null);
        _say('선생님 계정에서는 초대를 쓸 수 없어요');
        return;
      }
      if (!state.signedIn) {
        _shownInvite = invite;
        _say('로그인하거나 가입하면 초대를 쓸 수 있어요');
        return;
      }
      if (_b.visible && !state.needsOnboarding) {
        _shownInvite = invite;
        return _push(n, RedeemScreen(code: invite));
      }
    }
    if (!_b.visible || state.needsOnboarding) return;
    if (_b.freeJustEnded) {
      await _b.markFreeEndNoticed();
      return _push(n, const SubscriptionScreen());
    }
    if (_b.couponIsNews) {
      final c = _b.usableCoupon!;
      await _b.markCouponNoticed();
      _say('첫 ${c.months <= 1 ? '한 달' : '${c.months}개월'} 무료 쿠폰이 들어왔어요',
          seconds: 8, action: SnackBarAction(label: '보기', onPressed: () => _push(n, const SubscriptionScreen())));
    }
  }

  Future<void> _push(NavigatorState n, Widget screen) async {
    if (_open || !n.mounted) return;
    _open = true;
    await n.push(MaterialPageRoute<void>(builder: (_) => screen));
    _open = false;
  }
}
