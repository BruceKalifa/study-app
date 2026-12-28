import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/school_look.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../services/account_api.dart';
import '../widgets/billing_parts.dart' show SoftFields;
import '../widgets/common.dart';
import '../widgets/learning_consent.dart';
import '../widgets/logo.dart';
import '../widgets/track_picker.dart';
import 'legal_screen.dart';

/// 첫 화면: 학생으로 시작 · 선생님으로 시작 · 로그인 (또는 로그인 없이 쓰기) → 가입·로그인 칸.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  String? _role; // student | teacher (로그인만 할 때는 null — 서버가 안다)
  bool _open = false; // 가입·로그인 칸을 열었는지
  bool _signup = false;
  bool _busy = false;
  bool _agreed = false; // 이용약관·개인정보 (필수) — 미리 켜 두지 않는다
  bool _learning = false; // "AI 학습에 활용" 선택 동의 — 미리 켜 두지 않는다
  String? _error;
  /// 고른 학년·과정 (복수 선택, 고른 순서대로 — 첫 번째가 대표)
  final List<String> _grades = [];
  final _id = TextEditingController();
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _studentCode = TextEditingController();
  Timer? _codeTimer;

  /// 추천코드를 확인한 결과 (맞으면 그 부류와 고를 수 있는 학년·과정)
  SignupCodeInfo? _cohort;
  String? _codeNote;

  /// 초대 링크로 들어왔으면 학생 가입으로 바로 가서 추천코드 칸을 채워 둔다.
  String? _filledInvite;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final code = AppScope.of(context).billing.pendingInvite;
    if (code == null || code == _filledInvite) return;
    _filledInvite = code;
    _role = 'student';
    _open = _signup = true;
    _studentCode.text = code;
    _onCodeChanged(code);
  }

  @override
  void dispose() {
    _codeTimer?.cancel();
    for (final c in [_id, _pw, _pw2, _name, _code, _studentCode]) {
      c.dispose();
    }
    super.dispose();
  }

  /// 코드를 다 쓰면(쉬었다가) 서버에 물어 맞는 부류를 보여 주고, 학년·과정 칸을 그 부류로 좁힌다.
  void _onCodeChanged(String v) {
    _codeTimer?.cancel();
    if (_cohort != null || _codeNote != null) {
      setState(() {
        _cohort = null;
        _codeNote = null;
      });
    }
    if (v.trim().length < 4) return;
    _codeTimer = Timer(const Duration(milliseconds: 600), () async {
      try {
        final info = await AccountApi(kDefaultServer).checkSignupCode(v);
        if (!mounted || _studentCode.text != v) return;
        setState(() {
          _cohort = info;
          _codeNote = '${info.label}용 코드예요';
          _grades.removeWhere((g) => !info.grades.contains(g));
          if (_grades.isEmpty && info.grades.length == 1) _grades.add(info.grades.first);
          // 대학생 코드: 학교가 하나뿐이면 (예: 한양대생 코드) 미리 골라 둔다
          final schools = [for (final g in info.grades) if (kUniversities.contains(g)) g];
          if (_grades.isEmpty && schools.length == 1 && !info.grades.contains(kUnivGeneric)) _grades.add(schools.first);
        });
      } on ApiError catch (e) {
        if (!mounted || _studentCode.text != v) return;
        setState(() => _codeNote = e.message);
      } catch (_) {}
    });
  }

  Future<void> _submit() async {
    final app = AppScope.read(context);
    const server = kDefaultServer; // 주소를 물어보지 않는다 (lib/app/theme.dart)
    String? err;
    if (_id.text.trim().isEmpty || _pw.text.isEmpty) {
      err = '아이디와 비밀번호를 입력하세요';
    } else if (_signup && _name.text.trim().isEmpty) {
      err = '이름을 입력하세요';
    } else if (_signup && _pw.text != _pw2.text) {
      err = '비밀번호 확인이 맞지 않아요';
    } else if (_signup && _role == 'teacher' && _code.text.trim().isEmpty) {
      err = '승인 코드를 입력하세요';
    } else if (_signup && _role == 'student' && _grades.isEmpty) {
      err = '학교·과정을 하나 이상 골라 주세요';
    } else if (_signup && !_agreed) {
      err = '이용약관과 개인정보 수집·이용에 동의해 주세요';
    }
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_signup) {
        await app.signup(
          server: server,
          role: _role!,
          loginId: _id.text,
          password: _pw.text,
          name: _name.text,
          grade: _role == 'student' ? (_grades.firstOrNull ?? '') : '',
          grades: _role == 'student' ? List<String>.of(_grades) : const <String>[],
          teacherCode: _role == 'teacher' ? _code.text : '',
          studentCode: _role == 'student' ? _studentCode.text : '',
          learning: _role == 'student' && _learning,
          agreed: _agreed,
        );
        if (_role == 'student' && _studentCode.text.trim().isNotEmpty) unawaited(app.billing.rememberIfInvite(_studentCode.text));
      } else {
        await app.login(server: server, loginId: _id.text, password: _pw.text);
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _start(String? role) => setState(() {
        _role = role;
        _open = true;
        _signup = role != null;
        _error = null;
      });

  @override
  Widget build(BuildContext context) {
    final l = AppLayout.of(context);
    // 가로로 넓은 화면은 옆으로 나눈다: 왼쪽에 이름, 오른쪽에 할 일. 자판이 올라와도 오른쪽만 밀린다.
    final split = l.wide || l.short;
    final above = l.short ? (_open ? l.top : 40.0) : (split && !_open && l.size.height > l.size.width
            ? l.size.height * 0.3 // 세워 든 큰 태블릿: 위로 몰리지 않게
            : split || l.narrow ? l.size.height * 0.16 : l.size.height * 0.2);
    final head = _open ? _formHead() : _cover(l);
    final body = _open ? _form() : _choices();
    return SchoolLookPreview(
        grades: _open && _signup && _role == 'student' ? _grades : const [],
        child: SoftFields(
        child: Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: split
            ? Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(l.gutter, above, 40, 24),
                        child: head,
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(8, above, l.gutter, 24),
                        child: body,
                      ),
                    ),
                  ]),
                ),
              )
            : Align(
                alignment: Alignment.topCenter,
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(l.gutter, _open ? l.top : above, l.gutter, 40),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      head,
                      SizedBox(height: _open ? 20 : 64),
                      body,
                    ]),
                  ),
                ),
              ),
      ),
    )));
  }

  Widget _cover(AppLayout l) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        LogoWord(height: l.short ? 64 : 84),
        SizedBox(height: l.short ? 16 : 24),
        Text('대학 수업 교재를 펜으로 바로 풀어요', style: AppText.row.copyWith(color: AppColors.inkSoft)),
      ]);

  Widget _choices() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        LedgerRow('학생으로 시작', key: const Key('welcome-student'), accent: true, onTap: () => _start('student')),
        LedgerRow('선생님으로 시작', key: const Key('welcome-teacher'), onTap: () => _start('teacher')),
        LedgerRow('로그인', key: const Key('welcome-login'), onTap: () => _start(null)),
        LedgerRow(
          '로그인 없이 써 보기',
          key: const Key('welcome-offline'),
          note: '기록은 이 기기에만 저장돼요',
          quiet: true,
          last: true,
          onTap: () => AppScope.read(context).useOffline(),
        ),
      ]);

  Widget _formHead() => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Transform.translate(
          offset: const Offset(-12, 0), // 화살표를 글자 왼쪽 끝에 맞춘다
          child: IconButton(
            key: const Key('welcome-back'),
            tooltip: '뒤로',
            onPressed: _busy ? null : () => setState(() => _open = false),
            icon: const Icon(Icons.arrow_back),
          ),
        ),
        const SizedBox(height: 4),
        PageTitle(!_signup ? '로그인' : (_role == 'teacher' ? '선생님 가입' : '학생 가입')),
      ]);

  Widget _form() {
    final teacher = _role == 'teacher';
    const gap = SizedBox(height: 14);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (_role != null) ...[
        TextTabs<bool>(
          items: const [(true, '회원가입'), (false, '로그인')],
          selected: _signup,
          keyOf: (v) => Key(v ? 'auth-tab-signup' : 'auth-tab-login'),
          onChanged: (v) => setState(() {
            _signup = v;
            _error = null;
          }),
        ),
        const SizedBox(height: 16),
      ],
      if (_signup) ...[
        TextField(
          key: const Key('auth-name'),
          controller: _name,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: teacher ? '이름 (학생에게 보여요)' : '이름'),
        ),
        gap,
      ],
      TextField(
        key: const Key('auth-id'),
        controller: _id,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(labelText: '아이디', helperText: _signup ? '영문 소문자·숫자 4~20자' : null),
      ),
      gap,
      TextField(
        key: const Key('auth-pw'),
        controller: _pw,
        obscureText: true,
        textInputAction: _signup ? TextInputAction.next : TextInputAction.done,
        onSubmitted: _signup ? null : (_) => _submit(),
        decoration: InputDecoration(labelText: '비밀번호', helperText: _signup ? '6자 이상' : null),
      ),
      if (_signup) ...[
        gap,
        TextField(
          key: const Key('auth-pw2'),
          controller: _pw2,
          obscureText: true,
          decoration: const InputDecoration(labelText: '비밀번호 확인'),
        ),
        gap,
        if (teacher)
          TextField(
            key: const Key('auth-teacher-code'),
            controller: _code,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: '승인 코드',
              helperText: '정식 출시 전에는 승인받은 선생님만 가입할 수 있어요',
              helperMaxLines: 2,
            ),
          )
        else ...[
          TextField(
            key: const Key('auth-student-code'),
            controller: _studentCode,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            onChanged: _onCodeChanged,
            decoration: InputDecoration(
              labelText: '추천코드 (선택)',
              helperText: _codeNote ?? '선생님이나 친구에게 받은 코드가 있으면 입력하세요',
              helperMaxLines: 2,
              helperStyle: _cohort != null ? const TextStyle(color: AppColors.correct) : null,
            ),
          ),
          const SizedBox(height: 24),
          const SectionHeader('학교·과정', subtitle: '여러 개 골라도 돼요. 대학생이면 학교를 골라 주세요'),
          TrackPicker(
            grades: _grades,
            allowed: _cohort?.grades,
            keyPrefix: 'auth-grade',
            onChanged: () => setState(() {}),
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 8),
        LegalAgreeRow(value: _agreed, onChanged: (v) => setState(() => _agreed = v)),
        if (!teacher) LearningSignupRow(value: _learning, onChanged: (v) => setState(() => _learning = v)),
      ],
      const SizedBox(height: 20),
      if (_error != null) ...[
        Text(_error!, key: const Key('auth-error'), style: AppText.row.copyWith(color: AppColors.wrong)),
        const SizedBox(height: 14),
      ],
      FilledButton(
        key: const Key('auth-submit'),
        onPressed: _busy ? null : _submit,
        child: _busy
            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.inkMuted))
            : Text(_signup ? '가입하고 시작하기' : '로그인'),
      ),
      if (!_signup) ...[
        const SizedBox(height: 12),
        const Text('비밀번호를 잊었으면 선생님(관리자)께 문의하세요.', style: AppText.note),
      ],
    ]);
  }
}
