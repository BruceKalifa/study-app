import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/learning_consent.dart';
import '../app/theme.dart';
import '../services/account_api.dart';
import '../services/learning.dart';
import 'common.dart';

/// "자세히": 무엇을 · 왜 · 얼마나 · 안 하면. [agree] 면 동의하고 켜는 단추가 함께 있고, 눌렀으면 true.
Future<bool> showLearningDetails(BuildContext context, {bool agree = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text(LearningConsent.title),
      content: SizedBox(
        width: 440,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          for (final (i, (k, v)) in LearningConsent.details.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 14),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 60, child: Text(k, style: AppText.note)),
                Expanded(child: Text(v, style: AppText.note.copyWith(fontSize: 15, color: AppColors.inkSoft))),
              ]),
            ),
        ]),
      ),
      actions: agree
          ? [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
              FilledButton(
                  key: const Key('learning-agree'), onPressed: () => Navigator.pop(ctx, true), child: const Text('동의하고 켜기')),
            ]
          : [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('확인'))],
    ),
  );
  return ok == true;
}

/// 가입 화면의 선택 항목 한 줄. 처음에는 꺼져 있고, 켜지 않아도 가입된다.
class LearningSignupRow extends StatelessWidget {
  const LearningSignupRow({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: MergeSemantics(
            child: InkWell(
              onTap: () => onChanged(!value),
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              child: Row(children: [
                Transform.translate(
                  offset: const Offset(-12, 0), // 네모를 입력 칸 왼쪽 끝에 맞춘다
                  child: Checkbox(key: const Key('auth-learning'), value: value, onChanged: (v) => onChanged(v == true)),
                ),
                Expanded(
                  child: Transform.translate(
                    offset: const Offset(-8, 0),
                    child: Text(LearningConsent.signup, style: AppText.row.copyWith(fontSize: 15.5, color: AppColors.inkSoft)),
                  ),
                ),
              ]),
            ),
          ),
        ),
        TextButton(
          key: const Key('auth-learning-more'),
          onPressed: () => showLearningDetails(context),
          child: const Text('자세히'),
        ),
      ]);
}

/// 설정의 스위치. 학생 계정이고 서버가 이 동의를 알 때만 보인다 (옛 서버면 아무것도 그리지 않는다).
class LearningSettings extends StatefulWidget {
  const LearningSettings({super.key});

  @override
  State<LearningSettings> createState() => _LearningSettingsState();
}

class _LearningSettingsState extends State<LearningSettings> {
  bool _busy = false;

  Future<void> _set(bool on) async {
    if (_busy) return;
    final app = AppScope.read(context);
    final ok = on ? await showLearningDetails(context, agree: true) : await _confirmOff();
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    var said = on ? '' : '모아 둔 것을 지웠어요';
    try {
      await LearningService.of(app).set(on);
    } on ApiError catch (e) {
      said = e.status == 0 ? '인터넷에 연결한 뒤 다시 ${on ? '켜' : '꺼'} 주세요' : e.message;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (said.isNotEmpty) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(said)));
  }

  Future<bool> _confirmOff() async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text(LearningConsent.offTitle),
          content: const SizedBox(width: 400, child: Text(LearningConsent.offBody)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
            FilledButton(key: const Key('learning-off'), onPressed: () => Navigator.pop(ctx, true), child: const Text('끄고 지우기')),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final on = AppScope.of(context).learningOn;
    if (on == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      MergeSemantics(
        child: LedgerRow(
          '${LearningConsent.title} (선택)',
          note: LearningConsent.note,
          trailing: Switch(key: const Key('learning-switch'), value: on, onChanged: _busy ? null : _set),
          onTap: _busy ? null : () => _set(!on),
        ),
      ),
      LedgerRow('무엇을 어떻게 쓰나요', key: const Key('learning-more'), value: '보기', onTap: () => showLearningDetails(context)),
    ]);
  }
}
