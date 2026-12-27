import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/billing.dart';
import '../app/theme.dart';
import '../screens/subscription_screen.dart';
import '../services/account_api.dart' show ApiError;
import '../services/billing_api.dart';

DateTime _korea(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(kKoreaOffset);

/// '2027년 3월 2일' (서버와 같은 한국 날짜)
String fmtYmd(int ms) {
  final d = _korea(ms);
  return '${d.year}년 ${d.month}월 ${d.day}일';
}

/// "~까지" 로 읽을 마지막 날. 자정에 끝나는 기간은 그 전날까지다.
String fmtLastDay(int ms) => fmtYmd(ms - 1);

/// '2027-03-02' → '3월 2일' (모르는 모양이면 그대로).
String fmtDayKey(String key) {
  final p = key.split('-');
  final m = p.length == 3 ? int.tryParse(p[1]) : null, d = p.length == 3 ? int.tryParse(p[2]) : null;
  return m == null || d == null ? key : '$m월 $d일';
}

String fmtMonths(int n) => n <= 1 ? '한 달' : '$n개월';

/// 서버가 거절한 까닭을 쉬운 말로. 모르는 코드는 서버가 준 글을 그대로 쓴다.
String billingMessage(Object e,
    {bool coupon = false, String used = '초대 무료 이용은 한 사람당 한 번이라 다시 쓸 수 없어요'}) {
  if (e is! BillingError) return e is ApiError ? e.message : '잠시 뒤에 다시 해 주세요';
  return switch (e.code) {
    // docs/billing-api.md 의 거절 코드 모두
    'free_for_all' => '지금은 모든 교재가 무료예요. 무료 기간이 끝난 뒤에 쓰세요',
    'already_active' => '이미 이용 중이에요. 지금 이용이 끝난 뒤에 쓰면 기간을 아낄 수 있어요',
    'none' => '쓸 수 있는 쿠폰이 없어요',
    'used' => coupon ? '이미 쓴 쿠폰이에요' : used,
    'expired' => coupon ? '쿠폰을 쓸 수 있는 날이 지났어요' : '초대 링크를 쓸 수 있는 날이 지났어요',
    'subscribed' => '구독한 적이 있으면 초대 무료 이용을 쓸 수 없어요',
    'self' => '내가 보낸 초대는 내가 쓸 수 없어요',
    'invalid' => '없는 초대 코드예요. 코드를 다시 확인해 주세요',
    'phone_needed' => '휴대폰 번호를 먼저 확인해 주세요',
    'canceled' => '친구가 취소한 초대예요. 새 링크를 보내 달라고 해 주세요',
    'off' || 'not_set' => '지금은 초대를 쓸 수 없는 기간이에요',
    'before' => '아직 초대를 쓸 수 있는 기간이 아니에요. 조금 뒤에 다시 열어 주세요',
    'window_closed' => '지금은 초대를 보낼 수 있는 기간이 아니에요',
    'no_tickets' => '남은 초대권이 없어요',
    'bad_subject' => '지금은 고를 수 없는 과목이에요. 다른 과목을 골라 주세요',
    'no_subscription' => '이용 중인 한 과목 구독이 없어요',
    'consent_needed' => '휴대폰 번호 이용에 먼저 동의해 주세요',
    'bad_phone' => '휴대폰 번호를 다시 확인해 주세요',
    'bad_code' => '인증번호가 맞지 않아요',
    'code_expired' => '인증번호를 다시 받아 주세요',
    'too_many' => '너무 여러 번 했어요. 잠시 뒤에 다시 해 주세요',
    'sms_off' => '지금은 인증번호를 보낼 수 없어요. 나중에 다시 해 주세요',
    'sms_failed' => '문자를 보내지 못했어요. 잠시 뒤에 다시 해 주세요',
    'not_ready' => '아직 결제를 준비하고 있어요',
    'store_unavailable' => '스토어에서 확인이 늦어지고 있어요. 저절로 다시 확인하니 다시 결제하지 마세요',
    'other_account' => '다른 솔빗 계정으로 산 구독이에요. 그 계정으로 로그인해 주세요',
    'pending' => '아직 결제가 끝나지 않았어요. 끝나면 저절로 열려요',
    'unknown_product' => '솔빗에서 팔지 않는 상품이에요',
    'invalid_purchase' => '스토어에서 이 결제를 찾지 못했어요',
    _ => e.message,
  };
}

/// 구독·초대 화면의 뼈대: 가운데 한 단, 카드 없이 종이 위에 바로.
class QuietPage extends StatelessWidget {
  const QuietPage({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final narrow = box.maxWidth < 640;
          final side = narrow ? 20.0 : (box.maxWidth - 600) / 2;
          // ListView 로 하면 화면 밖으로 밀린 칸(번호 확인)이 버려져 쓰던 것이 사라진다
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 48),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          );
        }),
      ),
    );
  }
}

const TextStyle kQuietTitle = TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.9, height: 1.3);
const TextStyle kQuietBody = TextStyle(fontSize: 15, height: 1.6, color: AppColors.inkSoft, fontWeight: FontWeight.w500);
const TextStyle kQuietNote = TextStyle(fontSize: 13, height: 1.6, color: AppColors.inkMuted, fontWeight: FontWeight.w500);
const TextStyle kQuietHead = TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -0.3);

/// 형광펜 밑줄 — 한 화면에 한 곳, 꼭 알아야 할 날짜에만.
class MarkedText extends StatelessWidget {
  const MarkedText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.58, 0.58],
                colors: [AppColors.highlight.withValues(alpha: 0), AppColors.highlight]),
          ),
          child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
        ),
      );
}

/// 확인받기.
Future<bool> askQuiet(BuildContext context, {required String title, required String body, required String ok}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body, style: kQuietBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(key: const Key('ask-ok'), onPressed: () => Navigator.pop(c, true), child: Text(ok)),
        ],
      ),
    ) ==
    true;

/// 과목 하나 고르기 → 고른 과목 id.
Future<String?> pickSubject(BuildContext context, List<SubjectRef> subjects, {String? current, String title = '과목 고르기'}) =>
    showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 16),
        children: [
          if (subjects.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(horizontal: 24, vertical: 12), child: Text('아직 고를 과목이 없어요')),
          for (final s in subjects)
            SimpleDialogOption(
              key: Key('subject-${s.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
              onPressed: () => Navigator.pop(ctx, s.id),
              child: Row(children: [
                Expanded(child: Text(s.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                if (s.id == current) const Icon(Icons.check_rounded, size: 20, color: AppColors.accent),
              ]),
            ),
        ],
      ),
    );

/// 어떻게 하면 다시 열리는지 한 줄. 쓸 쿠폰이 있으면 구독보다 쿠폰을 먼저 권한다.
String lockLine(Billing b) => b.lockReason == LockReason.needsOnline
    ? '인터넷에 한 번 연결하면 다시 열려요'
    : '${b.usableCoupon != null ? '무료 쿠폰을 쓰면' : '구독하면'} 볼 수 있어요. 필기와 기록은 그대로 있어요';

/// 잠긴 교재 목록 — 이름과 자물쇠만. 누르면 쿠폰·구독 안내로.
class LockedBookList extends StatelessWidget {
  const LockedBookList({super.key, required this.books});
  final List<LockedBook> books;

  @override
  Widget build(BuildContext context) {
    if (books.isEmpty) return const SizedBox.shrink();
    final app = AppScope.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('잠긴 교재', style: kQuietHead),
      const SizedBox(height: 2),
      Text(lockLine(app.billing), style: kQuietNote),
      const SizedBox(height: 10),
      for (final b in books) ...[
        const Divider(height: 1),
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: Key('locked-${b.workbook?.id ?? b.title}'),
            onTap: () => SubscriptionScreen.open(context, subjectId: b.subjectId),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 4),
              child: Row(children: [
                const Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.inkMuted),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(b.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
                ),
                if (b.subjectName.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 120),
                    child: Text(b.subjectName, maxLines: 1, overflow: TextOverflow.ellipsis, style: kQuietNote),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ],
      const Divider(height: 1),
    ]);
  }
}

/// 교재 내용이 있던 자리에 놓는 조용한 한 줄.
class LockedNotice extends StatelessWidget {
  const LockedNotice(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final b = AppScope.of(context).billing;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: const Key('locked-notice'),
        onTap: () => SubscriptionScreen.open(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.inkMuted)),
            const SizedBox(width: 12),
            Expanded(child: Text('$text ${lockLine(b)}', style: kQuietBody.copyWith(fontSize: 14))),
          ]),
        ),
      ),
    );
  }
}
