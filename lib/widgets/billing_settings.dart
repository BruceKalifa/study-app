import 'package:flutter/material.dart';

import '../app/billing.dart';
import '../screens/subscription_screen.dart' show planName;
import 'billing_parts.dart';

/// 설정의 "구독" 줄에 보이는 지금 상태 한 줄.
String billingSummary(Billing b) {
  final e = b.entitlement;
  if (e == null || e.freeForAll) return '지금은 모두 무료예요';
  final s = e.subscription, c = e.coupon, p = e.pass;
  if (s != null && s.live) {
    return s.plan != 'all_semester' && s.autoRenew && !s.canceled
        ? '${planName(s.plan)} · 다음 결제일 ${fmtYmd(s.endsAt)}'
        : '${planName(s.plan)} · ${fmtLastDay(s.endsAt)}까지';
  }
  if (c != null && c.active) return '무료 쿠폰 이용 중 · ${fmtLastDay(c.endsAt)}까지';
  if (p != null && p.active) return '${e.subjectName(p.subjectId)} 무료 이용 중 · ${fmtLastDay(p.endsAt)}까지';
  if (e.source == 'credit' && e.until != null) return '받은 이용권 · ${fmtLastDay(e.until!)}까지';
  final can = b.usableCoupon;
  if (can != null) return '첫 ${fmtMonths(can.months)} 무료 쿠폰을 쓸 수 있어요';
  return '구독하면 모든 교재를 볼 수 있어요';
}

/// 설정에 놓는 단추 하나.
class QuietOpen extends StatelessWidget {
  const QuietOpen({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: onPressed,
        child: const Text('보기'),
      );
}
