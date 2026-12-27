import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/theme.dart';
import '../core/problem.dart';
import '../ink/ink_canvas.dart';
import '../ink/ink_controller.dart';
import '../ink/ink_rail.dart';
import '../services/account_api.dart';
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import '../widgets/problem_brief.dart';
import '../widgets/problem_card.dart';
import '../widgets/snapshot.dart';
import 'community_screen.dart' show plainLine, relTime;
import 'solve_screen.dart';

/// 질문 (학생) / 질문함 (선생님): 1:1 questions with the linked teacher.
class QuestionsScreen extends StatefulWidget {
  const QuestionsScreen({super.key, this.studentId, this.embedded = false});

  /// Teacher: only this student's questions.
  final String? studentId;

  /// Inside another page (no big header).
  final bool embedded;

  @override
  State<QuestionsScreen> createState() => _QuestionsScreenState();
}

class _QuestionsScreenState extends State<QuestionsScreen> {
  String _status = 'all';
  List<Question>? _list;
  String? _error;
  bool _loading = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _poll = Timer.periodic(const Duration(seconds: 45), (_) => _load(quiet: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!mounted) return;
    final app = AppScope.read(context);
    final api = app.api;
    if (api == null) return;
    if (!quiet) setState(() => _loading = true);
    try {
      final list = await api.questions(status: _status, studentId: widget.studentId);
      if (app.isTeacher) {
        // 선생님: 답을 기다리는 질문을 먼저
        list.sort((a, b) {
          final o = (a.status == 'open' ? 0 : 1) - (b.status == 'open' ? 0 : 1);
          return o != 0 ? o : b.updatedAt.compareTo(a.updatedAt);
        });
      }
      if (!mounted) return;
      setState(() {
        _list = list;
        _error = null;
      });
      unawaited(app.refreshMe());
    } on ApiError catch (e) {
      if (mounted && !quiet) setState(() => _error = e.message);
    } finally {
      if (mounted && !quiet) setState(() => _loading = false);
    }
  }

  Future<void> _open(Question q) async {
    await QuestionThreadScreen.open(context, q.id);
    _load(quiet: true);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final teacher = app.isTeacher;
    if (!app.signedIn) return const _NeedAccount();

    final layout = AppLayout.of(context);
    final list = _list;
    final canAsk = !teacher && app.myTeachers.isNotEmpty;
    final body = <Widget>[
      if (!widget.embedded) ...[
        Row(children: [
          Expanded(
            child: PageTitle(
              teacher ? '질문함' : '질문',
              note: teacher
                  ? '답을 기다리는 질문 ${app.openQuestions}개'
                  : canAsk
                      ? '받는 사람 ${app.myTeachers.map((t) => t.name).join(', ')}'
                      : null,
            ),
          ),
          SectionAction('새로고침', key: const Key('q-refresh'), onTap: _loading ? null : _load),
          if (!teacher) ...[
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('q-new'),
              onPressed: !canAsk
                  ? null
                  : () async {
                      final sent = await AskTeacherScreen.open(context);
                      if (sent == true) _load();
                    },
              child: const Text('새 질문'),
            ),
          ],
        ]),
        SizedBox(height: layout.short ? 4 : 16),
      ],
      if (!teacher && app.myTeachers.isEmpty) ...[
        const FocusPanel(child: LinkTeacherCard()),
        const SizedBox(height: 24)
      ],
      TextTabs<String>(
        items: const [('all', '전체'), ('open', '답변 대기'), ('answered', '답변 완료'), ('resolved', '해결')],
        selected: _status,
        keyOf: (v) => Key('q-filter-$v'),
        onChanged: (v) {
          setState(() => _status = v);
          _load();
        },
      ),
      const SizedBox(height: 8),
      if (_error != null)
        LedgerRow(_error!, trailing: SectionAction('다시 시도', onTap: _load))
      else if (list == null)
        const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
      else if (list.isEmpty)
        EmptyState(
          title: teacher ? '받은 질문이 없어요' : '보낸 질문이 없어요',
          message: teacher ? null : '문제를 채점한 뒤 "질문"을 누르면 풀이 화면과 함께 보낼 수 있어요.',
        )
      else
        for (final q in list) _QuestionTile(question: q, teacher: teacher, onTap: () => _open(q)),
    ];

    if (widget.embedded) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body);
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: EdgeInsets.fromLTRB(layout.gutter, layout.top, layout.gutter, 40), children: body),
    );
  }
}

/// 질문 한 줄: 제목 … 상태, 아래에 누가 · 무엇을 · 언제. 넓으면 미리보기를 옆에 둔다.
class _QuestionTile extends StatelessWidget {
  const _QuestionTile({required this.question, required this.teacher, required this.onTap});
  final Question question;
  final bool teacher;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final q = question;
    final p = q.problemId == null ? null : app.problem(q.problemId!);
    final who = teacher ? '${q.student.name}${q.student.grade.isEmpty ? '' : ' (${q.student.grade})'}' : q.teacher.name;
    final meta = [
      who,
      if (p != null) p.subjectName,
      relTime(q.updatedAt),
      if (q.messageCount > 1) '글 ${q.messageCount}개',
      if (q.hasImage) '그림 있음',
    ].join(' · ');
    final preview = plainLine(q.preview, 60);
    return LayoutBuilder(builder: (context, box) {
      final roomy = box.maxWidth >= 860;
      return LedgerRow(
        q.title,
        key: Key('q-${q.id}'),
        onTap: onTap,
        quiet: q.resolved,
        note: roomy || preview.isEmpty ? meta : '$preview\n$meta',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (roomy)
            SizedBox(
              width: box.maxWidth * 0.42,
              child: Text(preview, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.note),
            ),
          const SizedBox(width: 12),
          SizedBox(
            width: 64,
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(q.statusLabel, style: AppText.note.copyWith(color: q.status == 'open' ? AppColors.ink : null)),
              if (q.unread)
                Text('새 글', style: AppText.note.copyWith(color: AppColors.accent, fontWeight: FontWeight.w600)),
            ]),
          ),
        ]),
      );
    });
  }
}

/// Shown when the app is used without an account.
class _NeedAccount extends StatelessWidget {
  const _NeedAccount();

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      title: '로그인하면 선생님께 질문할 수 있어요',
      message: '로그인한 뒤 선생님의 초대 코드를 입력하면 문제와 내 풀이 화면을 보내고 답을 받을 수 있어요.',
      action: FilledButton(
        key: const Key('q-login'),
        onPressed: () => AppScope.read(context).showWelcome(),
        child: const Text('로그인 · 회원가입'),
      ),
    );
  }
}

/// 선생님 초대 코드 입력 (학생).
class LinkTeacherCard extends StatefulWidget {
  const LinkTeacherCard({super.key});

  @override
  State<LinkTeacherCard> createState() => _LinkTeacherCardState();
}

class _LinkTeacherCardState extends State<LinkTeacherCard> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _msg;
  bool _ok = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final app = AppScope.read(context);
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      final t = await app.joinTeacher(_code.text);
      if (!mounted) return;
      setState(() {
        _ok = true;
        _msg = '${t.name}과(와) 연결됐어요. 이제 선생님이 내 풀이 기록을 보고, 질문에 답할 수 있어요.';
        _code.clear();
      });
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          _ok = false;
          _msg = e.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Section('선생님 연결', children: [
      const SizedBox(height: 12),
      Text('선생님께 받은 6자리 초대 코드를 입력하세요. 연결하면 선생님이 내가 푼 문제와 틀린 문제를 볼 수 있어요.', style: AppText.note),
      const SizedBox(height: 12),
      Row(children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: TextField(
              key: const Key('link-code'),
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(hintText: '예: K7Q2MX'),
              onSubmitted: (_) => _join(),
            ),
          ),
        ),
        const SizedBox(width: 10),
        FilledButton(key: const Key('link-join'), onPressed: _busy ? null : _join, child: const Text('연결')),
      ]),
      if (_msg != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(_msg!, style: AppText.note.copyWith(color: _ok ? AppColors.ink : AppColors.wrong)),
        ),
    ]);
  }
}

// ───────────────────────────────────────────────────────────── thread

class QuestionThreadScreen extends StatefulWidget {
  const QuestionThreadScreen({super.key, required this.questionId});
  final String questionId;

  static Future<void> open(BuildContext context, String id) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => QuestionThreadScreen(questionId: id)));

  @override
  State<QuestionThreadScreen> createState() => _QuestionThreadScreenState();
}

class _QuestionThreadScreenState extends State<QuestionThreadScreen> {
  Question? _q;
  String? _error;
  bool _sending = false;
  Uint8List? _ink;
  bool _solution = false;
  final _text = TextEditingController();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  AccountApi get _api => AppScope.read(context).api!;

  Future<void> _load() async {
    try {
      final q = await _api.question(widget.questionId);
      if (!mounted) return;
      setState(() {
        _q = q;
        _error = null;
      });
      unawaited(AppScope.read(context).refreshMe());
      _toBottom();
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// 맨 아래(가장 새 글)에 붙어 있는가. 그림이 늦게 떠서 길어져도 따라가고, 손으로 올리면 멈춘다.
  bool _stick = true;

  void _toBottom() {
    _stick = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty && _ink == null) return;
    setState(() => _sending = true);
    try {
      final q = await _api.reply(widget.questionId, body: body, imagePng: _ink);
      if (!mounted) return;
      setState(() {
        _q = q;
        _text.clear();
        _ink = null;
      });
      _toBottom();
    } on ApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _resolve() async {
    try {
      await _api.resolve(widget.questionId);
      await _load();
    } on ApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _draw(Problem? p) async {
    final q = _q;
    // 학생이 보낸 마지막 그림 위에 필기 (없으면 문제 위에)
    String? lastImage;
    if (q != null) {
      for (final m in q.messages.reversed) {
        if (m.image != null && !m.mine) {
          lastImage = m.image;
          break;
        }
      }
    }
    final png = await HandwriteScreen.open(context, imagePath: lastImage, problem: p);
    if (png != null && mounted) setState(() => _ink = png);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final layout = AppLayout.of(context);
    final q = _q;
    final p = q?.problemId == null ? null : app.problem(q!.problemId!);
    // 넓거나 눕힌 화면: 왼쪽에 문제, 오른쪽에 주고받은 글
    final twoPane = p != null && layout.size.width >= 800;
    final g = layout.gutter;
    final problem = p == null
        ? null
        : Section('질문한 문제',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (p.hasSolution)
                SectionAction(_solution ? '해설 접기' : '해설', onTap: () => setState(() => _solution = !_solution)),
              if (!app.isTeacher)
                SectionAction('다시 풀기',
                    onTap: () => SolveScreen.open(context, title: '질문한 문제', problems: [p], mode: 'review')),
            ]),
            children: [const SizedBox(height: 12), ProblemBrief(problem: p, showSolution: _solution, compact: true)]);

    final thread = Column(children: [
      Expanded(
        child: q == null
            ? Center(
                child: _error != null
                    ? Text(_error!, style: AppText.note.copyWith(color: AppColors.wrong))
                    : const CircularProgressIndicator())
            : NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n is UserScrollNotification) _stick = n.metrics.extentAfter < 24;
                  return false;
                },
                child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (_) {
                      if (_stick) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (_stick && _scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
                        });
                      }
                      return false;
                    },
                    child: ListView(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(twoPane ? 0 : g, 4, g, 16),
                      children: [
                        _measure(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          if (!twoPane && problem != null) ...[problem, const SizedBox(height: 28)],
                          SectionHeader(
                              [
                                if (app.isTeacher) q.student.name else q.teacher.name,
                                if (app.isTeacher && q.student.grade.isNotEmpty) q.student.grade,
                              ].join(' · '),
                              trailing: Text(q.statusLabel, style: AppText.note)),
                          for (final m in q.messages) _Message(message: m, api: _api),
                          if (q.resolved)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text('해결된 질문이에요 · 다시 쓰면 질문이 열려요', style: AppText.note),
                            ),
                        ])),
                      ],
                    ))),
      ),
      if (q != null) _composer(p, layout, twoPane),
    ]);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: layout.short ? 48 : null,
        title: Text(q?.title ?? '질문',
            style: layout.short ? null : AppText.titleSmall.copyWith(fontSize: layout.narrow ? 19 : 22)),
        actions: [
          if (q != null && !q.resolved) SectionAction('해결됨', key: const Key('q-resolve'), onTap: _resolve),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        top: false,
        child: !twoPane
            ? thread
            : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(
                  width: layout.wide ? 480 : 320,
                  child: SingleChildScrollView(padding: EdgeInsets.fromLTRB(g, 4, 0, 24), child: problem),
                ),
                SizedBox(width: layout.wide ? 56 : 28),
                Expanded(child: thread),
              ]),
      ),
    );
  }

  static Widget _measure(Widget child) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: child),
      );

  /// 답 쓰는 칸. 자판이 올라와 높이가 얼마 안 남아도 이 칸과 보내기는 늘 보인다.
  Widget _composer(Problem? p, AppLayout layout, bool twoPane) {
    final teacher = AppScope.read(context).isTeacher;
    final field = TextField(
      key: const Key('q-reply-text'),
      controller: _text,
      minLines: 1,
      maxLines: layout.short ? 2 : 6,
      decoration: InputDecoration(
          hintText: teacher ? r'답장 · 수식은 $v = v_0 + at$ 처럼' : '더 궁금한 점', hintMaxLines: 1, isDense: true),
    );
    final draw = SectionAction(teacher ? '필기로 답하기' : '필기 첨부',
        key: const Key('q-reply-ink'), onTap: _sending ? null : () => _draw(p));
    final send = FilledButton(
      key: const Key('q-send'),
      onPressed: _sending ? null : _send,
      style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
      child: Text(_sending ? '보내는 중…' : '보내기'),
    );
    final attached = _ink == null
        ? null
        : Row(mainAxisSize: MainAxisSize.min, children: [
            Image.memory(_ink!, height: layout.short ? 40 : 64, width: layout.short ? 60 : 96, fit: BoxFit.contain),
            SectionAction('필기 빼기', onTap: () => setState(() => _ink = null)),
          ]);
    // 폰 세로에서는 글 칸을 한 줄로 넓게 쓰고 버튼을 아래에, 나머지는 한 줄에 놓는다.
    final stacked = layout.narrow;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      const Divider(),
      Padding(
        padding: EdgeInsets.fromLTRB(twoPane ? 0 : layout.gutter, 8, layout.gutter, 8),
        child:
            _measure(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (attached != null && !layout.short)
            Align(
                alignment: Alignment.centerLeft,
                child: Padding(padding: const EdgeInsets.only(bottom: 8), child: attached)),
          if (stacked) ...[
            field,
            const SizedBox(height: 8),
            Row(children: [draw, const Spacer(), send]),
          ] else
            Row(children: [
              Expanded(child: field),
              const SizedBox(width: 8),
              if (attached != null && layout.short) attached else draw,
              const SizedBox(width: 8),
              send,
            ]),
        ])),
      ),
    ]);
  }
}

/// 글 하나: 누가 언제 썼는지 작은 글자, 그 아래 본문. 선생님 글은 한 단 들여 쓴다.
class _Message extends StatelessWidget {
  const _Message({required this.message, required this.api});
  final QuestionMessage message;
  final AccountApi api;

  @override
  Widget build(BuildContext context) {
    final m = message;
    return LayoutBuilder(builder: (context, box) {
      final by = [
        Text(m.name, style: AppText.row.copyWith(fontSize: 14.5, fontWeight: FontWeight.w600)),
        Text([if (m.fromTeacher && !m.name.contains('선생님')) '선생님', fmtDate(m.at)].join(' · '), style: AppText.note),
      ];
      return Padding(
        padding: EdgeInsets.only(left: m.fromTeacher ? (box.maxWidth < 560 ? 20 : 48) : 0, top: 18, bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: by),
          if (m.body.isNotEmpty) ...[
            const SizedBox(height: 6),
            MathText(m.body, style: AppText.row.copyWith(height: 1.65, fontWeight: FontWeight.w400)),
          ],
          if (m.image != null) ...[
            const SizedBox(height: 10),
            GestureDetector(
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => _ImageViewer(api: api, path: m.image!))),
              child: _Picture(maxHeight: 360, child: AuthImage(api: api, path: m.image!)),
            ),
          ],
        ]),
      );
    });
  }
}

/// 흰 종이에 쓴 그림이 바탕과 섞이지 않게 가는 테두리만 두른다.
class _Picture extends StatelessWidget {
  const _Picture({required this.child, required this.maxHeight});
  final Widget child;
  final double maxHeight;

  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppTheme.radius)),
        // 그림이 테두리를 덮지 않게 위에 그린다
        foregroundDecoration: BoxDecoration(
            border: Border.all(color: AppColors.lineStrong), borderRadius: BorderRadius.circular(AppTheme.radius)),
        child: child,
      );
}

class _ImageViewer extends StatelessWidget {
  const _ImageViewer({required this.api, required this.path});
  final AccountApi api;
  final String path;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: InteractiveViewer(
          maxScale: 6,
          child: Center(child: AuthImage(api: api, path: path)),
        ),
      );
}

/// A question picture loaded with the login token (kept in memory for the session).
class AuthImage extends StatefulWidget {
  const AuthImage({super.key, required this.api, required this.path, this.width});
  final AccountApi api;
  final String path;
  final double? width;

  static final Map<String, Uint8List> _cache = {};

  @override
  State<AuthImage> createState() => _AuthImageState();
}

class _AuthImageState extends State<AuthImage> {
  late Future<Uint8List> _f;

  @override
  void initState() {
    super.initState();
    _f = _load();
  }

  Future<Uint8List> _load() async {
    final hit = AuthImage._cache[widget.path];
    if (hit != null) return hit;
    final b = await widget.api.imageBytes(widget.path);
    if (AuthImage._cache.length > 40) AuthImage._cache.remove(AuthImage._cache.keys.first);
    AuthImage._cache[widget.path] = b;
    return b;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _f,
      builder: (context, snap) {
        final b = snap.data;
        if (b != null) {
          return Image.memory(
            b,
            width: widget.width,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            // keep a box while the picture decodes
            frameBuilder: (context, child, frame, sync) => frame == null && !sync
                ? const SizedBox(
                    width: 160, height: 110, child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)))
                : child,
          );
        }
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('그림을 불러오지 못했어요', style: AppText.note),
              SectionAction('다시', onTap: () => setState(() => _f = _load())),
            ]),
          );
        }
        return const SizedBox(
          width: 160,
          height: 110,
          child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
        );
      },
    );
  }
}

// ───────────────────────────────────────────────────────────── ask

/// 학생: 선생님께 질문 보내기 (문제 · 풀이 화면 사진 · 필기 첨부).
class AskTeacherScreen extends StatefulWidget {
  const AskTeacherScreen({super.key, this.problem, this.snapshot});
  final Problem? problem;

  /// The solve page as the student sees it (problem + their handwriting).
  final Uint8List? snapshot;

  static Future<bool?> open(BuildContext context, {Problem? problem, Uint8List? snapshot}) => Navigator.of(context)
      .push(MaterialPageRoute<bool>(builder: (_) => AskTeacherScreen(problem: problem, snapshot: snapshot)));

  @override
  State<AskTeacherScreen> createState() => _AskTeacherScreenState();
}

class _AskTeacherScreenState extends State<AskTeacherScreen> {
  late final TextEditingController _title;
  final _body = TextEditingController();
  Uint8List? _image;
  String? _teacher;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final p = widget.problem;
    _title =
        TextEditingController(text: p == null ? '' : '[${p.subjectName}] ${p.topic.isEmpty ? p.unit : p.topic} 질문');
    _image = widget.snapshot;
    final teachers = AppScope.read(context).myTeachers;
    if (teachers.isNotEmpty) _teacher = teachers.first.id;
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final app = AppScope.read(context);
    final api = app.api;
    if (api == null || _teacher == null) return;
    if (_body.text.trim().isEmpty && _image == null) {
      setState(() => _error = '무엇이 궁금한지 써 주세요');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await api.ask(
        teacherId: _teacher!,
        title: _title.text,
        body: _body.text.trim(),
        problemId: widget.problem?.id,
        imagePng: _image,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('질문을 보냈어요. 답이 오면 홈과 질문 탭에 표시돼요.')));
      Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final teachers = app.myTeachers;
    final p = widget.problem;
    final layout = AppLayout.of(context);
    final ready = app.signedIn && teachers.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: layout.short ? 52 : 64,
        title: const Text('선생님께 질문'),
        actions: [
          // 보내기는 위에 둔다 — 자판이 올라와도 늘 보인다
          if (ready)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: FilledButton(
                key: const Key('ask-send'),
                onPressed: _sending ? null : _send,
                style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                child: Text(_sending ? '보내는 중…' : '보내기'),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(padding: EdgeInsets.fromLTRB(layout.gutter, 4, layout.gutter, 40), children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: !ready
                  ? (app.signedIn ? const LinkTeacherCard() : const _NeedAccount())
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _form(teachers, p, layout)),
            ),
          ),
        ]),
      ),
    );
  }

  List<Widget> _form(List<PersonRef> teachers, Problem? p, AppLayout layout) => [
        if (teachers.length > 1)
          TextTabs<String?>(
            items: [for (final t in teachers) (t.id, t.name)],
            selected: _teacher,
            onChanged: (v) => setState(() => _teacher = v),
          )
        else
          Text('받는 사람 ${teachers.first.name}', style: AppText.note),
        const SizedBox(height: 12),
        TextField(
          key: const Key('ask-title'),
          controller: _title,
          decoration: const InputDecoration(hintText: '제목 (선택)'),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('ask-body'),
          controller: _body,
          minLines: layout.short ? 3 : 5,
          maxLines: 12,
          decoration: const InputDecoration(
            hintText: '무엇이 궁금한가요?\n' r'수식은 $p = mv$ 처럼 써요.',
            alignLabelWithHint: true,
          ),
        ),
        if (_error != null)
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_error!, style: AppText.note.copyWith(color: AppColors.wrong))),
        const SizedBox(height: 20),
        Section('그림',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (_image != null) SectionAction('빼기', onTap: () => setState(() => _image = null)),
              SectionAction(_image == null ? '필기로 쓰기' : '그림 위에 더 쓰기', key: const Key('ask-draw'), onTap: () async {
                final png = await HandwriteScreen.open(context, problem: p, image: _image);
                if (png != null && mounted) setState(() => _image = png);
              }),
            ]),
            children: [
              const SizedBox(height: 12),
              if (_image != null)
                Align(
                    alignment: Alignment.centerLeft,
                    child: _Picture(maxHeight: 380, child: Image.memory(_image!, fit: BoxFit.contain)))
              else
                Text('첨부한 그림이 없어요', style: AppText.note),
            ]),
        if (p != null) ...[
          const SizedBox(height: 28),
          Section('문제', children: [
            const SizedBox(height: 12),
            ProblemBrief(problem: p, showAnswer: false, compact: true),
          ]),
        ],
      ];
}

// ───────────────────────────────────────────────────────────── handwriting

/// Write with the pen over a picture (the student's page) or over the problem, and get a PNG back.
class HandwriteScreen extends StatefulWidget {
  const HandwriteScreen({super.key, this.imagePath, this.image, this.problem});

  /// A question image on the server (needs the login token).
  final String? imagePath;

  /// A picture already on the tablet.
  final Uint8List? image;
  final Problem? problem;

  static Future<Uint8List?> open(BuildContext context, {String? imagePath, Uint8List? image, Problem? problem}) =>
      Navigator.of(context).push(MaterialPageRoute<Uint8List>(
          builder: (_) => HandwriteScreen(imagePath: imagePath, image: image, problem: problem)));

  @override
  State<HandwriteScreen> createState() => _HandwriteScreenState();
}

class _HandwriteScreenState extends State<HandwriteScreen> {
  late final InkController _ink;
  final GlobalKey _shot = GlobalKey();
  final GlobalKey<InkCanvasState> _canvas = GlobalKey<InkCanvasState>();
  final ExamSheetKeys _keys = ExamSheetKeys();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ink = InkController(settings: AppScope.read(context).ink);
  }

  @override
  void dispose() {
    final c = _ink;
    WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
    super.dispose();
  }

  Future<void> _attach() async {
    setState(() => _busy = true);
    final png = await capturePng(_shot);
    if (!mounted) return;
    setState(() => _busy = false);
    if (png == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('그림을 만들지 못했어요')));
      return;
    }
    Navigator.of(context).pop(png);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final api = app.api;
    Widget? underlay;
    if (widget.image != null) {
      underlay = Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Image.memory(widget.image!, width: 1000, fit: BoxFit.fitWidth),
      );
    } else if (widget.imagePath != null && api != null) {
      underlay = Padding(
        padding: const EdgeInsets.only(top: 24),
        child: AuthImage(api: api, path: widget.imagePath!, width: 1000),
      );
    } else if (widget.problem != null) {
      final p = widget.problem!;
      underlay = ProblemSheet(
        problem: p,
        number: 1,
        color: Color(app.bank.subject(p.subjectId)?.color ?? 0xFF5B6475),
        keys: _keys,
        serif: app.settings.examFont,
        passage: app.bank.passageOf(p),
      );
    }
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: AppLayout.of(context).short ? 52 : 64,
        title: const Text('필기로 쓰기'),
        actions: [
          FilledButton(
            key: const Key('ink-attach'),
            onPressed: _busy ? null : _attach,
            style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
            child: const Text('첨부하기'),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: SafeArea(
        top: false,
        // 도구는 그림으로 뜨는 종이(_shot) 바깥에 놓인다. 자리는 다른 필기 화면과 같다.
        child: InkSideTools(
          controller: _ink,
          onSettingsChanged: () => app.updateInk((_) {}),
          onResetView: () => _canvas.currentState?.resetView(),
          axis: AppLayout.of(context).penTools,
          child: ClipRect(
            child: RepaintBoundary(
              key: _shot,
              child: InkCanvas(key: _canvas, controller: _ink, underlay: underlay),
            ),
          ),
        ),
      ),
    );
  }
}
