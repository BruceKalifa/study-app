import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/theme.dart';
import '../services/account_api.dart';

/// 계정 삭제: 무엇이 지워지는지 보여 주고, 비밀번호를 한 번 더 받은 뒤 바로 지운다.
Future<void> showDeleteAccount(BuildContext context) async {
  final say = ScaffoldMessenger.of(context);
  final gone = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => const _DeleteAccountDialog());
  if (gone == true) say.showSnackBar(const SnackBar(content: Text('계정을 지웠어요')));
}

class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _pw = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy) return;
    if (_pw.text.isEmpty) {
      setState(() => _error = '비밀번호를 입력하세요');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final nav = Navigator.of(context);
      await AppScope.read(context).deleteAccount(_pw.text);
      nav.pop(true);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final teacher = app.isTeacher;
    final body = AppText.note.copyWith(fontSize: 15, height: 1.6, color: AppColors.inkSoft);
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: const Text('계정을 삭제할까요?'),
        content: SizedBox(
          width: 420,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text(
                teacher
                    ? '학생과의 연결, 1:1 질문, 커뮤니티에 쓴 글과 댓글이 바로 지워지고 되살릴 수 없어요.'
                    : '풀이 기록, 오답노트, 필기, 1:1 질문, 커뮤니티에 쓴 글과 댓글이 서버와 이 기기에서 바로 지워지고 되살릴 수 없어요.',
                style: body),
            if (!teacher) ...[
              const SizedBox(height: 10),
              Text('구독 중이라면 스토어의 구독 관리에서 먼저 해지해 주세요. 계정을 지워도 스토어 결제는 끊기지 않아요.', style: body),
            ],
            const SizedBox(height: 18),
            TextField(
              key: const Key('delete-account-pw'),
              controller: _pw,
              obscureText: true,
              enabled: !_busy,
              onSubmitted: (_) => _go(),
              decoration: InputDecoration(labelText: '비밀번호', errorText: _error, errorMaxLines: 3),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('취소')),
          FilledButton(
            key: const Key('delete-account-go'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.wrong),
            onPressed: _busy ? null : _go,
            child: Text(_busy ? '지우는 중…' : '계정 삭제'),
          ),
        ],
      ),
    );
  }
}
