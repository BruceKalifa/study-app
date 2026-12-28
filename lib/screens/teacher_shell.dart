import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/records.dart' show Attempt;
import '../app/theme.dart';
import '../core/problem.dart' show stageLabel;
import '../services/account_api.dart';
import '../widgets/common.dart';
import '../widgets/logo.dart';
import '../widgets/problem_brief.dart';
import '../widgets/update_dialog.dart' show UpdateTile;
import '../widgets/delete_account.dart';
import 'community_screen.dart' show CommunityScreen, plainLine;
import 'feedback_screen.dart';
import 'legal_screen.dart';
import 'library_screen.dart' show CourseBrowser;
import 'questions_screen.dart';

/// 선생님 화면: 학생 · 질문함 · 문제 보기 · 커뮤니티 · 설정.
class TeacherShell extends StatefulWidget {
  const TeacherShell({super.key});

  @override
  State<TeacherShell> createState() => _TeacherShellState();
}

class _TeacherShellState extends State<TeacherShell> {
  int _tab = 0;

  static const _tabs = ['학생', '질문함', '문제 보기', '커뮤니티', '설정'];
  static const _settings = 4;

  Widget _page() => switch (_tab) {
        0 => const TeacherStudentsScreen(),
        1 => const QuestionsScreen(),
        2 => const CourseBrowser(),
        3 => const CommunityScreen(),
        _ => const TeacherSettingsScreen(),
      };

  void _go(int i) => setState(() => _tab = i);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final layout = AppLayout.of(context);
    final body = AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: KeyedSubtree(key: ValueKey(_tab), child: _page()),
    );
    _MenuItem item(int i, {bool center = false}) => _MenuItem(
          key: Key('t-tab-$i'),
          label: _tabs[i],
          count: i == 1 ? app.openQuestions : 0,
          selected: _tab == i,
          center: center,
          onTap: () => _go(i),
        );
    if (!layout.sideMenu) {
      return Scaffold(
        body: SafeArea(bottom: false, child: body),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                for (var i = 0; i < _tabs.length; i++)
                  Expanded(flex: 3 + _tabs[i].length, child: item(i, center: true)),
              ]),
            ),
          ]),
        ),
      );
    }
    final short = layout.short;
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 132,
            child: SafeArea(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: EdgeInsets.fromLTRB(24, short ? 14 : 28, 0, short ? 8 : 24),
                child: Align(
                    alignment: Alignment.centerLeft, child: LogoWord(height: short ? 22 : 28)),
              ),
              // 화면이 낮으면 메뉴만 밀리고 설정은 늘 아래에 남는다
              Expanded(
                child: ListView(padding: EdgeInsets.zero, children: [
                  for (var i = 0; i < _settings; i++) item(i),
                ]),
              ),
              item(_settings),
              if (!short)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 12, 0),
                  child: Text(app.profile.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note),
                ),
              SizedBox(height: short ? 6 : 24),
            ])),
          ),
          const VerticalDivider(),
          Expanded(child: SafeArea(bottom: false, child: body)),
        ]),
      ),
    );
  }
}

/// 글자 메뉴 한 칸. 고른 것만 먹색.
class _MenuItem extends StatelessWidget {
  const _MenuItem(
      {super.key,
      required this.label,
      required this.selected,
      required this.onTap,
      this.count = 0,
      this.center = false});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// 답을 기다리는 질문 수.
  final int count;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(AppTheme.radiusSmall);
    return Semantics(
      selected: selected,
      button: true,
      child: Padding(
        padding:
            center ? const EdgeInsets.symmetric(vertical: 5) : const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
        child: Material(
          color: selected && !center ? AppColors.paperDeep : AppColors.paper,
          borderRadius: shape,
          child: InkWell(
            onTap: onTap,
            borderRadius: shape,
            child: Container(
              height: center ? 46 : 44,
              padding: center ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 12),
              alignment: center ? Alignment.center : Alignment.centerLeft,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.row.copyWith(
                          fontSize: center ? 14 : 15.5,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          color: selected ? AppColors.ink : AppColors.inkMuted)),
                ),
                if (count > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 5),
                    child: Text('$count',
                        style: AppText.note.copyWith(color: AppColors.accent, fontWeight: FontWeight.w600)),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// 표의 숫자 칸 하나 (오른쪽 맞춤). 머리줄과 줄이 같은 너비를 쓴다.
class _Cell extends StatelessWidget {
  const _Cell(this.text, this.width, {this.head = false});
  final String text;
  final double width;
  final bool head;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: head ? AppText.note : AppText.row.copyWith(fontSize: 15, color: AppColors.inkSoft)),
      );
}

String _acc(int solved, double v) => solved == 0 ? '–' : pct(v);

String _ago(int? ms) {
  if (ms == null || ms == 0) return '아직 기록 없음';
  final d = DateTime.now().millisecondsSinceEpoch - ms;
  if (d < 60000) return '방금';
  if (d < 3600000) return '${d ~/ 60000}분 전';
  if (d < 86400000) return '${d ~/ 3600000}시간 전';
  if (d < 7 * 86400000) return '${d ~/ 86400000}일 전';
  return fmtDate(ms, withTime: false);
}

// ───────────────────────────────────────────────────────────── students

class TeacherStudentsScreen extends StatefulWidget {
  const TeacherStudentsScreen({super.key});

  @override
  State<TeacherStudentsScreen> createState() => _TeacherStudentsScreenState();
}

class _TeacherStudentsScreenState extends State<TeacherStudentsScreen> {
  String _code = '';
  List<StudentSummary>? _list;
  String? _error;
  String _q = '';
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final api = AppScope.read(context).api;
    if (api == null) return;
    try {
      final (code, list) = await api.students();
      if (!mounted) return;
      setState(() {
        _code = code;
        _list = list;
        _error = null;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _newCode() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('초대 코드를 새로 만들까요?'),
        content: const Text('예전 코드로는 더 이상 연결할 수 없어요. 이미 연결된 학생은 그대로예요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('새로 만들기')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final code = await AppScope.read(context).api!.newInviteCode();
      if (mounted) setState(() => _code = code);
    } on ApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    AppScope.of(context);
    final layout = AppLayout.of(context);
    final list = _list;
    final shown = list == null
        ? <StudentSummary>[]
        : [
            for (final s in list)
              if (_q.isEmpty || s.name.contains(_q)) s
          ];
    final today = list?.fold<int>(0, (n, s) => n + s.today.solved) ?? 0;
    final active = list?.where((s) => s.today.solved > 0).length ?? 0;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(layout.gutter, layout.top, layout.gutter, 40),
        children: [
          LayoutBuilder(builder: (context, box) {
            final search = TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '학생 이름', isDense: true),
              onChanged: (v) => setState(() => _q = v.trim()),
            );
            return PageTitle(
              '학생',
              note: list == null ? '불러오는 중…' : '${list.length}명 · 오늘 $active명이 $today문항 풀이',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (box.maxWidth < 560) Expanded(child: search) else SizedBox(width: 190, child: search),
                const SizedBox(width: 4),
                SectionAction('새로고침', key: const Key('t-refresh'), onTap: _load),
              ]),
            );
          }),
          SizedBox(height: layout.short ? 4 : 16),
          // 학생이 아직 없으면 초대가 지금 할 일이다
          if (list != null && list.isEmpty)
            FocusPanel(child: _InviteRow(code: _code, onNew: _newCode))
          else
            _InviteRow(code: _code, onNew: _newCode),
          SizedBox(height: layout.short ? 4 : 20),
          if (_error != null)
            LedgerRow(_error!, trailing: SectionAction('다시 시도', onTap: _load))
          else if (list == null)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (list.isEmpty)
            const EmptyState(
              title: '아직 연결된 학생이 없어요',
              message: '학생에게 초대 코드를 알려 주세요.\n학생이 앱의 설정에서 코드를 입력하면 풀이 기록과 질문이 여기로 와요.',
            )
          else
            LayoutBuilder(builder: (context, box) {
              final cols = _studentColumns(box.maxWidth);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(children: [
                    Expanded(child: Text('이름', style: AppText.note)),
                    for (final c in cols) _Cell(c.$1, c.$2, head: true),
                  ]),
                ),
                for (final s in shown)
                  LedgerRow(
                    s.name,
                    key: Key('t-student-${s.id}'),
                    note: [
                      if (s.grade.isNotEmpty) s.grade,
                      (s.lastActiveAt ?? 0) == 0 ? '아직 기록 없음' : '마지막 풀이 ${_ago(s.lastActiveAt)}'
                    ].join(' · '),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      for (final c in cols) _Cell(c.$3(s), c.$2),
                    ]),
                    onTap: () async {
                      await TeacherStudentScreen.open(context, s.id, s.name);
                      _load();
                    },
                  ),
                if (shown.isEmpty)
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text('찾는 이름이 없어요', style: AppText.note)),
              ]);
            }),
        ],
      ),
    );
  }
}

/// 학생 표의 숫자 칸 (이름, 너비, 값). 넓을수록 칸이 는다.
List<(String, double, String Function(StudentSummary))> _studentColumns(double w) => [
      ('오늘', w < 560 ? 48 : 72, (s) => '${s.today.solved}'),
      if (w >= 900) ('오늘 정답률', 110, (s) => _acc(s.today.solved, s.today.accuracy)),
      if (w >= 560) ('이번 주', 76, (s) => '${s.week.solved}'),
      if (w >= 900) ('이번 주 시간', 130, (s) => s.week.timeMs == 0 ? '–' : fmtDuration(s.week.timeMs)),
      if (w >= 560) ('전체', 76, (s) => '${s.solved}'),
      ('전체 정답률', w < 560 ? 80 : 96, (s) => _acc(s.solved, s.accuracy)),
      if (w >= 560) ('남은 오답', 84, (s) => '${s.wrongOpen}'),
    ];

class _InviteRow extends StatelessWidget {
  const _InviteRow({required this.code, required this.onNew});
  final String code;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) => Row(children: [
        Text('초대 코드', style: AppText.note),
        const SizedBox(width: 12),
        Flexible(
          child: SelectableText(code.isEmpty ? '······' : code,
              key: const Key('t-invite-code'),
              maxLines: 1,
              style: AppText.row.copyWith(fontWeight: FontWeight.w600, letterSpacing: 1.5)),
        ),
        const SizedBox(width: 8),
        SectionAction('복사',
            onTap: code.isEmpty
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: code));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('초대 코드를 복사했어요')));
                  }),
        SectionAction('새 코드', onTap: onNew),
      ]);
}

// ───────────────────────────────────────────────────────────── one student

class TeacherStudentScreen extends StatefulWidget {
  const TeacherStudentScreen({super.key, required this.studentId, required this.name});
  final String studentId;
  final String name;

  static Future<void> open(BuildContext context, String id, String name) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => TeacherStudentScreen(studentId: id, name: name)));

  @override
  State<TeacherStudentScreen> createState() => _TeacherStudentScreenState();
}

class _TeacherStudentScreenState extends State<TeacherStudentScreen> {
  StudentDetail? _d;
  String? _error;
  bool _openOnly = true;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final d = await AppScope.read(context).api!.student(widget.studentId);
      if (mounted) setState(() => _d = d);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${widget.name} 학생과 연결을 끊을까요?'),
        content: const Text('더 이상 이 학생의 풀이 기록을 볼 수 없어요. 주고받은 질문은 남아요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.wrong),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('연결 끊기'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).api!.removeStudent(widget.studentId);
      if (mounted) Navigator.of(context).pop();
    } on ApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  void _showWrong(WrongItem w) {
    final app = AppScope.read(context);
    final p = app.problem(w.problemId) ?? app.problem(w.baseId);
    final small = AppLayout.of(context).narrow || AppLayout.of(context).short;
    showDialog<void>(
      context: context,
      builder: (c) => Dialog(
        insetPadding: EdgeInsets.all(small ? 12 : 40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 820),
          child: Padding(
            padding: EdgeInsets.fromLTRB(small ? 20 : 28, 12, small ? 8 : 16, 0),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(
                  child: Text(w.topic.isEmpty ? w.unit : w.topic,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.section.copyWith(fontSize: 18)),
                ),
                IconButton(tooltip: '닫기', onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close_rounded)),
              ]),
              Text(
                '${fmtDate(w.wrongAt)}에 틀림 · ${w.tries}번 풀어서 ${w.correct}번 맞힘'
                '${w.open ? ' · 오답노트에 있음' : ' · 복습으로 해결'}',
                style: AppText.note,
              ),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(right: 12, bottom: 24),
                  child: p == null
                      ? Text(
                          '이 기기에 없는 문제예요 (${w.problemId}). 문항을 받은 뒤 다시 열어 보세요.\n학생 답: ${w.answer} · 정답: ${w.expected}')
                      : ProblemBrief(problem: p, studentAnswer: w.answer, showSolution: true),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final layout = AppLayout.of(context);
    final d = _d;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: layout.short ? 48 : null,
        title: Text(widget.name, style: AppText.titleSmall),
        actions: [
          SectionAction('새로고침', onTap: _load),
          PopupMenuButton<int>(
            onSelected: (_) => _remove(),
            itemBuilder: (_) => const [PopupMenuItem(value: 0, child: Text('연결 끊기'))],
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: d == null
            ? Center(child: _error != null ? Text(_error!) : const CircularProgressIndicator())
            : _body(app, d, layout),
      ),
    );
  }

  Widget _body(AppState app, StudentDetail d, AppLayout layout) {
    final g = layout.gutter;
    final list = <Widget>[
      TextTabs<int>(
        items: const [(0, '틀린 문제'), (1, '최근 풀이'), (2, '과목 · 교재'), (3, '질문')],
        selected: _tab,
        keyOf: (v) => Key(const ['t-tab-wrong', 't-tab-recent', 't-tab-subjects', 't-tab-questions'][v]),
        onChanged: (v) => setState(() => _tab = v),
      ),
      const SizedBox(height: 12),
      ...switch (_tab) {
        0 => _wrongTab(app, d),
        1 => _recentTab(app, d),
        2 => _subjectsTab(app, d),
        _ => [QuestionsScreen(studentId: widget.studentId, embedded: true)],
      },
    ];
    // 넓거나 눕힌 화면: 왼쪽 요약, 오른쪽 목록
    if (layout.size.width >= 800) {
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: layout.wide ? 420 : 300,
          child: ListView(padding: EdgeInsets.fromLTRB(g, 8, 0, 32), children: _summary(d)),
        ),
        Expanded(child: ListView(padding: EdgeInsets.fromLTRB(layout.wide ? 56 : 28, 0, g, 40), children: list)),
      ]);
    }
    return ListView(
        padding: EdgeInsets.fromLTRB(g, 4, g, 40), children: [..._summary(d), const SizedBox(height: 20), ...list]);
  }

  List<Widget> _summary(StudentDetail d) {
    final s = d.student;
    final exam = DateTime.fromMillisecondsSinceEpoch(d.examDate), now = DateTime.now();
    final dday = d.examDate == 0
        ? null
        : DateTime.utc(exam.year, exam.month, exam.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    final examName = d.examName.isEmpty ? '시험' : d.examName;
    Widget line(String name, int solved, double acc, int? ms) => LedgerRow(
          name,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            _Cell('$solved', 44),
            _Cell(_acc(solved, acc), 54),
            _Cell(ms == null || ms == 0 ? '–' : _shortTime(ms), 76),
          ]),
        );
    return [
      const SectionHeader('푼 문항',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            _Cell('문항', 44, head: true),
            _Cell('정답률', 54, head: true),
            _Cell('시간', 76, head: true),
          ])),
      line('오늘', s.today.solved, s.today.accuracy, s.today.timeMs),
      line('이번 주', s.week.solved, s.week.accuracy, s.week.timeMs),
      line('전체', s.solved, s.accuracy, null),
      LedgerRow('남은 오답', value: '${s.wrongOpen}문항'),
      if (dday != null || d.goal.isNotEmpty || d.grade.isNotEmpty)
        LedgerRow(
          dday != null ? examName : (d.goal.isNotEmpty ? d.goal : d.grade),
          note: switch ([if (d.grade.isNotEmpty) d.grade, if (dday != null && d.goal.isNotEmpty) d.goal].join(' · ')) {
            '' => null,
            final n => n,
          },
          value: dday == null ? null : (dday > 0 ? 'D-$dday' : (dday == 0 ? '오늘' : '지남')),
        ),
      if (d.byDay.isNotEmpty) ...[const SizedBox(height: 20), _DayLines(d.byDay)],
    ];
  }

  List<Widget> _wrongTab(AppState app, StudentDetail d) {
    final list = [
      for (final w in d.wrong)
        if (!_openOnly || w.open) w
    ];
    return [
      SectionHeader(
        _openOnly ? '아직 못 푼 오답 ${list.length}' : '틀린 적 있는 문제 ${list.length}',
        trailing: SectionAction(_openOnly ? '모두 보기' : '남은 것만',
            key: const Key('t-open-only'), onTap: () => setState(() => _openOnly = !_openOnly)),
      ),
      if (list.isEmpty) const EmptyState(title: '틀린 문제가 없어요'),
      for (final w in list) _wrongRow(app, w),
    ];
  }

  Widget _wrongRow(AppState app, WrongItem w) {
    final p = app.problem(w.problemId) ?? app.problem(w.baseId);
    final choice = p != null && p.isChoice;
    String ans(String a) => choice ? circled(int.tryParse(a) ?? 0) : a;
    return LayoutBuilder(builder: (context, box) {
      final stem = p == null ? w.problemId : plainLine(p.stem, 120);
      return LedgerRow(
        w.topic.isEmpty ? w.unit : w.topic,
        key: Key('t-wrong-${w.baseId}'),
        onTap: () => _showWrong(w),
        note: [
          app.bank.subject(w.subjectId)?.name ?? w.subjectId,
          '${w.wrongs}번 틀림',
          _ago(w.wrongAt),
          if (w.lastCorrect) '다시 맞힘',
        ].join(' · '),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (box.maxWidth >= 720)
            SizedBox(
              width: box.maxWidth * 0.34,
              child: Text(stem, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.note),
            ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 110),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('학생 ${ans(w.answer)}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note.copyWith(color: AppColors.wrong)),
              Text('정답 ${ans(w.expected)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.note),
            ]),
          ),
        ]),
      );
    });
  }

  List<Widget> _recentTab(AppState app, StudentDetail d) {
    if (d.recent.isEmpty) return const [EmptyState(title: '아직 푼 문제가 없어요')];
    return [
      const SectionHeader('최근 풀이'),
      for (final a in d.recent) _recentRow(app, a),
    ];
  }

  Widget _recentRow(AppState app, Attempt a) {
    final p = app.problem(a.problemId);
    return LedgerRow(
      a.topic.isEmpty ? a.unit : a.topic,
      note: '${app.bank.subject(a.subjectId)?.name ?? a.subjectId} · ${fmtDate(a.at)} · ${fmtDuration(a.timeMs)}'
          '${a.isVariant ? ' · 변형' : ''}',
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 130),
        child: Text(
          a.correct ? '맞음' : '학생 ${p != null && p.isChoice ? circled(int.tryParse(a.answer) ?? 0) : a.answer}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.note.copyWith(color: a.correct ? AppColors.inkSoft : AppColors.wrong),
        ),
      ),
      onTap: p == null
          ? null
          : () => _showWrong(WrongItem(
                baseId: a.baseId,
                problemId: a.problemId,
                subjectId: a.subjectId,
                unit: a.unit,
                topic: a.topic,
                answer: a.answer,
                expected: a.expected,
                wrongAt: a.at,
                lastAt: a.at,
                tries: 1,
                correct: a.correct ? 1 : 0,
                wrongs: a.correct ? 0 : 1,
                lastCorrect: a.correct,
                open: !a.correct,
              )),
    );
  }

  List<Widget> _subjectsTab(AppState app, StudentDetail d) => [
        const SectionHeader('과목',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              _Cell('문항', 56, head: true),
              _Cell('정답률', 64, head: true),
            ])),
        if (d.bySubject.isEmpty) _none('아직 기록이 없어요'),
        for (final e in d.bySubject.entries)
          LedgerRow(
            app.bank.subject(e.key)?.name ?? e.key,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              _Cell('${e.value.solved}', 56),
              _Cell(_acc(e.value.solved, e.value.accuracy), 64),
            ]),
          ),
        const SizedBox(height: 28),
        const SectionHeader('담은 교재'),
        if (d.workbooks.isEmpty) _none('아직 담은 교재가 없어요'),
        for (final id in d.workbooks)
          LedgerRow(
            app.bank.workbook(id)?.title ?? id,
            note: switch (app.bank.workbook(id)) { final w? => stageLabel(w.stage), _ => null },
            value: switch (app.bank.workbook(id)) { final w? => '${w.problemIds.length}문항', _ => null },
          ),
      ];

  Widget _none(String text) =>
      Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(text, style: AppText.note));
}

/// 좁은 칸에 들어가는 시간 (초는 뺀다).
String _shortTime(int ms) {
  final m = (ms / 60000).round();
  if (m < 60) return '$m분';
  return m % 60 == 0 ? '${m ~/ 60}시간' : '${m ~/ 60}시간 ${m % 60}분';
}

/// 최근 14일: 하루에 세로줄 하나, 오늘만 파랑.
class _DayLines extends StatelessWidget {
  const _DayLines(this.days);
  final List<DayTally> days;

  static String _date(String day) {
    final d = DateTime.tryParse(day);
    return d == null ? day : '${d.month}월 ${d.day}일';
  }

  @override
  Widget build(BuildContext context) {
    final top = days.fold<int>(1, (m, x) => x.t.solved > m ? x.t.solved : m);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('최근 14일', style: AppText.section)),
        Text('하루 최대 $top문항', style: AppText.note),
      ]),
      const SizedBox(height: 10),
      SizedBox(
        height: 64,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final x in days)
            Expanded(
              child: Tooltip(
                message: '${_date(x.day)} · ${x.t.solved}문항, ${x.t.correct}문항 맞음',
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    heightFactor: x.t.solved / top,
                    child: Container(
                      width: 5,
                      decoration: BoxDecoration(
                          color: x == days.last ? AppColors.accent : AppColors.lineStrong,
                          borderRadius: BorderRadius.circular(AppTheme.radiusSmall)),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
      const Divider(),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(child: Text(_date(days.first.day), style: AppText.note)),
        Text(_date(days.last.day), style: AppText.note),
      ]),
    ]);
  }
}

// ───────────────────────────────────────────────────────────── settings

class TeacherSettingsScreen extends StatelessWidget {
  const TeacherSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final layout = AppLayout.of(context);
    final a = app.account;
    return ListView(
      padding: EdgeInsets.fromLTRB(layout.gutter, layout.top, layout.gutter, 40),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const PageTitle('설정'),
              SizedBox(height: layout.short ? 8 : 24),
              const AccountCard(),
              const SizedBox(height: 28),
              Section('앱', children: [
                if (!Platform.isIOS) ...const [UpdateTile(), Divider()],
                LedgerRow(
                  '문항 받기',
                  note: app.syncMessage.isEmpty ? '서버에 올린 새 문항과 교재' : app.syncMessage,
                  trailing: SectionAction(app.syncing ? '받는 중…' : '받기', onTap: app.syncing ? null : app.syncContent),
                ),
                LedgerRow('서버', note: a?.server.isNotEmpty == true ? a!.server : app.serverAddress),
              ]),
              const SizedBox(height: 28),
              const FeedbackSection(),
              const SizedBox(height: 28),
              const LegalSection(),
            ]),
          ),
        ),
      ],
    );
  }
}

/// 로그인 정보 · 비밀번호 바꾸기 · 로그아웃 (학생·선생님 설정 공통).
class AccountCard extends StatelessWidget {
  const AccountCard({super.key});

  Future<void> _password(BuildContext context) async {
    final cur = TextEditingController();
    final next = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('비밀번호 바꾸기'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: cur, obscureText: true, decoration: const InputDecoration(labelText: '지금 비밀번호')),
            const SizedBox(height: 10),
            TextField(
                controller: next, obscureText: true, decoration: const InputDecoration(labelText: '새 비밀번호 (6자 이상)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('바꾸기')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await AppScope.read(context).api!.changePassword(cur.text, next.text);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('비밀번호를 바꿨어요. 다른 기기는 다시 로그인해야 해요.')));
      }
    } on ApiError catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _logout(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('로그아웃할까요?'),
        content: const Text('이 기기의 기록은 서버에 저장한 뒤 로그아웃해요. 다시 로그인하면 이어서 쓸 수 있어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('로그아웃')),
        ],
      ),
    );
    if (ok == true && context.mounted) await AppScope.read(context).logout();
  }

  Future<void> _leave(BuildContext context, PersonRef t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${t.name}과(와) 연결을 끊을까요?'),
        content: const Text('선생님이 더 이상 내 풀이 기록을 볼 수 없어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('끊기')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await AppScope.read(context).leaveTeacher(t.id);
    } on ApiError catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final a = app.account;
    if (a == null) {
      return Section('계정', children: [
        const SizedBox(height: 14),
        ActionRow(
          breakAt: 480,
          actions: [
            FilledButton(
              key: const Key('settings-login'),
              onPressed: app.showWelcome,
              child: const Text('로그인 · 회원가입'),
            ),
          ],
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('로그인하지 않고 쓰는 중', style: AppText.row),
            const SizedBox(height: 2),
            Text('기록이 이 기기에만 저장돼요. 로그인하면 선생님과 연결하고 다른 기기에서도 이어서 풀 수 있어요.', style: AppText.note),
          ]),
        ),
      ]);
    }
    return Section('계정', children: [
      LedgerRow(
        a.name,
        note: '${a.roleLabel} · ${a.loginId}',
        trailing: SectionAction('로그아웃', key: const Key('logout'), onTap: () => _logout(context)),
      ),
      LedgerRow('비밀번호', trailing: SectionAction('바꾸기', onTap: () => _password(context))),
      LedgerRow('계정 삭제',
          note: a.isTeacher ? '계정과 서버에 있는 내 정보를 모두 지워요' : '계정과 풀이 기록, 필기를 모두 지워요',
          trailing: SectionAction('삭제', key: const Key('delete-account'), onTap: () => showDeleteAccount(context))),
      if (!a.isTeacher) ...[
        LedgerRow(
          '서버 저장',
          note: app.unsyncedCount == 0
              ? app.notes.waiting > 0
                  ? '아직 서버에 안 올라간 필기 ${app.notes.waiting}장'
                  : '풀이 기록과 필기가 저장돼 있어요${app.lastRecordsSync.isEmpty ? '' : ' (${app.lastRecordsSync})'}'
              : '아직 서버에 안 올라간 풀이 ${app.unsyncedCount}개${app.lastRecordsSync.isEmpty ? '' : ' · ${app.lastRecordsSync}'}',
          trailing: SectionAction('지금 저장', onTap: () {
            app.notes.sync();
            app.syncRecords();
          }),
        ),
        for (final t in app.myTeachers)
          LedgerRow(t.name,
              note: '연결된 선생님 · 내 풀이 기록을 볼 수 있어요', trailing: SectionAction('연결 끊기', onTap: () => _leave(context, t))),
        const SizedBox(height: 28),
        const LinkTeacherCard(),
      ],
    ]);
  }
}
