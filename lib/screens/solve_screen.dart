import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_state.dart';
import '../app/layout.dart';
import '../app/records.dart' show Attempt;
import '../app/theme.dart';
import '../core/problem.dart';
import '../ink/ink_canvas.dart';
import '../ink/ink_controller.dart';
import '../ink/ink_model.dart';
import '../ink/ink_rail.dart';
import '../ink/shape_hint.dart';
import '../ink/stroke_renderer.dart';
import '../services/auto_update.dart';
import '../services/handwriting.dart';
import '../services/learning.dart';
import '../services/live_sync.dart';
import '../widgets/answer_math.dart';
import '../widgets/answer_panel.dart';
import '../widgets/common.dart';
import '../widgets/math_text.dart';
import '../widgets/problem_card.dart';
import '../widgets/snapshot.dart';
import '../widgets/study_tracked.dart';
import 'feedback_screen.dart';
import 'community_screen.dart' show WritePostScreen;
import 'questions_screen.dart' show AskTeacherScreen;
import 'quiz_screen.dart';
import 'result_screen.dart';

/// 한 쪽에 한 문제. 왼쪽은 문제와 답칸, 오른쪽은 넓은 풀이 공간, 오른쪽 끝에 한 줄 도구.
///
/// * 객관식: 선지를 (펜이나 손가락으로) 톡 눌러 고른다.
/// * 단답형: 문제 아래 답칸에 쓰면 저절로 읽는다.
/// * 떠 있는 상자가 없다: 도구와 아래 줄은 종이 옆·아래에 제자리가 있어 종이를 가리지 않는다.
/// * 전체화면(기본)을 끄면 제목·북마크 줄과 기기의 상태 표시줄이 보인다.
class SolveScreen extends StatefulWidget {
  const SolveScreen({
    super.key,
    required this.title,
    required this.problems,
    this.mode = 'practice',
    this.timeLimitMs,
    this.feed,
    this.backLabel,
    this.solutionAfterGrade = false,
  });

  /// 읽던 곳(개념)에서 열었으면 그리로 돌아가는 글자 버튼 ('개념으로').
  final String? backLabel;

  /// 채점하면 해설을 바로 이어서 보여 준다 (개념의 '풀어 보기').
  final bool solutionAfterGrade;

  /// 무한 풀기: more problems are drawn from this feed as the student goes.
  final EndlessFeed? feed;

  final String title;
  final List<Problem> problems;

  /// practice | review | variant | today | exam (answers hidden until the end)
  final String mode;
  final int? timeLimitMs;

  /// 시험용: 정하면 기기의 필기 인식 대신 이것으로 답칸을 읽는다.
  @visibleForTesting
  static Future<List<String>> Function(Problem problem, List<InkStroke> strokes)? recognizerForTest;

  /// 무한 풀기 over the learner's courses (or one course / unit / 유형).
  static Future<void> endless(BuildContext context,
      {String? courseId, String? unit, String? topic, String? title, String? workbookId}) {
    final app = AppScope.read(context);
    final feed = EndlessFeed(courseId: courseId, unit: unit, topic: topic, workbookId: workbookId);
    final first = app.nextEndless(feed);
    if (first == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(app.myWorkbooks.isEmpty && workbookId == null
              ? '먼저 교재 목록에서 풀 교재를 담아 주세요'
              : '풀 문제가 없어요')));
      return Future.value();
    }
    final name = title ?? topic ?? unit ?? (courseId == null ? '무한 풀기' : app.bank.subject(courseId)?.name ?? '무한 풀기');
    return open(context, title: '$name · 무한 풀기', problems: [first], mode: 'endless', feed: feed);
  }

  static Future<void> open(BuildContext context,
      {required String title,
      required List<Problem> problems,
      String mode = 'practice',
      int? timeLimitMs,
      EndlessFeed? feed,
      String? backLabel,
      bool solutionAfterGrade = false}) {
    if (problems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('풀 문제가 없어요')));
      return Future.value();
    }
    // 폰으로 푸는 인적성은 읽고 눌러 푸는 화면으로
    final quiz = feed == null && QuizScreen.fits(context, problems);
    return Navigator.of(context).push(PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (_, __, ___) => quiz
          ? QuizScreen(
              title: title,
              problems: problems,
              mode: mode,
              timeLimitMs: timeLimitMs,
              backLabel: backLabel,
              solutionAfterGrade: solutionAfterGrade)
          : SolveScreen(
              title: title,
              problems: problems,
              mode: mode,
              timeLimitMs: timeLimitMs,
              feed: feed,
              backLabel: backLabel,
              solutionAfterGrade: solutionAfterGrade),
      transitionsBuilder: (_, a, __, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.03), end: Offset.zero)
              .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    ));
  }

  @override
  State<SolveScreen> createState() => _SolveScreenState();
}

class _SolveScreenState extends State<SolveScreen> with WidgetsBindingObserver {
  late List<Problem> _problems;
  int _index = 0;
  final Map<int, GradedAnswer> _graded = {};
  final Set<int> _retrying = {};
  final Map<int, int> _elapsed = {};
  DateTime _since = DateTime.now();
  Timer? _draftTimer;
  InkController? _ink;
  final GlobalKey<InkCanvasState> _canvasKey = GlobalKey<InkCanvasState>();

  /// The page (problem + handwriting) — attached to questions as a picture.
  final GlobalKey _pageShot = GlobalKey(debugLabel: 'page-shot');
  final ExamSheetKeys _sheet = ExamSheetKeys();
  StreamSubscription<LiveMessage>? _msgSub;
  late AppState _app;
  bool _started = false;
  bool _full = true;

  // answers (choice number as text, or the short answer)
  final Map<int, String> _answers = {};
  final Map<int, List<String>> _cands = {};
  final Set<int> _typed = {}; // answers typed on the keypad (kept even when the box is empty)
  Timer? _recogTimer;

  /// 문제마다 마지막으로 맡긴 읽기의 번호 — 늦게 온 옛 결과를 버린다.
  final Map<int, int> _lastRead = {};
  int _readNo = 0;

  /// 답이 정해진 답칸 필기. 넘겼다 돌아와도 같은 필기면 다시 읽지 않아, 고르거나 고쳐 넣은 답이 남는다.
  final Map<int, String> _settled = {};

  /// 답칸 필기를 처음 읽은 것. 같은 필기면 뒤에 덮지 않는다. 답을 읽고 채점하는 데는 쓰지 않는다 ([LearningService]).
  final Map<int, AnswerRead> _reads = {};
  void Function()? _readNow;

  /// 채점이 끝난 문제의 필기 (임시 저장은 채점하면 지워진다) — 넘겼다 돌아와도 보이게.
  final Map<int, InkDocument> _gradedInk = {};

  /// 채점 표시가 보인 뒤 이어서 할 일: 해설 열기 또는 다음 문제.
  Timer? _afterGrade;

  // 넘기는 동안 비치는 앞뒤 문제: 저장된 필기를 미리 읽어 둔다. 키는 지금 문제지와 따로 쓴다.
  final Map<int, InkDocument?> _near = {};
  final Map<int, ExamSheetKeys> _peekKeys = {-1: ExamSheetKeys(), 1: ExamSheetKeys()};

  /// 떠날 때 답칸의 모습 (비었나, 필기가 놓인 자리).
  final Map<int, (bool, (double, double)?)> _boxes = {};

  /// 이 문제를 연 뒤에 채점했나 — 그때만 채점 표시를 그리는 움직임을 보인다.
  bool _gradedHere = false;
  String _answerSig = '';
  bool _boxEmpty = true;
  bool _recognizing = false;

  /// 답칸 안 필기의 왼쪽·오른쪽 끝 (칸 너비 = 1).
  (double, double)? _inkSpan;

  /// 예전 배치에서 쓴 필기인가 — 폰에서는 그때 글자 크기로 보여 주어 필기와 문제가 어긋나지 않게 한다.
  bool _oldSheet = false;

  /// 예전 작은 답칸 **밖**에 썼지만 넓어진 답칸 안에 들어오게 된 획들 (답으로 읽지 않는다).
  Set<String>? _notAnswer;

  /// 문제지에 지금 찍혀 있는 누르는 글자들.
  Map<String, SheetAction> _sheetActions = const {};

  // exam mode
  final DateTime _examStart = DateTime.now();
  bool _finishing = false;
  bool get _exam => widget.mode == 'exam';

  Problem get _p => _problems[_index];

  /// 세로 화면(그 밖의 문항): 종이를 가로로 길게 — 왼쪽 절반에 문제(예전 그대로의 크기), 오른쪽 절반은 빈 풀이 공간.
  /// 화면에는 처음 문제만 꽉 차게 보이고, 오른쪽으로 넘기면(손가락으로 밀면) 풀이 공간이 나온다. 경계선은 없다.
  static const double _portraitSplitPageHeight = 1700;

  /// 폰 세로 화면(좁은 화면)만 종이를 옆으로 이어 붙여 넘겨 본다.
  /// 그 밖은 세로로 들어도 한 화면에 왼쪽 문제 · 오른쪽 풀이 공간이 같이 보인다.
  bool _portraitSplit(BuildContext context) {
    final size = MediaQuery.maybeOf(context)?.size;
    return size != null && SheetLayout.isPhonePortrait(size);
  }

  /// 지문형 문항은 가로에서도 지문이 길어 종이를 넉넉히 둔다.
  static const double _passagePageHeight = 1200;

  /// 가로 화면: 종이를 화면에 꼭 맞춰 풀이 공간이 문제 **아래**가 아니라 **옆**에 오게 한다.
  /// (오른쪽 단이 풀이 공간. 더 쓰면 autoExtend 가 아래로 늘려 준다.)
  double _pageHeightFor(BuildContext context, [Problem? of]) {
    final size = MediaQuery.maybeOf(context)?.size;
    if (size == null || _portraitSplit(context)) {
      return _portraitSplitPageHeight;
    }
    if (_app.bank.passageOf(of ?? _p) != null) return _passagePageHeight;
    // 종이는 도구줄을 뺀 너비에 놓이므로 그 비율로 잡아야 화면 아래까지 찬다
    return math.max(620.0, kPageWidth * size.height / (size.width - InkSideTools.thickness));
  }

  /// 필기를 쓴 배치. 빈 종이는 null — 화면에 맞는 배치를 쓰고, 첫 획을 쓰는 순간 굳는다.
  /// 그래서 쓰다가 접거나 펴거나 돌려도 글씨와 문제·답칸이 어긋나지 않는다.
  SheetLayout? _written;

  /// 지금 창의 크기. 화면을 닫으며 저장할 때도 쓰므로 적어 둔다.
  Size _size = Size.zero;

  SheetLayout get _layout {
    final now = _written;
    if (now != null) return now;
    final fresh = SheetLayout.fresh(_size, passage: _app.bank.passageOf(_p) != null);
    if (!(_ink?.isEmpty ?? true)) _written = fresh;
    return fresh;
  }

  /// 처음 보여 준 확대율. 접고 펴서 달라지면 종이를 새 화면에 다시 맞춘다.
  double? _shownZoom;

  void _refitView(double zoom) {
    final before = _shownZoom;
    _shownZoom = zoom;
    if (before == null || before == zoom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _canvasKey.currentState?.resetView();
    });
  }

  /// 문제가 종이보다 길면(그래프·〈보기〉가 있는 긴 문제, 좁은 가로 단) 아랫부분이 잘리지 않게
  /// 종이를 문제 높이 + 여유만큼 늘린다 (줄이지는 않는다).
  void _fitPageToProblem() {
    final ink = _ink;
    if (ink == null || !mounted) return;
    final box = _sheet.root.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final want = box.size.height + 120;
    if (ink.pageHeight < want) {
      setState(() => ink.pageHeight = want);
      final live = _app.live;
      if (live != null) live.sendPage(_p, pageHeight: ink.pageHeight, strokes: () => ink.strokes);
    }
  }

  void _fitPageSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitPageToProblem());
  }

  bool get _locked => !_exam && _graded.containsKey(_index);

  @override
  void initState() {
    super.initState();
    _problems = List<Problem>.of(widget.problems);
    if (_exam) AutoUpdate.exams++;
    WidgetsBinding.instance.addObserver(this);
    Handwriting.instance.status.addListener(_onHandwritingStatus);
    Handwriting.instance.prepare();
  }

  void _onHandwritingStatus() {
    if (!mounted) return;
    setState(() {});
    if (Handwriting.instance.status.value == HandwritingStatus.ready) _scheduleRecognize(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      _pauseTimer(); // time in the background does not count
      _saveDraftNow();
      _backgrounded = true;
    } else if (s == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      _since = DateTime.now();
      if (_full) SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  bool _backgrounded = false;

  @override
  void didChangeMetrics() {
    // 세로로 돌리면 종이가 더 길어야 한다 (줄이지는 않는다 — 써 둔 글씨가 잘리면 안 되니까)
    final ink = _ink;
    if (ink == null || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _ink != ink) return;
      final want = _pageHeightFor(context);
      if (ink.pageHeight < want) {
        setState(() => ink.pageHeight = want);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _size = MediaQuery.sizeOf(context);
    if (!_started) {
      _started = true;
      _app = AppScope.read(context);
      _full = _app.settings.fullscreenSolve;
      if (_full) SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _msgSub = _app.live?.messages.listen(_onTeacherMessage);
      _open(0);
    }
  }

  @override
  void dispose() {
    if (_exam) AutoUpdate.exams--;
    WidgetsBinding.instance.removeObserver(this);
    Handwriting.instance.status.removeListener(_onHandwritingStatus);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _pauseTimer();
    _saveDraftNow();
    _app.watchDraft(_p.id);
    _draftTimer?.cancel();
    _recogTimer?.cancel();
    _afterGrade?.cancel();
    _msgSub?.cancel();
    _app.live?.leavePage();
    final ink = _ink;
    if (ink != null) {
      ink.sink = null;
      ink.committed.removeListener(_onInkChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) => ink.dispose());
    }
    super.dispose();
  }

  // ------------------------------------------------------------ full screen
  void _setFull(bool v) {
    setState(() => _full = v);
    SystemChrome.setEnabledSystemUIMode(v ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    _app.updateSettings((s) => s.fullscreenSolve = v);
  }

  // ------------------------------------------------------------ timing
  /// 공부시간을 세지 않는 때: 채점이 끝난 문제를 보거나 해설·모범 답안을 읽는 동안.
  bool get _resting => _reading || (!_exam && _graded.containsKey(_index));
  bool _reading = false;

  Future<T> _whileReading<T>(Future<T> Function() open) async {
    setState(() => _reading = true);
    try {
      return await open();
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  int _elapsedOf(int i) {
    final base = _elapsed[i] ?? 0;
    if (i == _index && !_graded.containsKey(i)) {
      return base + DateTime.now().difference(_since).inMilliseconds;
    }
    return base;
  }

  void _pauseTimer() {
    if (!_graded.containsKey(_index)) {
      _elapsed[_index] = _elapsedOf(_index);
    }
    _since = DateTime.now();
  }

  // ------------------------------------------------------------ navigation
  Future<void> _open(int i) async {
    _afterGrade?.cancel();
    if (_recogTimer?.isActive ?? false) _readNow?.call(); // 답을 쓰자마자 넘겨도 읽는다
    if (_ink != null) {
      _pauseTimer();
      _saveDraftNow();
      if (_graded.containsKey(_index)) _gradedInk[_index] = _inkDoc()!;
      _boxes[_index] = (_boxEmpty, _inkSpan);
      _app.watchDraft(_p.id);
      final old = _ink!;
      old.sink = null;
      old.committed.removeListener(_onInkChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _recogTimer?.cancel();
    final ink = InkController(settings: _app.ink);
    ink.pageHeight = _pageHeightFor(context);
    ink.committed.addListener(_onInkChanged);
    setState(() {
      _index = i;
      _ink = ink;
      _since = DateTime.now();
      _answerSig = '';
      _boxEmpty = _boxes[i]?.$1 ?? true;
      _recognizing = false;
      _inkSpan = _boxes[i]?.$2;
      _gradedHere = false;
      _oldSheet = false;
      _notAnswer = null;
      _written = null;
    });
    if (_portraitSplit(context)) {
      _canvasKey.currentState?.resetView(); // 새 문제는 왼쪽(문제 단)부터
    } else {
      _canvasKey.currentState?.scrollToTop();
    }
    if (!_resting) _app.studyClock.touch(); // 새 문제를 읽기 시작했다
    final p = _problems[i];
    final draft = await _storedInk(i);
    if (!mounted || _ink != ink) return;
    if (draft != null) {
      // 읽는 사이에 쓴 획이 있으면 저장된 필기와 함께 둔다
      ink.isEmpty ? ink.load(draft) : ink.mergeRemote(draft.strokes, const {}, pageHeight: draft.pageHeight);
      setState(() {
        if (!draft.isEmpty) {
          _oldSheet = draft.sheet < kSheetVersion;
          _written = SheetLayout.of(draft.sheet, _size);
        }
        _notAnswer = draft.notAnswer;
      });
    }
    _draftInk = ink; // 이제부터는 빈 종이도 "정말 비었다" 로 저장해도 된다
    _app.watchDraft(p.id, before: _saveDraftNow, onRemote: (put, drop, height) {
      if (!mounted || _ink != ink || _graded.containsKey(_index)) return false;
      // 빈 종이에 다른 기기의 필기가 왔다: 그 기기의 배치를 따른다
      if (ink.isEmpty && put.isNotEmpty) {
        final code = _app.draftSheet(p.id);
        if (code != null) {
          setState(() {
            _oldSheet = code < kSheetVersion;
            _written = SheetLayout.of(code, _size);
          });
        }
      }
      ink.mergeRemote(put, drop, pageHeight: height);
      return true;
    });
    final want = _pageHeightFor(context);
    if (ink.pageHeight < want) ink.pageHeight = want;
    final live = _app.live;
    if (live != null) {
      ink.sink = live;
      live.sendPage(p, pageHeight: ink.pageHeight, strokes: () => ink.strokes);
    }
    // the answer box position is known after layout: re-read an answer written earlier
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _ink != ink) return;
      _markOldInk();
      _scheduleRecognize(force: true);
    });
    _fitPageSoon();
    _loadNear(i);
  }

  /// 이 문제에 남아 있는 필기. 한 번 연 종이는 다음 화면이 그려지기 전에 온다 — 글씨가 사라졌다 나타나지 않는다.
  Future<InkDocument?> _storedInk(int i) async =>
      _graded.containsKey(i) ? _gradedInk[i] : await _app.loadDraft(_problems[i].id);

  /// 앞뒤 문제의 필기를 미리 읽는다. 늦게 오면 비치던 문제지에 그때 나타난다.
  Future<void> _loadNear(int i) async {
    final ink = _ink;
    _near.clear();
    for (final j in [i + 1, i - 1]) {
      if (j < 0 || j >= _problems.length) continue;
      final doc = await _storedInk(j);
      if (!mounted || _ink != ink) return;
      _near[j] = doc;
      if (doc != null) setState(() {});
    }
  }

  /// 예전 답칸(330×104)에서 쓴 필기를 처음 열 때: 그 칸 밖에 쓴 것은 앞으로도 답이 아니다.
  void _markOldInk() {
    final ink = _ink;
    final r = _sheet.answerRect;
    if (!_oldSheet || _notAnswer != null || ink == null || r == null) return;
    final unit = _layout.perUnit;
    // 난이도로 지어낸 배점 글자를 뺀 문항은 예전 답칸이 한 줄(43.75) 아래에 있었을 수 있다
    final line = _p.points == null && _p.pdf == null ? 43.75 : 0.0;
    final old = Rect.fromLTWH(r.left, r.top, math.min(r.width, 330 * unit), (104 + line) * unit).inflate(20);
    final box = r.inflate(20);
    _notAnswer = {
      for (final s in ink.strokes)
        if (_inBox(s.bounds, box) && !_inBox(s.bounds, old)) s.id
    };
  }

  /// 지금 종이의 필기 (어느 배치에서 썼는지도 함께).
  InkDocument? _inkDoc() {
    final doc = _ink?.toDocument();
    if (doc == null) return null;
    doc.sheet = _oldSheet ? 0 : _layout.code;
    doc.notAnswer = _notAnswer;
    return doc;
  }

  void _onInkChanged() {
    if (!_resting && _draftInk == _ink) _app.studyClock.touch();
    if (_ink?.isEmpty ?? true) {
      if (_written != null && !_oldSheet) setState(() => _written = null); // 다 지웠다: 다시 화면에 맞춘다
    } else {
      _written ??= _layout;
    }
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(seconds: 2), _saveDraftNow);
    _scheduleRecognize();
  }

  /// 저장된 필기를 다 불러온 종이. 불러오는 중에 문제를 넘기거나 나가면 빈 종이로 덮어써 필기가 지워지던 문제를 막는다.
  InkController? _draftInk;

  void _saveDraftNow() {
    _draftTimer?.cancel();
    final ink = _ink;
    if (ink == null) return;
    if (ink.isEmpty && _draftInk != ink) return; // 아직 불러오는 중 — 저장된 필기를 지우지 않는다
    if (_graded.containsKey(_index)) return; // attempt already stored its ink
    _app.saveDraft(_problems[_index].id, _inkDoc()!);
  }

  void _goTo(int i) {
    if (i < 0 || i >= _problems.length || i == _index) return;
    _open(i);
  }

  /// 다음 문제로. 무한 풀기는 끝에서 새 문제를 뽑는다. 더 없으면 false.
  bool _forward() {
    final feed = widget.feed;
    if (_index >= _problems.length - 1 && feed != null) {
      final more = _app.nextEndless(feed);
      if (more != null) setState(() => _problems.add(more));
    }
    if (_index >= _problems.length - 1) return false;
    _goTo(_index + 1);
    return true;
  }

  /// 손가락으로 밀어 넘길 수 있나. 끝에서 더 밀어도 시험이 끝나거나 결과가 열리지 않는다.
  bool _canTurn(int dir) {
    if (_finishing) return false;
    if (dir > 0) return _index < _problems.length - 1 || widget.feed != null;
    return _index > 0 || (widget.backLabel != null && !_exam);
  }

  void _onTurn(int dir) {
    if (!mounted || !_canTurn(dir)) return;
    if (_canvasKey.currentState?.c != _ink) return; // 그 사이 버튼으로 이미 넘어갔다
    if (dir > 0) {
      _forward();
    } else if (_index > 0) {
      _goTo(_index - 1);
    } else {
      _backToReading();
    }
  }

  /// 이 화면이 맨 위에 있나 (해설·번호판 같은 창이 덮지 않았나).
  bool get _onTop => mounted && (ModalRoute.of(context)?.isCurrent ?? true);

  void _backToReading() {
    if (_onTop) Navigator.of(context).maybePop();
  }

  /// 버튼으로 앞뒤 문제로: 손으로 넘길 때와 같은 책장이 넘어간다. 끝에서 '다음' 은 결과·새 문제로 바로.
  void _turnBy(int dir) {
    final sheet = _canvasKey.currentState;
    final inside = dir > 0 ? _index < _problems.length - 1 : _index > 0;
    if (sheet != null && inside) {
      sheet.turn(dir);
    } else if (dir > 0) {
      _next();
    }
  }

  void _next() {
    if (_forward()) return;
    if (_exam) {
      _confirmFinish();
    } else {
      _finish();
    }
  }

  Future<void> _finish() async {
    if (_finishing) return;
    _pauseTimer();
    if (_exam) {
      _finishing = true;
      _saveDraftNow();
      for (var i = 0; i < _problems.length; i++) {
        final ans = _answers[i];
        if (ans == null || ans.isEmpty) continue;
        final p = _problems[i];
        final g = gradeAnswer(p, ans);
        _graded[i] = g;
        final doc = i == _index ? _inkDoc() : await _app.loadDraft(p.id);
        final done = await _app.record(p,
            answer: ans,
            expected: g.expectedDisplay,
            correct: g.correct,
            timeMs: _elapsed[i] ?? 0,
            mode: 'exam',
            inkDoc: doc);
        _keepRead(i, p, done);
        await _app.deleteDraft(p.id);
      }
      if (!mounted) return;
      // 서술형은 한 문제씩 내 풀이를 띄워 놓고 스스로 채점한다
      for (var i = 0; i < _problems.length; i++) {
        if (!_problems[i].isEssay || _graded[i] != null) continue;
        await _open(i);
        if (!mounted) return;
        await _selfGrade(exam: true);
        if (!mounted) return;
      }
    }
    final results = <SessionItem>[
      for (var i = 0; i < _problems.length; i++)
        SessionItem(problem: _problems[i], graded: _graded[i], timeMs: _elapsed[i] ?? 0),
    ];
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    // close anything above this screen (e.g. the "finish exam?" dialog when time runs out)
    if (route != null) nav.popUntil((r) => r == route);
    nav.pushReplacement(MaterialPageRoute<void>(
      builder: (_) => ResultScreen(title: widget.title, items: results, mode: widget.mode),
    ));
  }

  // ------------------------------------------------------------ answers on the page
  bool _inBox(Rect b, Rect box) {
    if (!box.contains(b.center)) return false;
    final i = b.intersect(box);
    if (i.width <= 0 || i.height <= 0) return false;
    final area = b.width * b.height;
    // 칸 밖으로 조금 삐져나간 획(긴 분수 줄, 큰 괄호)도 답으로 읽는다
    return area <= 0 || i.width * i.height >= 0.4 * area;
  }

  List<InkStroke> _answerStrokes() {
    final ink = _ink;
    final r = _sheet.answerRect;
    if (ink == null || r == null) return const [];
    final box = r.inflate(20);
    return [
      for (final s in ink.strokes)
        if (s.tool == InkTool.pen && _inBox(s.bounds, box) && !(_notAnswer?.contains(s.id) ?? false)) s
    ];
  }

  (double, double)? _spanOf(List<InkStroke> strokes) {
    final r = _sheet.answerRect;
    if (strokes.isEmpty || r == null || r.width <= 0) return null;
    var a = double.infinity, b = -double.infinity;
    for (final s in strokes) {
      a = math.min(a, s.bounds.left);
      b = math.max(b, s.bounds.right);
    }
    return ((a - r.left) / r.width, (b - r.left) / r.width);
  }

  void _scheduleRecognize({bool force = false}) {
    if (!mounted || _ink == null || !_p.isShort || _locked) return;
    final strokes = _answerStrokes();
    final sig = strokes.map((s) => s.id).join(',');
    final empty = strokes.isEmpty;
    final span = _spanOf(strokes);
    if (empty != _boxEmpty || span != _inkSpan) {
      setState(() {
        _boxEmpty = empty;
        _inkSpan = span;
      });
    }
    if (!force && sig == _answerSig) return;
    _answerSig = sig;
    _recogTimer?.cancel();
    final i = _index;
    if (!empty && _settled[i] == sig && _answers.containsKey(i)) return;
    final no = _lastRead[i] = ++_readNo;
    if (empty) {
      _reads.remove(i);
      if (!_typed.contains(i) && (_answers.containsKey(i) || _cands.containsKey(i))) {
        setState(() {
          _answers.remove(i);
          _cands.remove(i);
        });
      }
      return;
    }
    if (!_app.settings.handwritingAnswer) return;
    void read() => _recognize(i, no, sig, strokes);
    _readNow = read;
    _recogTimer = Timer(const Duration(milliseconds: 600), read);
  }

  /// 읽는 사이에 다른 문제로 넘어가도 결과는 쓴 문제에 남는다.
  Future<void> _recognize(int i, int no, String sig, List<InkStroke> strokes) async {
    final r = _sheet.answerRect;
    if (r == null || !mounted) return;
    final p = _problems[i];
    setState(() => _recognizing = true);
    final local = [for (final s in strokes) s.translated(-r.left, -r.top)];
    final List<String> cands;
    final fake = SolveScreen.recognizerForTest;
    if (fake != null) {
      cands = await fake(p, local);
    } else {
      await Handwriting.instance.prepare();
      cands = await Handwriting.instance.recognize(local,
          width: r.width,
          height: r.height,
          shape: Handwriting.shapeOf(p.answer),
          list: Handwriting.isListAnswer(p.answer));
    }
    if (!mounted) return;
    final had = _reads[i];
    if (identical(_problems[i], p) && (had?.sig != sig || had!.cands.isEmpty) && (i != _index || _answerSig == sig)) {
      _reads[i] = AnswerRead(sig: sig, strokes: local, width: r.width, height: r.height, cands: cands);
    }
    setState(() {
      if (i == _index) _recognizing = false;
      if (_lastRead[i] != no || !identical(_problems[i], p) || _graded.containsKey(i)) return;
      _cands[i] = cands;
      if (cands.isNotEmpty) {
        _settled[i] = sig;
        _answers[i] = cands.first;
        _typed.remove(i);
      }
    });
  }

  /// 이 자리에 찍힌 누르는 글자 (답칸 안은 언제나 쓰는 자리라 뺀다). 화면에서 적어도 44 는 눌리게.
  SheetAction? _actionAt(Offset pos) {
    if (_sheet.answerRect?.contains(pos) ?? false) return null;
    final scale = _canvasKey.currentState?.scale ?? 1;
    return _sheetActions[_sheet.actionAt(pos, minSide: InkSideTools.hit / scale)];
  }

  /// Pen or finger tap on the page. Returns true when it picked something (no dot is drawn).
  bool _onTapPage(Offset pos, bool stylus) {
    final p = _p;
    final action = _actionAt(pos);
    if (action != null) {
      if (stylus || !InkCanvas.penBusy) action.onTap?.call(); // 쓰는 중에 닿은 손바닥은 무시
      return true;
    }
    if (p.isChoice) {
      final n = _sheet.choiceAt(pos, p.choiceCount);
      if (n == null) return false;
      if (!_locked) {
        HapticFeedback.selectionClick();
        setState(() {
          if (_answers[_index] == '$n') {
            _answers.remove(_index);
          } else {
            _answers[_index] = '$n';
          }
        });
        // 설정에서 켰을 때만, 객관식만. 시험은 끝에 한꺼번에 채점한다 (_grade 가 거른다)
        if (_app.settings.gradeOnPick) _grade();
      }
      return true;
    }
    final r = _sheet.answerRect;
    if (!stylus && !_locked && r != null && r.contains(pos)) {
      _editAnswer();
      return true;
    }
    return false;
  }

  Future<void> _editAnswer() async {
    final i = _index;
    final p = _p;
    var gradeNow = false;
    final res = await showAnswerKeypad(
      context,
      problem: p,
      initial: _answers[i] ?? '',
      candidates: _cands[i] ?? const [],
      onGrade: _exam ? null : () => gradeNow = true,
    );
    if (res == null || !mounted || i != _index) return;
    setState(() {
      if (res.isEmpty) {
        _answers.remove(i);
        _typed.remove(i);
      } else {
        _app.studyClock.touch();
        _answers[i] = res;
        _typed.add(i);
        _settle(i);
      }
    });
    if (gradeNow) await _grade();
  }

  /// 학생이 답을 정했다: 지금 답칸 필기는 다시 읽지 않는다.
  void _settle(int i) {
    if (_answerSig.isEmpty) return;
    _recogTimer?.cancel();
    _recognizing = false;
    _lastRead[i] = ++_readNo;
    _settled[i] = _answerSig;
  }

  // ------------------------------------------------------------ grading
  /// 동의한 학생의 단답형: 처음 읽은 것과 낸 답을 짝지어 남긴다. 낸 답이 그 필기의 답일 때만.
  void _keepRead(int i, Problem p, Attempt a) {
    final read = _reads[i];
    if (read != null && p.isShort && _settled[i] == read.sig) unawaited(LearningService.of(_app).add(p, a, read));
  }

  Future<void> _grade() async {
    final answer = _answers[_index];
    if (answer == null || answer.isEmpty || _exam || _locked) return;
    final p = _p;
    final i = _index;
    final time = _elapsedOf(i);
    _elapsed[i] = time;
    final g = gradeAnswer(p, answer);
    HapticFeedback.mediumImpact();
    widget.feed?.report(g.correct);
    setState(() => _graded[i] = g);
    _continueAfterGrade(p, g);
    if (!_retrying.contains(i)) {
      final done = await _app.record(
        p,
        answer: answer,
        expected: g.expectedDisplay,
        correct: g.correct,
        timeMs: time,
        mode: widget.mode,
        inkDoc: _inkDoc(),
      );
      _keepRead(i, p, done);
      await _app.deleteDraft(p.id);
    }
  }

  /// 채점 표시(○ · ╱)를 보여 준 다음 이어서 할 일. 다른 문제로 넘기거나 화면을 닫으면 하지 않는다.
  void _continueAfterGrade(Problem p, GradedAnswer g) {
    _gradedHere = true;
    _afterGrade?.cancel();
    if (_exam) return;
    if (widget.solutionAfterGrade && p.hasSolution) {
      _afterGrade = Timer(const Duration(milliseconds: 700), () => _openSolutionSoon(p, g));
    } else if (g.correct && !p.isEssay && _app.settings.autoAdvance) {
      _afterGrade = Timer(const Duration(milliseconds: 1400), () {
        if (_onTop) _turnBy(1);
      });
    }
  }

  void _openSolutionSoon(Problem p, GradedAnswer g) {
    if (!_onTop) return;
    if (_canvasKey.currentState?.turning ?? false) {
      // 넘기는 중이다: 넘어가면 그만두고(_open 이 끈다), 제자리로 돌아오면 연다
      _afterGrade = Timer(const Duration(milliseconds: 200), () => _openSolutionSoon(p, g));
      return;
    }
    _showSolution(p, g);
  }

  Future<void> _showSolution(Problem p, GradedAnswer g) {
    _afterGrade?.cancel();
    return _whileReading(() => showSolutionSheet(context, p, g, fontSize: shownFont(p)));
  }

  /// 화면에 보이는 문제 글자 크기 (px, 확대하기 전). 해설을 같은 크기로 보이게 한다.
  /// 원본 PDF 는 본문을 9.5pt 로 보고 1pt 가 화면에서 몇 px 인지로 셈한다.
  @visibleForTesting
  double? shownFont(Problem p) {
    final canvas = _canvasKey.currentState;
    if (canvas == null) return null;
    final k = _layout;
    final view = canvas.scale / canvas.zoom * k.viewZoom(_size); // 종이 1 이 처음 화면에서 몇 px
    final pdf = p.pdf;
    if (pdf == null) return 25 * k.perUnit * view;
    return 9.5 * ProblemSheet.pdfPerPt(pdf, k, passage: _app.bank.passageOf(p) != null) * view;
  }

  /// 서술형 스스로 채점 → 기록 (만점이 아니면 오답노트로).
  Future<void> _selfGrade({bool exam = false}) async {
    if (_locked && !exam) return;
    final p = _p;
    final i = _index;
    final score = await _whileReading(() => showEssaySelfGrade(context, p, fontSize: shownFont(p)));
    if (score == null || !mounted) return;
    final max = p.essayMax;
    final time = _elapsedOf(i);
    _elapsed[i] = time;
    final g = GradedAnswer('$score/$max점', score >= max, expectedDisplay(p));
    HapticFeedback.mediumImpact();
    setState(() => _graded[i] = g);
    _continueAfterGrade(p, g);
    if (!_retrying.contains(i)) {
      await _app.record(p,
          answer: g.given,
          expected: g.expectedDisplay,
          correct: g.correct,
          timeMs: time,
          mode: exam ? 'exam' : widget.mode,
          inkDoc: _inkDoc());
      await _app.deleteDraft(p.id);
    }
  }

  Future<void> _confirmFinish() async {
    final missing = _problems.where((q) => !q.isEssay).length - _answers.length;
    final essays = _problems.where((q) => q.isEssay).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('시험을 마칠까요?'),
        content: Text((missing > 0 ? '아직 답하지 않은 문제가 $missing개 있어요. 마치면 바로 채점돼요.' : '모든 문제에 답했어요. 채점할까요?') +
            (essays > 0 ? '\n서술형 $essays문제는 채점이 끝난 뒤 하나씩 스스로 채점해요.' : '')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('계속 풀기')),
          FilledButton(
              key: const Key('exam-finish-ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('채점하기')),
        ],
      ),
    );
    if (ok == true) _finish();
  }

  void _addVariant() {
    final v = _app.makeVariant(_p);
    if (v.id == _p.id) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이 문제는 변형문제를 만들 수 없어요')));
      return;
    }
    Map<int, T> shift<T>(Map<int, T> m) => {for (final e in m.entries) (e.key > _index ? e.key + 1 : e.key): e.value};
    void reset<T>(Map<int, T> m) {
      final s = shift(m);
      m
        ..clear()
        ..addAll(s);
    }

    Set<int> shiftSet(Set<int> s) => {for (final k in s) k > _index ? k + 1 : k};
    setState(() {
      _problems.insert(_index + 1, v);
      reset(_graded);
      reset(_elapsed);
      reset(_answers);
      reset(_cands);
      reset(_settled);
      reset(_reads);
      reset(_lastRead);
      reset(_gradedInk);
      reset(_boxes);
      final r = shiftSet(_retrying), t = shiftSet(_typed);
      _retrying
        ..clear()
        ..addAll(r);
      _typed
        ..clear()
        ..addAll(t);
    });
    _goTo(_index + 1);
  }

  void _retry() {
    _afterGrade?.cancel();
    setState(() {
      _graded.remove(_index);
      _retrying.add(_index);
      _since = DateTime.now();
      if (_p.isChoice) _answers.remove(_index);
    });
    _scheduleRecognize(force: true);
  }

  void _onTeacherMessage(LiveMessage m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 6),
      content: Row(children: [
        const Icon(Icons.campaign_rounded, color: Colors.white),
        const SizedBox(width: 10),
        Expanded(child: Text('${m.from}: ${m.text}')),
      ]),
    ));
  }

  void _showHint() {
    final h = _p.hint;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('힌트'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: MathText(h == null || h.isEmpty ? '이 문제는 힌트가 없어요. 조건을 하나씩 식으로 옮겨 보세요.' : h,
              style: const TextStyle(fontSize: 17, color: AppColors.ink, height: 1.7)),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('확인'))],
      ),
    );
  }

  void _useCandidate(String v) {
    HapticFeedback.selectionClick();
    _app.studyClock.touch();
    setState(() {
      _answers[_index] = v;
      _settle(_index);
    });
  }

  String? _answerNote(AppState app) {
    if (!_p.isShort || _locked || (_answers[_index] ?? '').isNotEmpty) return null;
    if (_recognizing) return '인식 중…';
    if (!app.settings.handwritingAnswer) return '답칸을 톡 누르면 답을 입력할 수 있어요';
    final status = SolveScreen.recognizerForTest == null ? Handwriting.instance.status.value : HandwritingStatus.ready;
    return switch (status) {
      HandwritingStatus.downloading => '필기 인식 준비 중… (처음 한 번만)',
      HandwritingStatus.unavailable => '필기 인식을 쓸 수 없어요 · 답칸을 톡 눌러 입력하세요',
      // 읽어 보고 나서야 말한다 (쓰는 도중에는 아직 읽지 않았다)
      _ => _boxEmpty || (_recogTimer?.isActive ?? false) || _cands[_index]?.isEmpty != true ? null : '인식하지 못했어요 · 크게 다시 쓰거나 직접 입력하세요',
    };
  }

  // ------------------------------------------------------------ UI
  /// 지금 문제지. [peek] 을 주면 넘기는 동안 비칠 앞뒤 문제지 (보기만 한다).
  ProblemSheet _problemSheet(AppState app, {({int index, SheetLayout layout, ExamSheetKeys keys, bool blank})? peek}) {
    final i = peek?.index ?? _index;
    final p = _problems[i];
    final graded = _exam ? null : _graded[i];
    final answer = _answers[i] ?? '';
    final has = answer.isNotEmpty;
    final k = peek?.layout ?? _layout;

    final passage = app.bank.passageOf(p);
    String? passageLabel;
    if (passage != null) {
      var a = i, b = i;
      while (a > 0 && _problems[a - 1].passageId == p.passageId) {
        a--;
      }
      while (b < _problems.length - 1 && _problems[b + 1].passageId == p.passageId) {
        b++;
      }
      passageLabel = a == b ? '다음 글을 읽고 물음에 답하시오.' : '[${a + 1}~${b + 1}] 다음 글을 읽고 물음에 답하시오.';
    }

    // 답 아래 한 줄과 누르는 글자들
    String? status;
    var statusColor = AppColors.inkMuted;
    SheetAction? grade, edit;
    var candidates = const <SheetAction>[];
    var actions = const <SheetAction>[];
    if (graded != null) {
      statusColor = graded.correct ? AppColors.correct : AppColors.wrong;
      status = p.isEssay
          ? '${graded.given}${graded.correct ? ' · 만점!' : ''}'
          : (graded.correct ? '정답이에요!' : '오답 · 정답 ${_expected(p, graded)}');
      actions = [
        SheetAction('solution', '해설', () => _showSolution(p, graded), color: AppColors.ink),
        if (_app.hasVariant(p)) SheetAction('variant', '변형', _addVariant, color: AppColors.ink),
        if (_app.community != null || _app.signedIn) SheetAction('ask', '질문', _ask, color: AppColors.ink),
        if (!graded.correct) SheetAction('retry', '다시', _retry, color: AppColors.ink),
      ];
    } else if (p.isEssay) {
      if (_exam) {
        status = '시험이 끝나면 스스로 채점해요';
      } else {
        grade = SheetAction('self-grade', '스스로 채점', _selfGrade);
      }
    } else {
      if (!_exam) grade = SheetAction('submit', '채점', has ? _grade : null);
      if (p.isChoice) {
        status = has ? '${circled(int.tryParse(answer) ?? 0)} 선택' : '선지를 눌러 고르세요';
        if (has) statusColor = AppColors.ink;
      } else {
        edit = SheetAction('answer-edit', '직접 입력', _editAnswer, color: AppColors.inkSoft);
        if (has && (peek != null || !_recognizing)) {
          candidates = [
            for (final (n, c) in (_cands[i] ?? const <String>[]).where((c) => c != answer).take(3).indexed)
              SheetAction('cand-$n', c, () => _useCandidate(c), color: AppColors.ink, math: true),
          ];
        }
      }
    }
    if (peek == null) {
      _sheetActions = {
        for (final a in [if (grade != null) grade, if (edit != null) edit, ...candidates, ...actions]) a.id: a
      };
    }

    return ProblemSheet(
      passage: passage,
      passageLabel: passageLabel,
      problem: p,
      number: i + 1,
      keys: peek?.keys ?? _sheet,
      selectedChoice: p.isChoice ? int.tryParse(graded?.given ?? answer) : null,
      revealAnswer: graded != null && !graded.correct,
      mark: graded?.correct,
      markDrawn: peek != null || !_gradedHere,
      previous: _exam || graded != null ? null : app.lastResult(app.baseIdOf(p)),
      answerText: graded?.given ?? answer,
      answerNote: peek == null ? _answerNote(app) : null,
      answerBoxEmpty: peek == null ? _boxEmpty : _boxes[i]?.$1 ?? peek.blank,
      answerInk: peek == null ? _inkSpan : _boxes[i]?.$2,
      candidates: candidates,
      gradeAction: grade,
      editAction: edit,
      status: status,
      statusColor: statusColor,
      actions: actions,
      zoom: k.zoom,
      columnFraction: k.fractionFor(passage != null),
      pageShare: k.pageShare,
      compact: k.compact,
      dense: k.dense,
      serif: app.settings.examFont,
    );
  }

  /// 그쪽으로 넘기면 보일 종이: 그 문제에 쓴 때의 배치로 놓은 문제지와 저장된 필기.
  /// 개념으로 돌아가는 쪽과 아직 뽑지 않은 문제는 빈 종이다.
  Widget? _peek(BuildContext context, int dir) {
    final i = _index + dir;
    if (i < 0 || i >= _problems.length) return null;
    final p = _problems[i];
    final doc = _near[i];
    final blank = doc == null || doc.isEmpty;
    final layout = blank
        ? SheetLayout.fresh(_size, passage: _app.bank.passageOf(p) != null)
        : SheetLayout.of(doc.sheet, _size);
    final keys = _peekKeys[dir]!;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: SizedBox(
          width: kPageWidth,
          height: math.max(doc?.pageHeight ?? 0, _pageHeightFor(this.context, p)),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
                left: 0,
                top: 0,
                width: kPageWidth,
                child: _problemSheet(_app, peek: (index: i, layout: layout, keys: keys, blank: blank))),
            if (!blank) Positioned.fill(child: CustomPaint(painter: _StoredInk(doc.strokes))),
          ]),
        ),
      ),
    );
  }

  /// 정답 글자. 분수·루트가 있으면 수식으로.
  String _expected(Problem p, GradedAnswer g) {
    if (p.isChoice || RegExp(r'^[-0-9.,\s]*$').hasMatch(p.answer)) return g.expectedDisplay;
    return [answerMath(p.answer), p.answerUnit ?? ''].where((t) => t.isNotEmpty).join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final ink = _ink;
    if (ink == null) return const Scaffold(backgroundColor: AppColors.surface);
    final k = _layout;
    final viewZoom = k.viewZoom(_size);
    _refitView(viewZoom);
    final (left, right) = ProblemSheet.columnSpan(
        zoom: k.zoom, columnFraction: k.fractionFor(app.bank.passageOf(_p) != null), pageShare: k.pageShare, compact: k.compact);

    final canvas = Stack(children: [
      Positioned.fill(
        child: RepaintBoundary(
          key: _pageShot,
          child: InkCanvas(
            key: _canvasKey,
            controller: ink,
            onTapPage: _onTapPage,
            onTurn: _onTurn,
            canTurn: _canTurn,
            peek: _peek,
            buttonAt: (pos) => _actionAt(pos) != null,
            // 모눈은 풀이 공간에만 있고 문제 쪽으로 오면서 서서히 사라진다
            look: PaperLook(fadeStart: right, fadeEnd: math.min(right + 190, kPageWidth)),
            underlay: NotificationListener<SizeChangedLayoutNotification>(
              onNotification: (_) {
                _fitPageSoon();
                return false;
              },
              child: SizeChangedLayoutNotifier(child: _problemSheet(app)),
            ),
            initialZoom: viewZoom,
            returnButton: true,
          ),
        ),
      ),
      Positioned(left: 0, right: 0, bottom: 10, child: Center(child: ShapeSnapHint(controller: ink, flat: true))),
      Positioned(left: 16, right: 16, bottom: 56, child: Center(child: PlacingHint(controller: ink, flat: true))),
    ]);

    return StudyTracked(subjectId: _p.subjectId, solving: !_resting, child: Scaffold(
      backgroundColor: AppColors.surface,
      body: SafeArea(
        child: Column(children: [
          _progressLine(),
          if (!_full) _topBar(app),
          Expanded(
            child: ListenableBuilder(
              listenable: app.live?.status ?? const AlwaysStoppedAnimation<double>(0),
              builder: (context, _) => InkSideTools(
                controller: ink,
                onSettingsChanged: () => app.updateInk((_) {}),
                onResetView: () => _canvasKey.currentState?.resetView(),
                axis: AppLayout(_size).penTools,
                actions: _moreActions(app),
                footer: _footer(app, left / kPageWidth * viewZoom),
                child: canvas,
              ),
            ),
          ),
        ]),
      ),
    ));
  }

  // ---------- 둘레
  /// 맨 위의 가는 진행선: 지금 문제 / 전체 (끝이 없는 무한 풀기에서는 바탕 줄만).
  Widget _progressLine() => SizedBox(
        key: const Key('progress-line'),
        height: 3,
        child: Stack(children: [
          const Positioned(left: 0, right: 0, bottom: 0, height: 1, child: ColoredBox(color: AppColors.line)),
          if (widget.feed == null)
            Positioned.fill(
              child: AnimatedFractionallySizedBox(
                duration: const Duration(milliseconds: 220),
                alignment: Alignment.centerLeft,
                widthFactor: (_index + 1) / _problems.length,
                child: const ColoredBox(color: AppColors.accent),
              ),
            ),
        ]),
      );

  /// 왼쪽 아래 한 줄: 3 / 20 · 시계 · 이전 · 다음 (시험은 시험 종료, 무한 풀기는 그만 풀기).
  Widget _footer(AppState app, double leftShare) {
    final feed = widget.feed;
    final last = _index == _problems.length - 1 && feed == null;
    final graded = !_exam && _graded.containsKey(_index);
    return PalmGuard(
      child: LayoutBuilder(builder: (context, box) {
        final narrow = box.maxWidth < 560;
        final gap = narrow ? 0.0 : 18.0;
        // 폰에서 '시험 종료'·'그만 풀기' 까지 한 줄에 놓을 때는 이전·다음을 화살표만
        final tight = narrow && (_exam || feed != null);
        final back = widget.backLabel;
        final arrow = tight || (narrow && back != null);
        final items = <Widget>[
          if (back != null)
            _FootButton(
              key: const Key('back-to-reading'),
              label: back,
              before: Icons.arrow_back_rounded,
              onTap: _backToReading,
            ),
          _FootButton(
            key: const Key('jump'),
            label: feed != null ? '${_index + 1}번째' : '${_index + 1} / ${_problems.length}',
            tooltip: '문제 번호로 이동',
            onTap: _jump,
          ),
          if (_exam && widget.timeLimitMs != null)
            _Countdown(
              endsAt: _examStart.add(Duration(milliseconds: widget.timeLimitMs!)),
              onTimeout: _onExamTimeout,
              short: narrow,
            )
          else if (app.settings.showTimer)
            _Elapsed(elapsed: () => _elapsedOf(_index), icon: !(narrow && back != null)),
          // 첫 문제에서는 돌아가기가 이전 자리를 대신한다
          if (back == null || _index > 0)
            _FootButton(
              key: const Key('prev'),
              label: arrow ? '' : '이전',
              tooltip: arrow ? '이전' : null,
              before: Icons.chevron_left_rounded,
              onTap: _index > 0 ? () => _turnBy(-1) : null,
            ),
          _FootButton(
            key: const Key('next'),
            label: last && !_exam ? '결과 보기' : (tight ? '' : '다음'),
            tooltip: tight ? '다음' : null,
            after: Icons.chevron_right_rounded,
            color: graded ? AppColors.accent : AppColors.ink,
            onTap: last && _exam ? null : () => _turnBy(1), // 시험의 마지막은 옆의 "시험 종료"
          ),
          if (_exam)
            _FootButton(
              key: const Key('exam-finish'),
              label: '${tight ? '종료' : '시험 종료'} ${_answers.length}/${_problems.where((q) => !q.isEssay).length}',
              color: AppColors.accent,
              onTap: _confirmFinish,
            ),
          if (feed != null) _FootButton(key: const Key('endless-stop'), label: '그만 풀기', onTap: _finish),
        ];
        final row = Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: narrow ? MainAxisAlignment.spaceBetween : MainAxisAlignment.start,
          children: [
            for (final (i, w) in items.indexed) ...[if (i > 0) SizedBox(width: gap), w],
          ],
        );
        // 글 시작선을 문제와 맞춘다
        final left = narrow ? 8.0 : math.max(8.0, box.maxWidth * leftShare - _FootButton.pad);
        return Container(
          height: AppLayout(_size).short ? 46 : 52,
          alignment: Alignment.centerLeft,
          padding: EdgeInsets.only(left: left, right: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: narrow ? math.max(0, box.maxWidth - left - 8) : 0),
              child: row,
            ),
          ),
        );
      }),
    );
  }

  /// 문제 번호로 이동: 번호판. 맞음·틀림(시험은 답했는지)을 색으로 보여 준다.
  Future<void> _jump() async {
    final to = await showDialog<int>(
      context: context,
      barrierColor: AppColors.ink.withValues(alpha: .06),
      builder: (ctx) => SafeArea(
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 60),
            child: Material(
              color: AppColors.surface,
              elevation: 10,
              shadowColor: AppColors.ink.withValues(alpha: .28),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.radiusLarge)),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 332, maxHeight: MediaQuery.sizeOf(ctx).height * 0.6),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(10),
                  child: Wrap(children: [
                    for (var i = 0; i < _problems.length; i++)
                      InkWell(
                        key: Key('jump-${i + 1}'),
                        customBorder: const CircleBorder(),
                        onTap: () => Navigator.pop(ctx, i),
                        child: Container(
                          width: 51,
                          height: 48,
                          decoration: i == _index
                              ? const BoxDecoration(color: AppColors.accentSoft, shape: BoxShape.circle)
                              : null,
                          child: Center(
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              Text('${i + 1}',
                                  style: TextStyle(
                                      fontSize: 17,
                                      height: 1.2,
                                      fontFeatures: AppColors.tabular,
                                      fontWeight: i == _index ? FontWeight.w600 : FontWeight.w500,
                                      color: _jumpColor(_app, i))),
                              if (_resultAt(_app, i) case final done?) SolvedMark(correct: done, size: 14),
                            ]),
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (to != null && mounted) _goTo(to);
  }

  /// 번호 목록에 보일 결과: 방금 채점한 것, 없으면 전에 푼 것. 시험 중에는 보이지 않는다.
  bool? _resultAt(AppState app, int i) =>
      _exam ? null : _graded[i]?.correct ?? app.lastResult(app.baseIdOf(_problems[i]));

  Color _jumpColor(AppState app, int i) {
    if (_exam) return i == _index ? AppColors.accent : (_answers.containsKey(i) ? AppColors.ink : AppColors.inkMuted);
    return SolvedMark.colorOf(_resultAt(app, i)) ?? (i == _index ? AppColors.accent : AppColors.inkMuted);
  }

  /// "더보기" 의 풀이 화면 메뉴. 전체화면을 끄면 위쪽 막대에 있는 것은 뺀다.
  List<RailAction> _moreActions(AppState app) {
    final id = app.baseIdOf(_p);
    final marked = app.stateOf(id).bookmarked;
    final share = _liveState(app);
    return [
      if (_full && !_exam) RailAction(icon: Icons.lightbulb_outline_rounded, label: '힌트', onTap: _showHint),
      if (!_exam && app.signedIn && !app.isTeacher)
        RailAction(
            key: const Key('ask-anytime'), icon: Icons.contact_support_outlined, label: '선생님께 질문', onTap: _ask),
      if (_full) ...[
        RailAction(
            key: const Key('bookmark'),
            icon: marked ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            label: marked ? '북마크 해제' : '북마크',
            color: marked ? AppColors.accent : null,
            onTap: () => app.toggleBookmark(id)),
        if (share != null) RailAction(icon: Icons.podcasts_rounded, label: share.$1, color: share.$2),
        RailAction(
            key: const Key('fullscreen-toggle'),
            icon: Icons.fullscreen_exit_rounded,
            label: '전체화면 끄기',
            onTap: () => _setFull(false)),
        RailAction(
            key: const Key('leave'),
            icon: Icons.arrow_back_rounded,
            label: '나가기',
            onTap: () => Navigator.of(context).maybePop()),
      ],
      RailAction(
          key: const Key('feedback'),
          label: '불편한 점 알리기',
          onTap: () => showFeedback(context, where: '문제 풀기', problemId: _p.id)),
    ];
  }

  /// 질문: 선생님께 (지금 페이지 사진과 함께) 또는 커뮤니티에.
  Future<void> _ask() async {
    final app = _app;
    final p = _p;
    final canTeacher = app.signedIn && !app.isTeacher;
    final canCommunity = app.community != null;
    var choice = canTeacher ? 'teacher' : 'community';
    if (canTeacher && canCommunity) {
      final picked = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              key: const Key('ask-teacher'),
              leading: const Icon(Icons.co_present_outlined, color: AppColors.ink),
              title: const Text('선생님께 질문', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(app.myTeachers.isEmpty
                  ? '선생님과 먼저 연결해요 (초대 코드)'
                  : '지금 풀이 화면을 사진으로 함께 보내요 · ${app.myTeachers.map((t) => t.name).join(', ')}'),
              onTap: () => Navigator.pop(c, 'teacher'),
            ),
            ListTile(
              key: const Key('ask-community'),
              leading: const Icon(Icons.forum_outlined, color: AppColors.ink),
              title: const Text('커뮤니티 질문 게시판에', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('같은 과목을 공부하는 대학생들과 함께 풀어 봐요'),
              onTap: () => Navigator.pop(c, 'community'),
            ),
            const SizedBox(height: 12),
          ]),
        ),
      );
      if (picked == null) return;
      choice = picked;
    }
    if (!mounted) return;
    if (choice == 'community') {
      await Navigator.of(context).push(MaterialPageRoute<bool>(
          builder: (_) => WritePostScreen(problem: p.isVariant ? (app.problem(p.familyId) ?? p) : p)));
      return;
    }
    final shot = await capturePng(_pageShot, pixelRatio: 1.0);
    if (!mounted) return;
    await AskTeacherScreen.open(context, problem: p, snapshot: shot);
  }

  void _onExamTimeout() {
    if (mounted && !_finishing) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('시간이 끝났어요. 채점할게요.')));
      _finish();
    }
  }

  Widget _topBar(AppState app) {
    final id = app.baseIdOf(_p);
    final marked = app.stateOf(id).bookmarked;
    final share = _liveState(app);
    return PalmGuard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Row(children: [
          IconButton(
            tooltip: '나가기',
            onPressed: PalmGuard.wrap(() => Navigator.of(context).maybePop()),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.3)),
          ),
          if (share != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(share.$1, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: share.$2)),
            ),
          IconButton(
            tooltip: '힌트',
            onPressed: _exam ? null : PalmGuard.wrap(_showHint),
            icon: const Icon(Icons.lightbulb_outline_rounded),
          ),
          IconButton(
            tooltip: marked ? '북마크 해제' : '북마크',
            onPressed: PalmGuard.wrap(() => app.toggleBookmark(id)),
            icon: Icon(marked ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                color: marked ? AppColors.accent : null),
          ),
          IconButton(
            key: const Key('fullscreen-toggle'),
            tooltip: '전체화면으로 풀기',
            onPressed: PalmGuard.wrap(() => _setFull(true)),
            icon: const Icon(Icons.fullscreen_rounded),
          ),
        ]),
      ),
    );
  }

  /// 선생님과의 실시간 공유 상태 (공유를 쓰지 않으면 null).
  (String, Color)? _liveState(AppState app) {
    final live = app.live;
    if (live == null || !app.settings.liveEnabled) return null;
    return switch (live.status.value) {
      LiveStatus.online => ('선생님과 공유 중', AppColors.correct),
      LiveStatus.connecting => ('연결 중', AppColors.inkMuted),
      LiveStatus.error => ('연결 끊김', AppColors.wrong),
      LiveStatus.off => ('공유 꺼짐', AppColors.inkMuted),
    };
  }
}

/// 저장된 필기를 그리기만 한다 (넘기는 동안 비치는 앞뒤 문제).
class _StoredInk extends CustomPainter {
  _StoredInk(this.strokes);
  final List<InkStroke> strokes;

  @override
  void paint(Canvas canvas, Size size) => StrokeRenderer.paintAll(canvas, strokes);

  @override
  bool shouldRepaint(_StoredInk old) => !identical(old.strokes, strokes);
}

const _footStyle = TextStyle(
    fontSize: 16, height: 1.2, fontWeight: FontWeight.w500, color: AppColors.ink, fontFeatures: AppColors.tabular);

/// 아래 줄의 글자 버튼 (가는 화살표만 곁들인다). 누르는 자리는 44 이상.
class _FootButton extends StatelessWidget {
  const _FootButton(
      {super.key, required this.label, required this.onTap, this.tooltip, this.before, this.after, this.color = AppColors.ink});
  final String label;
  final String? tooltip;
  final VoidCallback? onTap;
  final IconData? before, after;
  final Color color;

  static const double pad = 6;

  @override
  Widget build(BuildContext context) {
    final c = onTap == null ? AppColors.lineStrong : color;
    final body = Semantics(
      button: true,
      enabled: onTap != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: PalmGuard.wrap(onTap),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: InkSideTools.hit, minHeight: InkSideTools.hit),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: pad),
            child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              if (before != null) Icon(before, size: 22, color: c),
              if (before == Icons.arrow_back_rounded) const SizedBox(width: 4), // 꺾쇠와 달리 그림이 칸에 꽉 찬다
              Text(label, style: _footStyle.copyWith(color: c)),
              if (after != null) Icon(after, size: 22, color: c),
            ]),
          ),
        ),
      ),
    );
    return tooltip == null ? body : Tooltip(message: tooltip!, child: body);
  }
}

class _ClockText extends StatelessWidget {
  const _ClockText(this.text, {this.color = AppColors.ink, this.icon = true});
  final String text;
  final bool icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon) ...[Icon(Icons.schedule_rounded, size: 18, color: color), const SizedBox(width: 6)],
          Text(text, style: _footStyle.copyWith(color: color)),
        ]),
      );
}

/// Ticks once a second on its own so the page (math, ink) is not rebuilt by the clock.
class _Elapsed extends StatefulWidget {
  const _Elapsed({required this.elapsed, this.icon = true});
  final int Function() elapsed;
  final bool icon;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ClockText(fmtClock(widget.elapsed()), icon: widget.icon);
}

class _Countdown extends StatefulWidget {
  const _Countdown({required this.endsAt, required this.onTimeout, this.short = false});

  /// 좁은 화면: "남은 시간" 글자를 뺀다.
  final bool short;
  final DateTime endsAt;
  final VoidCallback onTimeout;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  Timer? _t;
  bool _fired = false;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (!_fired && DateTime.now().isAfter(widget.endsAt)) {
        _fired = true;
        widget.onTimeout();
      }
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.endsAt.difference(DateTime.now()).inMilliseconds;
    final urgent = left < 60000;
    return _ClockText('${widget.short ? '' : '남은 시간 '}${fmtClock(left < 0 ? 0 : left)}',
        color: urgent ? AppColors.wrong : AppColors.ink);
  }
}
