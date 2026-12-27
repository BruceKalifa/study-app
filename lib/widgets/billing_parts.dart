import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/billing.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../screens/subscription_screen.dart';
import '../services/account_api.dart' show ApiError;
import '../core/subject_book.dart';
import '../services/billing_api.dart';
import 'common.dart';
import 'track_picker.dart' show PickRow;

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

/// 구독·초대 화면의 뼈대: 가운데 한 단.
/// [aside] (할 일 단추 묶음)는 보통 맨 아래에 오지만, 폰 가로에서는 오른쪽에 붙박아 늘 보이게 한다.
/// [wideAside] 면 태블릿에서도 오른쪽 단으로 둔다.
class QuietPage extends StatelessWidget {
  const QuietPage(
      {super.key, required this.title, required this.children, this.aside = const [], this.wideAside = false});
  final String title;
  final List<Widget> children, aside;
  final bool wideAside;

  @override
  Widget build(BuildContext context) {
    final l = AppLayout.of(context);
    final two = aside.isNotEmpty && (l.short || (l.wide && wideAside));
    final top = l.short ? 4.0 : l.top;
    // ListView 로 하면 화면 밖으로 밀린 칸(번호 확인)이 버려져 쓰던 것이 사라진다
    Widget column(List<Widget> c, {double left = 0, double right = 0, bool main = true}) => SingleChildScrollView(
          primary: main,
          padding: EdgeInsets.fromLTRB(left, top, right, 48),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: c),
            ),
          ),
        );
    return SoftFields(
        child: Scaffold(
      appBar: AppBar(title: Text(title), toolbarHeight: l.short ? 48 : null),
      body: SafeArea(
        child: two
            ? Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 1000 + l.gutter * 2),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: column(children, left: l.gutter)),
                    SizedBox(width: l.short ? 36 : 64),
                    SizedBox(width: (l.short ? 280 : 320) + l.gutter, child: column(aside, right: l.gutter, main: false)),
                  ]),
                ),
              )
            : column([...children, ...aside], left: l.gutter, right: l.gutter),
      ),
    ));
  }
}

/// 테두리 없는 입력 칸에서 이름표가 칸 위 끝에 반쯤 걸리지 않고 칸 안에 뜨게 한다.
class SoftFields extends StatelessWidget {
  const SoftFields({super.key, required this.child});
  final Widget child;

  static InputBorder? _inside(InputBorder? b) =>
      b is OutlineInputBorder ? _InsideBorder(borderRadius: b.borderRadius, borderSide: b.borderSide) : b;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final d = t.inputDecorationTheme;
    return Theme(
      data: t.copyWith(
          inputDecorationTheme: d.copyWith(
              border: _inside(d.border),
              enabledBorder: _inside(d.enabledBorder),
              focusedBorder: _inside(d.focusedBorder),
              contentPadding: const EdgeInsets.fromLTRB(16, 9, 16, 9))),
      child: child,
    );
  }
}

class _InsideBorder extends OutlineInputBorder {
  const _InsideBorder({super.borderRadius, super.borderSide});

  static ShapeBorder? _keep(ShapeBorder? b) =>
      b is OutlineInputBorder ? _InsideBorder(borderRadius: b.borderRadius, borderSide: b.borderSide) : b;

  @override
  bool get isOutline => false;

  // 칸을 누를 때 두 테두리 사이를 이어 그리는 동안에도 같은 모양을 지킨다
  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => _keep(super.lerpFrom(a, t));

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => _keep(super.lerpTo(b, t));

  // 이름표가 칸 안에 있으니 테두리에 틈을 내지 않는다
  @override
  void paint(Canvas canvas, Rect rect,
          {double? gapStart, double gapExtent = 0, double gapPercentage = 0, TextDirection? textDirection}) =>
      super.paint(canvas, rect, textDirection: textDirection);
}

/// 글자 단추를 줄의 끝에 딱 맞출 때 (좌우 여백 없이, 누르는 높이는 그대로).
final ButtonStyle kFlushButton = TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(44, 44));

/// 할 일 단추 자리: 좁으면 폭을 채우고, 넓으면 글자만큼만.
class ActionSlot extends StatelessWidget {
  const ActionSlot(this.child, {super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, box) => box.maxWidth < 480
          ? SizedBox(width: double.infinity, child: child)
          : Align(alignment: Alignment.centerLeft, child: child));
}

const TextStyle kQuietTitle = AppText.titleSmall;
final TextStyle kQuietBody = AppText.row.copyWith(fontSize: 15.5, fontWeight: FontWeight.w400, color: AppColors.inkSoft);
const TextStyle kQuietNote = AppText.note;
const TextStyle kQuietHead = AppText.section;

/// 꼭 알아야 할 날짜 — 한 화면에 한 곳. 글자만 또렷하게.
class MarkedText extends StatelessWidget {
  const MarkedText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Align(alignment: Alignment.centerLeft, child: Text(text, style: AppText.row.copyWith(fontWeight: FontWeight.w600)));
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
        contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
        children: [
          if (subjects.isEmpty) Text('아직 고를 과목이 없어요', style: kQuietBody),
          for (final s in subjects)
            PickRow(
              key: Key('subject-${s.id}'),
              label: s.name,
              selected: s.id == current,
              onTap: () => Navigator.pop(ctx, s.id),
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

  /// 어느 학교 판인지는 옆 박스가 말하므로 이름에서는 뺀다.
  static String _name(LockedBook b) {
    var t = b.title;
    for (final s in b.workbook?.schools ?? const <String>[]) {
      t = t.replaceFirst(RegExp('\\s*${RegExp.escape(s)}\\s*판'), '');
    }
    return t.trim().isEmpty ? b.title : t.trim();
  }

  @override
  Widget build(BuildContext context) {
    if (books.isEmpty) return const SizedBox.shrink();
    final app = AppScope.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Section('잠긴 교재', note: lockLine(app.billing), children: [
        for (final b in books)
          LedgerRow(
            _name(b),
            tag: b.workbook == null ? null : EditionBox.of(BookGroup([b.workbook!])),
            key: Key('locked-${b.workbook?.id ?? b.title}'),
            note: b.subjectName.isEmpty ? null : b.subjectName,
            quiet: true,
            trailing: const Icon(Icons.lock_outline, size: 18, color: AppColors.inkMuted),
            onTap: () => SubscriptionScreen.open(context, subjectId: b.subjectId),
          ),
      ]),
    );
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
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(
                padding: EdgeInsets.only(top: 2), child: Icon(Icons.lock_outline, size: 18, color: AppColors.inkMuted)),
            const SizedBox(width: 12),
            Expanded(child: Text('$text ${lockLine(b)}', style: kQuietBody)),
          ]),
        ),
      ),
    );
  }
}
