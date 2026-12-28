import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core/subject_book.dart';
import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/school_look.dart';
import '../app/theme.dart';
import '../ink/ink_controller.dart';
import '../services/handwriting.dart';
import '../services/live_sync.dart';
import '../services/pencil.dart';
import '../services/updater.dart';
import '../widgets/billing_parts.dart' show SoftFields, kFlushButton;
import '../widgets/billing_settings.dart';
import '../widgets/common.dart';
import '../widgets/learning_consent.dart';
import 'feedback_screen.dart';
import 'invite_screen.dart';
import 'onboarding_screen.dart';
import 'subscription_screen.dart';
import '../widgets/update_dialog.dart' show UpdateTile;
import 'blocks_screen.dart';
import 'legal_screen.dart';
import 'teacher_shell.dart' show AccountCard;

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _nick;
  bool _init = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_init) {
      _init = true;
      _nick = TextEditingController(text: AppScope.read(context).learner.nickname);
    }
  }

  @override
  void dispose() {
    _nick.dispose();
    super.dispose();
  }

  /// 내 교재 한 줄: 같은 과목 책(개념·N제·모의고사)은 한 권으로 세고, 이름은 세 개까지만.
  static String _booksLine(AppState app) {
    final books = groupBooks(app.myWorkbooks);
    if (books.isEmpty) return '내 교재가 비어 있어요';
    final names = books.take(3).map((g) => g.name).join(', ');
    return '내 교재 ${books.length}권 · $names${books.length > 3 ? ' 외' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final l = AppLayout.of(context);
    Widget column(List<Widget> c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, w) in c.indexed) ...[if (i > 0) const SizedBox(height: 36), w],
        ]);
    return SoftFields(child: LayoutBuilder(builder: (context, box) {
      final two = box.maxWidth >= 1000; // 메뉴를 뺀 자리가 넉넉할 때만 두 단
      final left = _personal(app), right = _studying(app);
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(l.gutter, l.top, l.gutter, 60),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: two ? 1240 : 760),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const PageTitle('설정'),
              const SizedBox(height: 24),
              if (two)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: column(left)),
                  const SizedBox(width: 64),
                  Expanded(child: column(right)),
                ])
              else
                column([...left, ...right]),
              const SizedBox(height: 40),
              const Text('Solvit 0.1 · 오픈소스 · 글꼴 Pretendard (SIL OFL)', style: AppText.note),
              const SizedBox(height: 6),
              // 학습 자료의 이용 조건(ODbL · CC BY)이 요구하는 표시 — assets/answer_model/README.md
              const Text(
                  '답 필기 인식에 쓴 공개 자료 (골라서 변형함)\n'
                  'HWRT database, Martin Thoma (ODbL 1.0) · Pen-Based Digits, Alpaydin·Alimoglu (CC BY 4.0)\n'
                  'UJI Pen Characters v2, Prat 외 (CC BY 4.0)',
                  style: AppText.note),
            ]),
          ),
        ),
      );
    }));
  }

  /// 나와 이 기기에 관한 것.
  List<Widget> _personal(AppState app) {
    final s = app.settings;
    return [
      const AccountCard(),

      // 구독·초대 (학생 계정이고 서버가 구독을 알 때만)
      if (app.billing.visible)
        Section('이용권', children: [
          LedgerRow('구독',
              key: const Key('open-subscription'),
              note: billingSummary(app.billing),
              value: '보기',
              onTap: () => SubscriptionScreen.open(context)),
          LedgerRow('친구 초대',
              key: const Key('open-invite'),
              note: '초대 보내기, 받은 코드 넣기',
              value: '보기',
              onTap: () => InviteScreen.open(context)),
        ]),

      // 프로필 (로그인 없이 쓸 때만)
      if (!app.signedIn)
        Section('학생 프로필', note: '프로필마다 기록을 따로 관리해요', children: [
          for (final p in app.profiles)
            if (p.id == app.profile.id)
              LedgerRow(p.name,
                  note: '사용 중',
                  trailing: TextButton(
                      style: kFlushButton,
                      onPressed: () => _prompt('이름 바꾸기', app.profile.name, app.renameProfile),
                      child: const Text('이름 바꾸기')))
            else
              LedgerRow(p.name,
                  trailing: TextButton(
                      style: kFlushButton, onPressed: () => _confirmDelete(app, p.id, p.name), child: const Text('삭제')),
                  onTap: () => app.switchProfile(p.id)),
          LedgerRow('학생 추가', onTap: () => _prompt('새 학생 이름', '', (v) => app.addProfile(v))),
        ]),

      Section('학교와 목표', children: [
        LedgerRow(
          '${app.learner.gradeLabel} · ${app.learner.goal} 목표',
          key: const Key('edit-learner'),
          note: _booksLine(app),
          value: '바꾸기',
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const OnboardingScreen(editing: true))),
        ),
        if (SchoolLook.forGrades(app.learner.grades) != SchoolLook.base) _switch('학교 색 쓰기', '메뉴와 버튼을 고른 학교에 맞춘 색으로 보여요', s.schoolColors, (v) => app.updateSettings((x) => x.schoolColors = v)),
      ]),

      Section('커뮤니티와 공부시간 순위', children: [
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: TextField(
              key: const Key('nickname'),
              controller: _nick,
              maxLength: 20,
              decoration: InputDecoration(
                labelText: '커뮤니티 닉네임',
                hintText: '비워 두면 ${app.communityName}',
                counterText: '',
              ),
              onSubmitted: (v) => app.updateLearner((l) => l.nickname = v.trim()),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () {
              FocusScope.of(context).unfocus();
              app.updateLearner((l) => l.nickname = _nick.text.trim());
            },
            child: const Text('저장'),
          ),
        ]),
        const SizedBox(height: 6),
        _switch('공부시간 순위에 참여', '오늘 공부시간이 이름 첫 글자만(예: 오XX) 보이게 순위에 올라가요', app.learner.rankingOptIn,
            (v) => app.updateLearner((l) => l.rankingOptIn = v)),
        if (app.community != null)
          LedgerRow('차단한 사람', key: const Key('blocks'), note: '커뮤니티에서 차단한 사람을 보고 풀 수 있어요', onTap: () => BlocksScreen.open(context)),
      ]),

      Section('선생님과 실시간 공유', children: [
        _switch('실시간 공유 켜기', '문제를 풀 때 필기가 선생님 화면에 바로 보여요', s.liveEnabled,
            (v) => app.updateSettings((x) => x.liveEnabled = v)),
        if (app.live != null)
          ValueListenableBuilder<LiveStatus>(
            valueListenable: app.live!.status,
            builder: (context, st, _) => LedgerRow(
              '연결 상태',
              note: switch (st) {
                LiveStatus.online => '선생님 화면에 공유 중',
                LiveStatus.error => '인터넷과 로그인을 확인하세요',
                _ => null,
              },
              trailing: switch (st) {
                LiveStatus.online => const Pill('연결됨', color: AppColors.correct),
                LiveStatus.connecting => const Pill('연결 중…'),
                LiveStatus.error => const Pill('연결 실패', color: AppColors.wrong),
                LiveStatus.off => const Pill('꺼짐'),
              },
            ),
          ),
      ]),

      Section('교재와 앱', children: [
        LedgerRow(
          '교재 업데이트',
          key: const Key('sync-content'),
          note: app.syncMessage.isEmpty
              ? '지금 과목 ${app.bank.subjects.length}개, 문항 ${app.bank.all.length}개가 들어 있어요'
              : app.syncMessage,
          value: app.syncing ? null : '받기',
          trailing: app.syncing
              ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : null,
          onTap: app.syncing
              ? null
              : () async {
                  final r = await app.syncContent();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message)));
                  }
                },
        ),
        const UpdateTile(),
        if (Updater.supported)
          _switch('자동 업데이트', '와이파이에서 받아 두고, 앱을 쓰지 않을 때 설치해요', s.autoUpdate, (v) => app.updateSettings((x) => x.autoUpdate = v)),
      ]),

      const FeedbackSection(),

      Section('데이터', children: [
        const LearningSettings(),
        LedgerRow(
          '이 프로필의 기록 초기화',
          note: '${app.profile.name}님의 풀이 기록 ${app.totalSolved}개, 오답노트 ${app.wrongNote.length}개',
          trailing: const Pill('초기화', color: AppColors.wrong),
          onTap: () => _confirmReset(app),
        ),
      ]),

      const LegalSection(),
    ];
  }

  /// 풀이와 필기.
  List<Widget> _studying(AppState app) {
    final s = app.settings;
    final ink = app.ink;
    return [
      Section('학습', children: [
        _control(
          '하루 목표',
          Row(children: [
            Expanded(
              child: Slider(
                value: s.dailyGoal.toDouble().clamp(5.0, 40.0),
                min: 5,
                max: 40,
                divisions: 7,
                label: '${s.dailyGoal}문제',
                onChanged: (v) => app.updateSettings((x) => x.dailyGoal = v.round()),
              ),
            ),
            SizedBox(width: 64, child: Text('${s.dailyGoal}문제', textAlign: TextAlign.right, style: AppText.row)),
          ]),
        ),
        _switch('풀이 시간 표시', null, s.showTimer, (v) => app.updateSettings((x) => x.showTimer = v)),
        _switch('손글씨로 답 쓰기', '끄면 답칸을 눌러 키패드로 입력해요', s.handwritingAnswer,
            (v) => app.updateSettings((x) => x.handwritingAnswer = v)),
        _switch('객관식은 고르면 바로 채점', '손글씨 답과 시험은 해당되지 않아요', s.gradeOnPick,
            (v) => app.updateSettings((x) => x.gradeOnPick = v)),
        _switch('정답이면 자동으로 다음 문제', null, s.autoAdvance, (v) => app.updateSettings((x) => x.autoAdvance = v)),
        _switch('전체화면으로 풀기', '문제와 필기 공간만 남겨요', s.fullscreenSolve,
            (v) => app.updateSettings((x) => x.fullscreenSolve = v)),
        _switch('교재 글꼴 (명조)', null, s.examFont, (v) => app.updateSettings((x) => x.examFont = v)),
        if (app.isTeacher)
          _switch('출처·머리표 보기 (선생님)', '문항 옆의 출처·변형(원: …)·기출 표시를 앱에서도 봐요. 학생에게는 항상 안 보여요', s.showOrigin,
              (v) => app.updateSettings((x) => x.showOrigin = v)),
        ValueListenableBuilder<HandwritingStatus>(
          valueListenable: Handwriting.instance.status,
          builder: (context, st, _) => LedgerRow(
            '필기 인식 모델',
            note: switch (st) {
              HandwritingStatus.ready => '기기 안에서 인식해요 (인터넷 불필요)',
              HandwritingStatus.downloading => '내려받는 중… (약 20MB, 처음 한 번)',
              HandwritingStatus.unavailable => '사용할 수 없음 · 인터넷 연결 후 다시 시도하세요',
              HandwritingStatus.unknown => '확인 전',
            },
            value: st == HandwritingStatus.ready ? '준비됨' : '준비하기',
            onTap: st == HandwritingStatus.ready ? null : Handwriting.instance.prepare,
          ),
        ),
      ]),
      Section('펜과 필기', children: [
        _switch('손가락으로 쓰기', '끄면 손가락은 화면 이동·확대만 해요 (손바닥 인식 방지)', ink.fingerDraws,
            (v) => app.updateInk((x) => x.fingerDraws = v)),
        _switch('필압 사용', '누르는 힘에 따라 굵기가 달라져요', ink.pressure, (v) => app.updateInk((x) => x.pressure = v)),
        _switch('멈추면 도형으로', '직선·도형·화살표·곡선을 그린 뒤 펜을 떼지 않고 잠시 멈추면 반듯해져요', ink.holdToStraighten,
            (v) => app.updateInk((x) => x.holdToStraighten = v)),
        _switch('도형·곡선도 맞추기', '끄면 멈췄을 때 직선만 맞춰요', ink.shapeSnap,
            (v) => app.updateInk((x) => x.shapeSnap = v)),
        _switch('두 손가락 탭으로 실행 취소', '세 손가락 탭은 다시 실행', ink.twoFingerUndo,
            (v) => app.updateInk((x) => x.twoFingerUndo = v)),
        _control(
          '기본 종이',
          TextTabs<PaperStyle>(
            items: const [
              (PaperStyle.blank, '무지'),
              (PaperStyle.lines, '줄'),
              (PaperStyle.grid, '모눈'),
              (PaperStyle.dots, '점'),
            ],
            selected: ink.paper,
            onChanged: (v) => app.updateInk((x) => x.paper = v),
          ),
        ),
        _control(
          '지우개',
          TextTabs<EraserMode>(
            items: const [(EraserMode.stroke, '획 단위'), (EraserMode.area, '부분')],
            selected: ink.eraserMode,
            onChanged: (v) => app.updateInk((x) => x.eraserMode = v),
          ),
        ),
        const _PenCheck(),
      ]),
    ];
  }

  Widget _switch(String title, String? sub, bool v, ValueChanged<bool> on) => MergeSemantics(
        child: LedgerRow(title, note: sub, trailing: Switch(value: v, onChanged: on), onTap: () => on(!v)),
      );

  /// 조작이 넓은 줄: 자리가 되면 오른쪽에, 좁으면 이름 아래에.
  Widget _control(String title, Widget control) => LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 480
            ? LedgerRow(title,
                trailing: SizedBox(width: 320, child: Align(alignment: Alignment.centerRight, child: control)))
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                LedgerRow(title, last: true),
                control,
                const SizedBox(height: 8),
                const Divider(),
              ]),
      );

  Future<void> _confirmReset(AppState app) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('기록을 모두 지울까요?'),
        content: Text('${app.profile.name}님의 풀이 기록, 오답노트, 필기가 모두 삭제돼요. '
            '${app.signedIn ? '로그인한 다른 기기와 선생님 화면에서도 지워져요. ' : ''}되돌릴 수 없어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.wrong),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('모두 지우기'),
          ),
        ],
      ),
    );
    if (ok == true) await app.resetRecords();
  }

  void _prompt(String title, String initial, Future<void> Function(String) onOk) {
    final c = TextEditingController(text: initial);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 360, child: TextField(controller: c, autofocus: true)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              onOk(c.text);
            },
            child: const Text('확인'),
          ),
        ],
      ),
    );
  }

  void _confirmDelete(AppState app, String id, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('"$name" 프로필을 삭제할까요?'),
        content: const Text('이 학생의 기록이 모두 삭제돼요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.wrong),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok == true) await app.deleteProfile(id);
  }
}

/// Touch the row with the S Pen (with and without the side button) to see what the app receives.
class _PenCheck extends StatefulWidget {
  const _PenCheck();

  @override
  State<_PenCheck> createState() => _PenCheckState();
}

class _PenCheckState extends State<_PenCheck> {
  String _info = kPenName == 'S펜' ? 'S펜으로 여기를 눌러 보세요. 옆 버튼을 누른 채로 쓰면 지우개예요' : '$kPenName로 여기를 눌러 보세요';
  bool? _eraser;

  void _show(PointerEvent e) {
    final stylus = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    final eraser = e.kind == PointerDeviceKind.invertedStylus ||
        (stylus && (e.buttons & (kPrimaryStylusButton | kSecondaryStylusButton)) != 0);
    final kind = switch (e.kind) {
      PointerDeviceKind.stylus => kPenName,
      PointerDeviceKind.invertedStylus => 'S펜(지우개 끝)',
      PointerDeviceKind.touch => '손가락',
      PointerDeviceKind.mouse => '마우스',
      _ => e.kind.name,
    };
    final p = e.pressureMax > e.pressureMin ? (e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin) : e.pressure;
    setState(() {
      _eraser = stylus ? eraser : null;
      _info = '$kind · 버튼 값 ${e.buttons} · 필압 ${(p * 100).round()}% · 접촉 크기 ${e.radiusMajor.toStringAsFixed(1)}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final e = _eraser;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _show,
      onPointerMove: _show,
      child: LedgerRow('$kPenName 점검', note: _info, value: e == null ? null : (e ? '지우개로 인식됨' : '펜으로 인식됨')),
    );
  }
}
