import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/problem.dart';
import '../core/problem_bank.dart';
import '../core/subject_book.dart';
import '../core/variants.dart';
import '../ink/ink_controller.dart';
import '../ink/ink_model.dart';
import '../services/account_api.dart';
import '../services/community_api.dart';
import '../services/content_import.dart';
import '../services/content_sync.dart';
import '../services/learning.dart';
import '../services/legal.dart';
import '../services/live_sync.dart';
import '../services/note_sync.dart';
import 'analysis.dart';
import 'billing.dart';
import 'book_downloads.dart';
import 'book_shelf.dart';
import 'goals.dart';
import 'learner.dart';
import 'learning_consent.dart';
import 'record_sync.dart';
import 'records.dart';
import '../pdf/pdf_store.dart';
import 'storage.dart';
import 'study_clock.dart';
import 'theme.dart';

class Tally {
  int solved = 0;
  int correct = 0;
  int timeMs = 0;
  double get accuracy => solved == 0 ? 0 : correct / solved;
}

class AppState extends ChangeNotifier {
  AppState({required this.storage, required ProblemBank baseBank, this.enableLive = true, this.autoSyncBooks = true, this.noteApi = HttpNoteApi.new, this.accountApi = AccountApi.of, Billing? billing})
      : _baseBank = baseBank,
        _contentBank = baseBank,
        bank = baseBank,
        billing = billing ?? Billing(storage: storage) {
    this.billing.onChanged = _billingChanged;
    // 교재 파일의 원본 PDF 를 그릴 때 꺼내는 곳
    PdfStore.instance = PdfStore(storage);
  }

  final Storage storage;

  /// 구독 권한과 교재 잠금 (lib/app/billing.dart).
  final Billing billing;

  /// 로그인한 뒤·앱을 켤 때 교재를 저절로 주고받는다 (테스트에서는 끈다).
  final bool autoSyncBooks;

  /// 필기를 주고받는 서버 (시험에서 바꿔 끼운다).
  final NoteApi Function(Account a) noteApi;

  /// 기록을 주고받는 서버 (시험에서 바꿔 끼운다).
  final AccountApi Function(Account a) accountApi;
  final ProblemBank _baseBank;

  /// Bundled content + packs downloaded from the content server + imported 교재 files.
  ProblemBank _contentBank;
  List<Subject> _packs = const [];
  List<Workbook>? _packWorkbooks;
  List<BookBundle> _books = const [];

  /// 교재 파일로 넣은 교재 (설정 → 교재 파일).
  List<ImportedBook> importedBooks = [];

  /// 마지막으로 받은 서버 교재 목록.
  List<ServerBook> _serverBooks = const [];

  /// 볼 수 있지만 아직 이 기기에 받지 않은 문제집들 (이름과 문항 수만 안다) — 문제집 id 별 서버 교재.
  Map<String, ServerBook> _waitingFrom = const {};
  List<Workbook> waitingWorkbooks = const [];
  final bool enableLive;
  ProblemBank bank;

  List<Profile> profiles = [];
  late Profile profile;
  AppSettings settings = AppSettings();
  InkSettings ink = InkSettings();
  List<Attempt> attempts = [];
  Map<String, ProblemState> states = {};
  List<Problem> customProblems = [];
  bool ready = false;

  // learner / study management
  Learner learner = Learner();
  DailySet? _daily;
  List<StudySession> sessions = [];
  int? studyStartedAt;

  /// 저절로 잰 공부시간.
  late final StudyClock studyClock = StudyClock(now: () => _now, onClosed: _studyClosed);
  List<TodoItem> todos = [];
  List<ExamScore> scores = [];
  String syncMessage = '';
  bool syncing = false;

  // accounts (학생 / 선생님)
  /// The user chose "로그인 없이 쓰기" on the welcome screen.
  bool offlineMode = false;

  /// Server address last used on the welcome screen.
  String lastServer = '';

  /// Latest /api/me (counts for badges, linked teachers, invite code).
  MeInfo? me;

  /// 여러 기기의 기록 합치기 (record_sync.dart). 프로필마다 하나.
  RecordSync recordSync = RecordSync();
  Timer? _recordsTimer;
  Timer? _meTimer;
  String lastRecordsSync = '';

  LiveSync? _live;
  LiveSync? get live => _live;

  final math.Random _rand = math.Random();
  Timer? _saveTimer;
  int _revision = 0;

  // ------------------------------------------------------------------ init
  Future<void> init() async {
    final raw = await storage.read('profiles.json');
    String? currentId;
    if (raw != null) {
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        profiles = [for (final p in (j['list'] as List? ?? const [])) Profile.fromJson((p as Map).cast<String, dynamic>())];
        currentId = j['current'] as String?;
        offlineMode = j['offline'] == true;
        lastServer = currentServer((j['server'] as String?) ?? '');
      } catch (e) {
        debugPrint('profiles.json broken: $e');
      }
    }
    final fresh = profiles.isEmpty;
    if (fresh) {
      profiles = [Profile(id: _newId(), name: '학생', color: 0xFF2F6BFF, createdAt: _now)];
    }
    profile = profiles.firstWhere((p) => p.id == currentId, orElse: () => profiles.first);
    // the first profile must be on disk right away, or a restart would start a new one (and lose the records)
    if (fresh) await _saveProfiles();
    final (packs, wbs) = await ContentSync(storage).loadCached();
    _packs = packs;
    _packWorkbooks = wbs;
    final imports = ContentImport(storage);
    importedBooks = await imports.list();
    _books = await imports.loadAll();
    await billing.loadInvite();
    await _loadProfileData();
    ready = true;
    notifyListeners();
    // 교재는 서버가 본이다 — 켤 때마다 조용히 받아 온다 (못 받으면 지난번에 받아 둔 것으로 쓴다)
    syncContentSoon();
    _afterSignIn(restore: false);
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;
  String _newId() => '${_now.toRadixString(36)}${_rand.nextInt(1 << 30).toRadixString(36)}';
  String _pp(String f) => 'profiles/${profile.id}/$f';

  Future<void> _loadProfileData() async {
    _closeDrafts();
    settings = AppSettings();
    ink = InkSettings();
    attempts = [];
    states = {};
    customProblems = [];
    learner = Learner();
    _daily = null;
    sessions = [];
    studyStartedAt = null;
    studyClock.load(null);
    todos = [];
    scores = [];
    readConcepts = <String>{};
    reviewConcepts = <String>{};
    recordSync = RecordSync();
    me = null;
    _serverBooks = const [];
    _hurried.clear();
    final raw = await storage.read(_pp('state.json'));
    if (raw != null) {
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        if (j['settings'] is Map) settings = AppSettings.fromJson((j['settings'] as Map).cast<String, dynamic>());
        if (j['ink'] is Map) ink = InkSettings.fromJson((j['ink'] as Map).cast<String, dynamic>());
        attempts = [
          for (final a in (j['attempts'] as List? ?? const [])) Attempt.fromJson((a as Map).cast<String, dynamic>())
        ];
        for (final s in (j['states'] as List? ?? const [])) {
          final st = ProblemState.fromJson((s as Map).cast<String, dynamic>());
          states[st.baseId] = st;
        }
        customProblems = [
          for (final p in (j['custom'] as List? ?? const []))
            Problem.fromJson((p as Map).cast<String, dynamic>(),
                subjectId: ProblemBank.customSubjectId, subjectName: ProblemBank.customSubjectName)
        ];
        Map<String, dynamic> m(Object? o) => (o as Map).cast<String, dynamic>();
        if (j['learner'] is Map) learner = Learner.fromJson(m(j['learner']));
        if (j['daily'] is Map) _daily = DailySet.fromJson(m(j['daily']));
        sessions = [for (final x in (j['sessions'] as List? ?? const [])) StudySession.fromJson(m(x))];
        studyStartedAt = (j['studyStart'] as num?)?.toInt();
        studyClock.load(j['clock']);
        todos = [for (final x in (j['todos'] as List? ?? const [])) TodoItem.fromJson(m(x))];
        scores = [for (final x in (j['scores'] as List? ?? const [])) ExamScore.fromJson(m(x))];
        readConcepts = {for (final x in (j['readConcepts'] as List? ?? const [])) '$x'};
        reviewConcepts = {for (final x in (j['reviewConcepts'] as List? ?? const [])) '$x'};
        recordSync =
            RecordSync.load(j['rec'], attempts: attempts, states: states, synced: (j['synced'] as num?)?.toInt() ?? 0);
        if (!_shared) recordSync.forgetUnsent();
      } catch (e) {
        debugPrint('state.json broken: $e');
      }
    }
    await billing.load(account, 'profiles/${profile.id}'); // 잠긴 교재를 거르려면 교재를 짜기 전에
    _composeContent();
    _rebuildBank();
    _configureLive();
    _revision++;
  }

  void _composeContent() {
    _contentBank = billing.openBank(_baseBank.withPacks(_packs, workbooks: _packWorkbooks), _books);
    final here = {for (final b in importedBooks) b.id};
    final from = <String, ServerBook>{};
    final books = <Workbook>[];
    final names = <String, Subject>{};
    for (final r in _serverBooks) {
      if (r.locked && !billing.allowsAll([for (final s in r.subjects) s.id])) continue;
      for (final b in r.outline) {
        if (here.contains(b.id)) continue;
        for (final w in b.workbooks) {
          if (_contentBank.workbook(w.id) != null || from.containsKey(w.id)) continue;
          from[w.id] = r;
          // 책으로 묶이지 않은 문제집도 받기 전에는 한 권짜리 책으로 보인다
          books.add(w.book.isEmpty ? w.copyWith(book: w.id, bookTitle: w.title) : w);
        }
        for (final c in b.courses) {
          if (_contentBank.subject(c.id) == null) names.putIfAbsent(c.id, () => c);
        }
      }
    }
    _waitingFrom = from;
    waitingWorkbooks = books;
    _contentBank = _contentBank.withPacks(names.values.toList());
  }

  bool isWaitingWorkbook(String id) => _waitingFrom.containsKey(id);
  ServerBook? serverBookOf(String workbookId) => _waitingFrom[workbookId];

  /// 권한이 바뀌었다. [lock]: 열리거나 잠긴 교재가 달라졌다 → 교재를 다시 짜고, 새로 열린 교재를 받는다.
  void _billingChanged(bool lock) {
    if (lock) {
      _composeContent();
      _rebuildBank();
      _refreshDailyIfUntouched();
      if (!bookSyncing) syncBooksSoon();
    }
    _changed(save: false);
  }

  /// 잠긴 교재의 문제인지 (기록은 남아 있지만 지금은 열 수 없다).
  bool isLockedProblem(String id) => billing.hasLocks && bank.byId(id) == null;

  /// 내 교재에 담아 둔 것 가운데 지금 잠긴 교재.
  List<LockedBook> get myLockedBooks => [
        for (final g in groupBooks([
          for (final b in billing.lockedBooks)
            if (b.workbook != null && hasWorkbook(b.workbook!.id)) b.workbook!
        ]))
          LockedBook(workbook: g.first, title: g.title, subjectId: g.course, subjectName: bank.subject(g.course)?.name ?? '')
      ];

  /// Adds a `.pulinote` 교재 file (one book or a collection); a student also gets the book on the shelf.
  /// (서버에서 받은 과목 책은 목록에만 올리고 학생이 고르게 둔다 — [BookShelf.shelvesOnArrival])
  /// Throws [FormatException].
  Future<List<BookBundle>> importBooks(List<int> bytes, {String sha = ''}) {
    // 기기의 교재 목록 파일을 함께 고치지 않게 한 번에 하나씩
    final next = _importChain.then((_) => _importBooks(bytes, sha));
    _importChain = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> _importChain = Future.value();

  Future<List<BookBundle>> _importBooks(List<int> bytes, String sha) async {
    final imports = ContentImport(storage);
    final added = await imports.add(bytes, sha: sha);
    importedBooks = await imports.list();
    final ids = {for (final b in added) b.id};
    _books = [..._books.where((b) => !ids.contains(b.id)), ...added]; // 받은 것만 바꾼다. 매번 모두 다시 읽으면 교재가 많을 때 멈춘다
    final awaited = added.expand((b) => b.workbooks).any((w) => isWaitingWorkbook(w.id) && hasWorkbook(w.id));
    _composeContent();
    _rebuildBank();
    if (awaited) _refreshDailyIfUntouched(); // 받기 전에 담아 둔 책이 왔다
    if (!isTeacher) {
      for (final w in added.expand((b) => b.workbooks)) {
        if (!hasWorkbook(w.id) && shelvesOnArrival(w, fromServer: sha.isNotEmpty)) addWorkbook(w.id);
      }
    }
    _changed();
    return added;
  }

  Future<BookBundle> importBook(List<int> bytes) async => (await importBooks(bytes)).first;

  // ── 교재 받기 (server/books.js) ──
  //
  // 앱은 교재를 올리지 않는다. 교재는 서버의 교재 창고(웹 /books/)에 올리고,
  // 앱은 거기 있는 것을 받기만 한다. 선생님 태블릿도 똑같이 받기만 한다.
  bool bookSyncing = false;

  /// 마지막 교재 받기 결과 (설정 화면에 보여 준다).
  String bookSyncMessage = '';

  Future<String> _bookChain = Future.value('');

  /// 서버에 있는 교재 중 이 기기에 없거나 바뀐 것을 받는다.
  /// 로그인한 뒤·앱을 켤 때 저절로 돈다. 실패해도 앱은 그냥 쓰던 대로 쓴다.
  /// 여러 번 불러도 하나씩 차례로 돌고, 부른 쪽은 자기 차례의 결과를 받는다.
  Future<String> syncBooks() {
    if (account == null) return Future.value('');
    final next = _bookChain.then((_) => _runBookSync());
    _bookChain = next.catchError((Object _) => '');
    return next;
  }

  Future<String> _runBookSync() async {
    final a = account;
    if (a == null) return '';
    bookSyncing = true;
    bookSyncMessage = '교재를 받는 중…';
    _changed(save: false);
    var msg = '';
    final net = _bookNet = HttpClient()..connectionTimeout = const Duration(seconds: 6); // 책마다 새로 연결하지 않는다
    try {
      final list = AccountApi.of(a).books()..ignore(); // 권한과 목록을 함께 묻는다
      await billing.refresh(close: true);
      final books = await list;
      if (account?.userId == a.userId) {
        await billing.noteServerBooks(books, {for (final b in importedBooks) b.id});
        // 파일이 오기 전에 이름부터 모두 보여 준다
        showServerBooks(books);
        final have = {for (final b in importedBooks) b.id: b.sha};
        _booksGot = 0;
        await bookDownloads.run([
          for (final r in books)
            // 이용권이 없는 교재는 받지 않는다 (서버도 402 로 막는다).
            // 다 있고 서버 파일도 그대로면 건너뛴다 (교재를 다시 올리면 지문이 바뀌어 다시 받는다)
            if (!r.locked &&
                _wants(r) &&
                !(r.bookIds.isNotEmpty &&
                    r.bookIds.every((id) => have.containsKey(id) && (r.sha.isEmpty || have[id] == r.sha))))
              r
        ]);
        if (_booksGot > 0) msg = '교재 $_booksGot권을 받았어요';
      }
    } on ApiError catch (e) {
      msg = e.message;
      debugPrint('book sync: ${e.message}');
    } catch (e) {
      msg = '교재를 받지 못했어요';
      debugPrint('book sync: $e');
    }
    net.close(force: true);
    bookSyncing = false;
    bookSyncMessage = msg;
    _changed(save: false);
    return msg;
  }

  /// 서버 목록을 받았다: 아직 없는 교재도 이름으로 보인다.
  @visibleForTesting
  void showServerBooks(List<ServerBook> books) {
    _serverBooks = books;
    _composeContent();
    _rebuildBank();
    _changed(save: false);
  }

  HttpClient? _bookNet;
  int _booksGot = 0;

  late final BookDownloads bookDownloads = BookDownloads(
    fetch: (r, onBytes) {
      final a = account;
      if (a == null) throw const ApiError('로그아웃했어요', 401);
      return AccountApi.of(a).bookBytes(r.id, client: _bookNet, onBytes: onBytes);
    },
    store: (r, file) async => _booksGot += (await importBooks(file, sha: r.sha)).length,
    urgency: _bookUrgency,
  );

  /// 이 학생에게 보일 책만 받는다: 다른 학교 판은 받지 않는다. 속을 모르는 책(옛 서버)은 받는다.
  bool _wants(ServerBook r) =>
      r.outline.isEmpty || r.outline.any((b) => b.workbooks.isEmpty || b.workbooks.any(canSee));

  /// 받는 차례: 담아 둔 책, 내 과정의 내 학교 판, 일반판, 다른 과정, 이미 있는 책의 고친 판.
  int _bookUrgency(ServerBook r) {
    final ws = [for (final w in waitingWorkbooks) if (_waitingFrom[w.id] == r) w];
    if (ws.isEmpty) return 2000;
    if (_hurried.contains(r.id)) return -1;
    if (ws.any((w) => hasWorkbook(w.id))) return 0;
    final mine = ws.any((w) => gradesOverlap(bank.subject(w.course)?.grades ?? const [], learner.grades));
    return (mine ? 1 : 1000) + schoolRank({for (final w in ws) ...w.schools}, learner.grades);
  }

  /// 학생이 기다리고 있는 책들.
  final Set<String> _hurried = {};

  /// 학생이 연 책을 먼저 받는다. 받기가 멈춰 있으면 다시 시작한다.
  void hurryBook(BookGroup g) {
    for (final id in {for (final w in g.workbooks) if (_waitingFrom[w.id] case final r?) r.id}) {
      _hurried.add(id);
      bookDownloads.hurry(id);
    }
    if (!bookSyncing) unawaited(syncBooks());
  }

  /// 로그인 직후·앱 시작 때 (결과를 기다리지 않는다).
  void syncBooksSoon() {
    if (!autoSyncBooks || account == null) return;
    unawaited(syncBooks());
  }

  /// 이 교재가 들어 있는 교재 파일의 id (교재 파일로 넣은 것이 아니면 null).
  String? bookIdOfWorkbook(String workbookId) {
    for (final b in _books) {
      if (b.workbooks.any((w) => w.id == workbookId)) return b.id;
    }
    return null;
  }

  /// 답안표 고치기 — 기기에 저장한 교재의 정답을 바꾸고, 선생님이면 서버에도 다시 올린다.
  Future<int> updateAnswers(String bookId, Map<String, String> answers) async {
    final imports = ContentImport(storage);
    final n = await imports.setAnswers(bookId, answers);
    if (n == 0) return 0;
    _books = await imports.loadAll();
    _composeContent();
    _rebuildBank();
    _changed();
    // 선생님이 고친 정답은 그 교재만 서버에 다시 올린다 (학생 기기에서 지문이 달라져 다시 받아진다)
    if (isTeacher) unawaited(_pushAnswers(bookId));
    return n;
  }

  /// 답안표에서 고친 정답을 그 교재 하나만 서버에 다시 올린다.
  /// 서버 창고에 없던 교재는 올리지 않는다 — 교재를 올리는 곳은 웹 교재 창고다.
  Future<void> _pushAnswers(String bookId) async {
    final a = account;
    if (a == null || !isTeacher) return;
    try {
      final api = AccountApi.of(a);
      final on = (await api.books()).where((r) => r.mine && r.bookIds.contains(bookId));
      if (on.isEmpty) return;
      final imports = ContentImport(storage);
      final file = await imports.fileFor([bookId]);
      if (file == null) return;
      final up = await api.uploadBook(file);
      await imports.markSha([bookId], up.sha);
      importedBooks = await imports.list();
      bookSyncMessage = '고친 정답을 서버에 올렸어요';
      _changed(save: false);
    } catch (e) {
      debugPrint('answer push: $e');
    }
  }

  Future<void> removeImportedBook(String id) async {
    final imports = ContentImport(storage);
    final gone = _books.where((b) => b.id == id).expand((b) => b.workbooks).map((w) => w.id).toSet();
    await imports.remove(id);
    importedBooks = await imports.list();
    _books = await imports.loadAll();
    _composeContent();
    _rebuildBank();
    for (final w in gone) {
      if (hasWorkbook(w)) removeWorkbook(w);
    }
    _changed();
  }

  void _rebuildBank() {
    bank = customProblems.isEmpty ? _contentBank : _contentBank.withExtra(customProblems);
  }

  /// Called when the app comes back to the foreground.
  void onResumed() {
    billing.onResumed();
    _live?.reconnect();
    // 다른 기기에서 공부한 시간을 받은 뒤에 알린다
    syncRecords().whenComplete(reportStudy);
    if (account != null) {
      refreshMe();
      syncBooksSoon(); // 선생님이 새 교재를 올렸을 수 있다
      notes.start(); // 다른 기기에서 쓴 필기
    }
  }

  void _configureLive() {
    if (!enableLive) return;
    final l = _live ??= LiveSync();
    l.configure(enabled: settings.liveEnabled, url: serverAddress, token: account?.token ?? '');
  }

  void _changed({bool save = true}) {
    _revision++;
    _statsCache = null;
    if (save) _scheduleSave();
    notifyListeners();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), saveNow);
  }

  Future<void> saveNow() async {
    _saveTimer?.cancel();
    final data = jsonEncode({
      'v': 1,
      'settings': settings.toJson(),
      'ink': ink.toJson(),
      'attempts': [for (final a in attempts) a.toJson()],
      'states': [for (final s in states.values) s.toJson()],
      'custom': [for (final p in customProblems) p.toJson()],
      'learner': learner.toJson(),
      if (_daily != null) 'daily': _daily!.toJson(),
      'sessions': [for (final x in sessions) x.toJson()],
      'studyStart': studyStartedAt,
      'clock': studyClock.toJson(),
      'todos': [for (final x in todos) x.toJson()],
      'scores': [for (final x in scores) x.toJson()],
      if (readConcepts.isNotEmpty) 'readConcepts': readConcepts.toList(),
      if (reviewConcepts.isNotEmpty) 'reviewConcepts': reviewConcepts.toList(),
      'rec': recordSync.toJson(),
    });
    await storage.write(_pp('state.json'), data);
  }

  Future<void> _saveProfiles() => storage.write(
        'profiles.json',
        jsonEncode({
          'current': profile.id,
          'list': [for (final p in profiles) p.toJson()],
          'offline': offlineMode,
          'server': lastServer,
        }),
      );

  // ------------------------------------------------------------ profiles
  Future<void> switchProfile(String id) async {
    if (id == profile.id) return;
    await saveNow();
    profile = profiles.firstWhere((p) => p.id == id, orElse: () => profile);
    await _saveProfiles();
    await _loadProfileData();
    notifyListeners();
  }

  Future<void> addProfile(String name) async {
    const colors = [0xFF2F6BFF, 0xFFFF6B4A, 0xFF169C6B, 0xFF8B5CF6, 0xFFE8A317, 0xFF0EA5E9, 0xFFEC4899];
    final p = Profile(
      id: _newId(),
      name: name.trim().isEmpty ? '학생 ${profiles.length + 1}' : name.trim(),
      color: colors[profiles.length % colors.length],
      createdAt: _now,
    );
    profiles = [...profiles, p];
    await switchProfile(p.id);
    await _saveProfiles();
  }

  Future<void> renameProfile(String name) async {
    if (name.trim().isEmpty) return;
    profile.name = name.trim();
    await _saveProfiles();
    _configureLive();
    notifyListeners();
  }

  Future<void> deleteProfile(String id) async {
    if (profiles.length <= 1) return;
    profiles = profiles.where((p) => p.id != id).toList();
    _noteBoxes.remove(id)?.close(wipe: true);
    await storage.deleteDir('profiles/$id');
    if (profile.id == id) {
      profile = profiles.first;
      await _loadProfileData();
    }
    await _saveProfiles();
    notifyListeners();
  }

  // ------------------------------------------------------------ settings
  void updateSettings(void Function(AppSettings s) fn) {
    fn(settings);
    _configureLive();
    _changed();
  }

  void updateInk(void Function(InkSettings s) fn) {
    fn(ink);
    _changed();
  }

  // ------------------------------------------------------------ problems
  Problem? problem(String id) => bank.byId(id);

  /// Records of variants and authored twins count for their original problem.
  String baseIdOf(Problem p) => p.familyId;

  ProblemState stateOf(String baseId) => states[baseId] ?? ProblemState(baseId);

  bool isSolved(String baseId) => (states[baseId]?.attempts ?? 0) > 0;

  /// 마지막으로 풀었을 때 맞혔나. 안 푼 문제는 null.
  bool? lastResult(String baseId) => isSolved(baseId) ? states[baseId]!.lastCorrect : null;

  bool _attempted(String problemId) => attempts.any((a) => a.problemId == problemId);

  /// Is there any variant (authored twin or template) for this problem's family?
  bool hasVariant(Problem p) {
    final b = problem(p.familyId) ?? p;
    return b.hasTemplate || bank.twinsOf(b.id).isNotEmpty;
  }

  /// A variant of [base]'s family: an authored twin not tried yet, else a template variant,
  /// else any twin, else the original itself.
  Problem makeVariant(Problem base) {
    final b = problem(base.familyId) ?? base;
    final twins = bank.twinsOf(b.id).where((t) => t.id != base.id).toList()..shuffle(_rand);
    final fresh = twins.where((t) => !_attempted(t.id)).toList();
    if (fresh.isNotEmpty) return fresh.first;
    if (!b.hasTemplate) return twins.isNotEmpty ? twins.first : b;
    for (var i = 0; i < 6; i++) {
      try {
        return generateVariant(b, _rand.nextInt(1 << 30));
      } catch (_) {}
    }
    return b;
  }

  List<Problem> variantsFor(Problem base, int n) => [for (var i = 0; i < n; i++) makeVariant(base)];

  List<Problem> problemsWhere({String? subjectId, String? unit, bool onlyUnsolved = false, int? difficulty}) {
    final out = <Problem>[];
    for (final s in bank.subjects) {
      if (subjectId != null && s.id != subjectId) continue;
      for (final p in s.problems) {
        if (unit != null && p.unit != unit) continue;
        if (onlyUnsolved && isSolved(p.id)) continue;
        if (difficulty != null && p.difficulty != difficulty) continue;
        out.add(p);
      }
    }
    return out;
  }

  // ------------------------------------------------------------ recording
  Future<Attempt> record(
    Problem p, {
    required String answer,
    required String expected,
    required bool correct,
    required int timeMs,
    required String mode,
    InkDocument? inkDoc,
  }) async {
    final id = _newId();
    final baseId = baseIdOf(p);
    final hasInk = inkDoc != null && !inkDoc.isEmpty;
    final a = Attempt(
      id: id,
      problemId: p.id,
      baseId: baseId,
      subjectId: p.subjectId,
      unit: p.unit,
      topic: p.topic,
      answer: answer,
      expected: expected,
      correct: correct,
      timeMs: timeMs,
      at: _now,
      mode: mode,
      hasInk: hasInk,
      tracked: true,
    );
    attempts = [...attempts, a];
    if (_shared) recordSync.unsent.add(id);
    final st = states[baseId] ?? ProblemState(baseId);
    st.apply(a);
    states[baseId] = st;
    final d = _daily;
    if (d != null && d.day == dayKey(DateTime.now()) && d.problemIds.contains(p.id)) d.done.add(p.id);
    if (hasInk) {
      await notes.put('ink/$id.json', inkDoc);
    }
    _changed();
    reportStudy(now: false);
    _scheduleRecordsSync();
    final l = _live;
    if (l != null) {
      l.sendAnswer(problemId: p.id, answer: answer, correct: correct, timeMs: timeMs);
      l.sendStats(
        total: totalSolved,
        correct: totalCorrect,
        streak: streak,
        todayCount: todayCount,
        weakTopics: weakTopics.map((e) => e.name).toList(),
      );
    }
    return a;
  }

  // ── 필기 (lib/services/note_sync.dart) ──
  final Map<String, NoteSync> _noteBoxes = {}; // 프로필마다 하나 — 계정을 바꿔도 섞이지 않는다

  /// 지금 프로필의 필기 (기기에 저장하고, 로그인했으면 다른 기기와 맞춘다).
  NoteSync get notes {
    final p = profile;
    return _noteBoxes[p.id] ??= NoteSync(
      storage: storage,
      dir: 'profiles/${p.id}',
      account: () => profile.id == p.id ? p.account : null,
      tracked: () => p.isAccountProfile || p.account != null,
      auto: autoSyncBooks,
      api: noteApi,
      onListed: _markServerInk,
      onUnauthorized: refreshMe,
    );
  }

  /// 새 기기에서 되살린 기록에는 필기가 있는지가 안 적혀 있다 — 서버에 필기가 있는 풀이를 표시한다.
  void _markServerInk() {
    bool there(Attempt a) => !a.hasInk && notes.onServer('a/${a.id}');
    if (!attempts.any(there)) return;
    attempts = [for (final a in attempts) there(a) ? Attempt.fromJson({...a.toJson(), 'ink': true}) : a];
    _changed();
  }

  Future<InkDocument?> loadAttemptInk(String attemptId) => notes.readOrFetch('ink/$attemptId.json');

  String _draftKey(String problemId) => 'drafts/${problemId.replaceAll(RegExp(r'[^A-Za-z0-9_\-~]'), '_')}.json';

  // 연 종이는 열어 둔다 — 문제를 오가도 파일을 다시 읽지 않는다
  final Map<String, NoteSession> _drafts = {};

  void _closeDrafts() {
    for (final s in _drafts.values) {
      s.close();
    }
    _drafts.clear();
  }

  Future<NoteSession> _draft(String key) async {
    final box = notes;
    final s = await box.open(key);
    if (_drafts[key] case final had?) {
      s.close();
      return had;
    }
    return identical(box, notes) ? _drafts[key] = s : s;
  }

  Future<InkDocument?> loadDraft(String problemId) async {
    final key = _draftKey(problemId);
    final had = _drafts[key];
    if (had != null) notes.refresh(key);
    final doc = (had ?? await _draft(key)).load();
    return doc.isEmpty ? null : doc;
  }

  Future<void> saveDraft(String problemId, InkDocument doc) async {
    final key = _draftKey(problemId);
    final had = _drafts[key];
    if (had != null) return had.save(doc);
    final s = await _draft(key);
    s.seenNothing(); // 읽어 보지 않은 필기를 지우지 않는다
    return s.save(doc);
  }

  Future<void> deleteDraft(String problemId) async {
    final key = _draftKey(problemId);
    return (_drafts[key] ?? await _draft(key)).save(InkDocument());
  }

  /// 열어 둔 종이의 배치 번호 ([InkDocument.sheet]). 다른 기기에서 막 받은 것도 들어 있다.
  int? draftSheet(String problemId) => _drafts[_draftKey(problemId)]?.sheet;

  /// 풀이 화면이 연 종이에 다른 기기의 필기가 오면 알린다 ([NoteSession.beforeRemote], [NoteSession.onRemote]).
  void watchDraft(String problemId,
      {void Function()? before, bool Function(List<InkStroke> put, Set<String> drop, double pageHeight)? onRemote}) {
    _drafts[_draftKey(problemId)]
      ?..beforeRemote = before
      ..onRemote = onRemote;
  }

  /// Replace all records with [list] (oldest first) and rebuild per-problem state.
  /// 손으로 정한 상태 · 북마크 · 메모는 남는다. Used for demos/screenshots and data import.
  void seedAttempts(List<Attempt> list) {
    attempts = List<Attempt>.of(list)..sort((a, b) => a.at.compareTo(b.at));
    states = ProblemState.rebuild(attempts, states);
    recordSync.unsent.clear();
    if (_shared) recordSync.unsent.addAll(attempts.map((a) => a.id));
    _changed();
  }

  /// 읽은 개념 페이지 id (교재 목차에 ✓ 로 보인다).
  Set<String> readConcepts = <String>{};

  bool isConceptRead(String id) => readConcepts.contains(id);

  void setConceptRead(String id, bool read) {
    if (read ? !readConcepts.add(id) : !readConcepts.remove(id)) return;
    _changed();
  }

  /// "다시 볼래" 로 표시한 개념 (개념책 목차에 책갈피로 보인다).
  Set<String> reviewConcepts = <String>{};

  bool isConceptReview(String id) => reviewConcepts.contains(id);

  void setConceptReview(String id, bool on) {
    if (on ? !reviewConcepts.add(id) : !reviewConcepts.remove(id)) return;
    if (on) readConcepts.remove(id);
    _changed();
  }

  /// 개념책 원본 PDF 한 쪽에 한 필기 (쪽마다 하나).
  String conceptPageNotePath(String conceptId, int page) => conceptNotePath('$conceptId@p$page');

  /// 개념 페이지에 한 필기가 들어 있는 파일 (개념마다 하나).
  String conceptNotePath(String conceptId) => 'concept_notes/${Uri.encodeComponent(conceptId)}.json';

  Future<String?> readProfileFile(String name) => storage.read(_pp(name));
  Future<void> writeProfileFile(String name, String data) => storage.write(_pp(name), data);

  // ------------------------------------------------------------ wrong note
  List<ProblemState> get wrongNote {
    final now = _now;
    final l = states.values.where((s) => s.inWrongNote && !isLockedProblem(s.baseId)).toList();
    l.sort((a, b) {
      final ad = a.isDue(now) ? 0 : 1, bd = b.isDue(now) ? 0 : 1;
      if (ad != bd) return ad - bd;
      return b.lastAt.compareTo(a.lastAt);
    });
    return l;
  }

  List<ProblemState> get resolvedWrong =>
      states.values.where((s) => !s.inWrongNote && s.resolvedAt != null && !isLockedProblem(s.baseId)).toList()
        ..sort((a, b) => (b.resolvedAt ?? 0).compareTo(a.resolvedAt ?? 0));

  int get dueCount {
    final now = _now;
    return states.values.where((s) => s.isDue(now) && !isLockedProblem(s.baseId)).length;
  }

  void markResolved(String baseId) {
    final s = states[baseId];
    if (s == null) return;
    final now = _now;
    s.setMark(ReviewMark(open: false, since: now, at: now));
    _marked(baseId);
  }

  void addToWrongNote(String baseId) {
    final s = states[baseId] ?? ProblemState(baseId);
    final now = _now;
    s.setMark(ReviewMark(open: true, since: now, at: now, next: now));
    states[baseId] = s;
    _marked(baseId);
  }

  /// 오답노트 상태 · 북마크 · 메모를 손으로 바꿨다.
  void _marked(String baseId) {
    if (_shared) recordSync.unsentMarks.add(baseId);
    _changed();
    _scheduleRecordsSync();
  }

  void toggleBookmark(String baseId) {
    final s = states[baseId] ?? ProblemState(baseId);
    s
      ..bookmarked = !s.bookmarked
      ..bookmarkedAt = _now;
    states[baseId] = s;
    _marked(baseId);
  }

  void setNote(String baseId, String note) {
    final s = states[baseId] ?? ProblemState(baseId);
    s
      ..note = note
      ..noteAt = _now;
    states[baseId] = s;
    _marked(baseId);
  }

  List<ProblemState> get bookmarks => states.values.where((s) => s.bookmarked && !isLockedProblem(s.baseId)).toList();

  /// 잠긴 교재에 남아 있는 오답·북마크 수.
  int get lockedNoteCount =>
      states.values.where((s) => (s.inWrongNote || s.bookmarked) && isLockedProblem(s.baseId)).length;

  // ------------------------------------------------------------ custom problems
  void saveCustom(Problem p) {
    final i = customProblems.indexWhere((e) => e.id == p.id);
    if (i >= 0) {
      customProblems[i] = p;
    } else {
      customProblems = [...customProblems, p];
    }
    _rebuildBank();
    _changed();
  }

  void deleteCustom(String id) {
    customProblems = customProblems.where((p) => p.id != id).toList();
    _rebuildBank();
    _changed();
  }

  String newCustomId() => 'my-${_newId()}';


  // ------------------------------------------------------------ learner: courses & workbooks
  bool get needsOnboarding => !learner.onboarded;

  /// Courses meant for [grade] (내 문제 excluded).
  List<Subject> coursesForGrade(String grade) => coursesForGrades([grade]);

  /// 여러 학년·과정을 함께 고른 경우: 하나라도 겹치는 과목이 보인다.
  List<Subject> coursesForGrades(List<String> grades) => [
        for (final s in bank.subjects)
          if (s.id != ProblemBank.customSubjectId && gradesOverlap(s.grades, grades)) s
      ];

  /// 내 교재: the workbooks the student put on the shelf (in the order they were added).
  /// Problems come only from these books (plus 오답 변형 of problems the student got wrong).
  List<Workbook> get myWorkbooks => [
        for (final id in learner.workbooks)
          if (bank.workbook(id) case final w?) w
      ];

  bool hasWorkbook(String id) => learner.workbooks.contains(id);

  /// Courses of 내 교재 (a series book may span several courses).
  List<Subject> get myCourses {
    final ids = <String>{for (final w in myWorkbooks) ...bank.coursesOf(w)};
    return [
      for (final s in bank.subjects)
        if (ids.contains(s.id)) s
    ];
  }

  Set<String> get myCourseIds => {for (final s in myCourses) s.id};

  /// Every problem in 내 교재, book by book in book order (no duplicates).
  List<Problem> get myProblems {
    final seen = <String>{};
    return [
      for (final w in myWorkbooks)
        for (final p in bank.problemsOf(w))
          if (seen.add(p.id)) p
    ];
  }

  Set<String> get _myProblemIds => {for (final p in myProblems) p.id};

  /// Put a book on the shelf (내 교재에 담기).
  void addWorkbook(String id) {
    if (learner.workbooks.contains(id) || (bank.workbook(id) == null && !isWaitingWorkbook(id))) return;
    learner.workbooks = [...learner.workbooks, id];
    _refreshDailyIfUntouched();
    _changed();
    _scheduleRecordsSync();
  }

  void removeWorkbook(String id) {
    if (!learner.workbooks.contains(id)) return;
    learner.workbooks = learner.workbooks.where((w) => w != id).toList();
    _refreshDailyIfUntouched();
    _changed();
    _scheduleRecordsSync();
  }

  /// A new shelf changes today's set unless the student already started it.
  void _refreshDailyIfUntouched() {
    final d = _daily;
    if (d == null || d.done.isEmpty) _daily = null;
  }

  /// Books in the catalog for a course (a series counts for every course it covers).
  List<Workbook> workbooksForCourse(String courseId) =>
      bank.workbooks.where((w) => bank.coursesOf(w).contains(courseId)).toList();

  /// (solved, total) for a workbook.
  (int, int) workbookProgress(Workbook w) {
    var n = 0;
    for (final id in w.problemIds) {
      if (isSolved(id)) n++;
    }
    return (n, w.problemIds.length);
  }

  void completeOnboarding({
    required String name,
    required String grade,
    List<String>? grades,
    String goal = '',
    List<String>? goals,
    required List<String> courses,
    required List<String> workbooks,
  }) {
    if (name.trim().isNotEmpty && name.trim() != profile.name) {
      profile.name = name.trim();
      _saveProfiles();
    }
    learner.setGrades(grades != null && grades.isNotEmpty ? grades : [grade]);
    final picked = goals != null && goals.isNotEmpty ? goals : parseGoals(goal);
    if (picked.isNotEmpty) {
      learner.setGoals(picked);
    } else if (!learner.onboarded || learner.goal.isEmpty) {
      // 목표를 고르지 않았으면 고른 과정의 첫 목표
      learner.setGoals(goalLabels(learner.grades).take(1).toList());
    }
    learner
      ..courses = courses
      ..workbooks = [for (final w in workbooks) if (bank.workbook(w) != null || isWaitingWorkbook(w) || billing.isLockedWorkbook(w)) w]
      ..onboarded = true;
    if (learner.examDate == 0) {
      // 고른 목표 중 처음으로 시험이 있는 것을 D-day 카드에 올린다. 날짜는 수능만 미리 채운다 (나머지는 직접 정함).
      GoalOption? first;
      for (final g in learner.goals) {
        final o = goalOption(g);
        if (o != null && o.exam.isNotEmpty) {
          first = o;
          break;
        }
      }
      if (first != null) {
        learner.examName = first.exam;
        if (first.suneung) learner.examDate = defaultSuneungDate(DateTime.now()).millisecondsSinceEpoch;
      } else {
        learner.examName = '시험';
      }
    }
    _daily = null; // rebuild today's set for the new books
    _configureLive();
    _changed();
    _scheduleRecordsSync();
    if (arriving.isNotEmpty) syncBooksSoon(); // 학교를 바꿨으면 그 학교 판을 받는다
  }

  void updateLearner(void Function(Learner l) fn) {
    fn(learner);
    _changed();
    _scheduleRecordsSync();
  }

  // ------------------------------------------------------------ D-day
  int get dDay {
    if (learner.examDate == 0) return 0;
    final t = DateTime.fromMillisecondsSinceEpoch(learner.examDate);
    final n = DateTime.now();
    return DateTime(t.year, t.month, t.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  }

  // ------------------------------------------------------------ 매일 오답 변형 세트
  DailySet get dailySet {
    final key = dayKey(DateTime.now());
    final d = _daily;
    if (d != null && d.day == key) return d;
    final fresh = _buildDaily(key);
    _daily = fresh;
    _scheduleSave();
    return fresh;
  }

  /// Make tomorrow's set now (e.g. after changing courses).
  void rebuildDailySet() {
    _daily = _buildDaily(dayKey(DateTime.now()));
    _changed();
  }

  List<Problem> get dailyProblems => [
        for (final id in dailySet.problemIds)
          if (problem(id) case final p?) p
      ];

  DailySet _buildDaily(String day) {
    final target = math.max(6, settings.dailyGoal);
    final books = myWorkbooks;
    final mineIds = _myProblemIds;
    final ids = <String>[];
    final why = <String, String>{};
    final usedFamilies = <String>{};
    void add(Problem p, String reason) {
      if (ids.contains(p.id)) return;
      ids.add(p.id);
      why[p.id] = reason;
      usedFamilies.add(p.familyId);
    }

    // 1) 최근 오답 → 쌍둥이 / 템플릿 변형 / 같은 유형 다른 문항
    final wrongs = states.values.where((s) => s.inWrongNote).toList()..sort((a, b) => b.lastAt.compareTo(a.lastAt));
    for (final st in wrongs) {
      if (ids.length >= (target * 0.6).ceil()) break;
      final base = problem(st.baseId);
      if (base == null) continue;
      final twins = bank.twinsOf(base.id).where((t) => !_attempted(t.id)).toList()..shuffle(_rand);
      if (twins.isNotEmpty) {
        add(twins.first, 'twin');
      } else if (base.hasTemplate) {
        add(makeVariant(base), 'variant');
      } else {
        final similar = bank.all
            .where((p) =>
                mineIds.contains(p.id) &&
                p.subjectId == base.subjectId &&
                p.topic == base.topic &&
                p.id != base.id &&
                !usedFamilies.contains(p.id) &&
                !isSolved(p.id))
            .toList();
        if (similar.isNotEmpty) {
          add(similar[_rand.nextInt(similar.length)], 'similar');
        } else {
          add(base, 'review');
        }
      }
    }
    // 2) 복습할 날이 된 오답
    final now = _now;
    for (final st in wrongs.where((s) => s.isDue(now))) {
      if (ids.length >= (target * 0.75).ceil()) break;
      if (usedFamilies.contains(st.baseId)) continue;
      final base = problem(st.baseId);
      if (base != null) add(base, 'review');
    }
    // 3) 약점 유형 — 내 교재에서 아직 안 푼 같은 유형
    for (final weak in weakTopics) {
      if (ids.length >= (target * 0.9).ceil()) break;
      final cands = [
        for (final p in myProblems)
          if (p.subjectId == weak.subjectId && p.topic == weak.name && !isSolved(p.id) && !usedFamilies.contains(p.id)) p
      ];
      if (cands.isNotEmpty) add(cands[_rand.nextInt(cands.length)], 'weak');
    }
    // 4) 오늘의 진도 — 내 교재마다 안 푼 문제를 책 순서대로 (책을 번갈아)
    final queues = [
      for (final w in books)
        [
          for (final p in bank.problemsOf(w))
            if (!isSolved(p.id) && !usedFamilies.contains(p.id) && p.passageId == null) p
        ]
    ].where((q) => q.isNotEmpty).toList();
    var i = 0;
    while (ids.length < target && queues.any((q) => q.isNotEmpty)) {
      final q = queues[i % queues.length];
      if (q.isNotEmpty) add(q.removeAt(0), 'new');
      i++;
    }
    return DailySet(day: day, problemIds: ids, reasons: why);
  }

  /// 오늘의 세트에서 이 문제가 들어간 이유.
  String dailyReason(String problemId) => dailySet.reasons[problemId] ?? '';

  // ------------------------------------------------------------ 순공 타이머
  bool get studying => studyStartedAt != null;

  void startStudy() {
    if (studyStartedAt != null) return;
    studyStartedAt = _now;
    _changed();
  }

  void stopStudy() {
    final s = studyStartedAt;
    if (s == null) return;
    final ms = _now - s;
    if (ms >= 30 * 1000) sessions = [...sessions, StudySession(s, ms)];
    studyStartedAt = null;
    _changed();
    reportStudy();
    _scheduleRecordsSync();
  }

  /// 저절로 재던 한 구간이 끝났다. 화면을 그리는 중일 수 있어 한 박자 뒤에 알린다.
  void _studyClosed() => scheduleMicrotask(() {
        unawaited(saveNow());
        _changed(save: false);
        reportStudy(now: false);
        _scheduleRecordsSync();
      });

  /// 그날 순공 타이머가 돈 시간.
  int studyMsOn(String day) => studyClock.timerMs(day, sessions, studyStartedAt);

  int get todayStudyMs => studyMsOn(dayKey(DateTime.now()));

  /// 그날 문제를 푼 시간 = 하루 공부시간. 읽은 시간과 타이머는 넣지 않는다.
  int appStudyMsOn(String day) => studyClock.appMs(day, attempts);

  int totalStudyMsOn(String day) => appStudyMsOn(day);

  // ------------------------------------------------------------ 할 일
  List<TodoItem> get todayTodos {
    final today = dayKey(DateTime.now());
    // unfinished items from earlier days carry over
    return todos.where((t) => t.day == today || (!t.done && t.day.compareTo(today) < 0)).toList();
  }

  void addTodo(String text) {
    if (text.trim().isEmpty) return;
    todos = [...todos, TodoItem(id: _newId(), text: text.trim(), day: dayKey(DateTime.now()))];
    _changed();
  }

  void toggleTodo(String id) {
    for (final t in todos) {
      if (t.id == id) t.done = !t.done;
    }
    _changed();
  }

  void removeTodo(String id) {
    todos = todos.where((t) => t.id != id).toList();
    _changed();
  }

  // ------------------------------------------------------------ 모의고사 성적
  List<ExamScore> get scoresByDate => [...scores]..sort((a, b) => a.date.compareTo(b.date));

  void saveScore(ExamScore s) {
    scores = [for (final x in scores) if (x.id != s.id) x, s];
    _changed();
  }

  void removeScore(String id) {
    scores = scores.where((x) => x.id != id).toList();
    _changed();
  }

  String newId() => _newId();

  // ------------------------------------------------------------ 커뮤니티 · 순위
  /// null when no server address is set.
  CommunityApi? get community {
    final a = account;
    if (a != null && a.server.trim().isNotEmpty) {
      return CommunityApi(a.server, a.communityKey.isNotEmpty ? a.communityKey : profile.id, a.token);
    }
    return settings.serverUrl.trim().isEmpty ? null : CommunityApi(settings.serverUrl, profile.id);
  }

  /// Name shown on posts: the nickname, or the masked real name (오XX).
  String get communityName => learner.nickname.trim().isNotEmpty ? learner.nickname.trim() : maskName(profile.name);

  /// 글·댓글 옆에 보이는 신분 — 가입할 때 고른 과정 ("고3", "한양대생 · N수생"). 선생님은 "선생님".
  String get communityIdentity => isTeacher ? '선생님' : identityLabel(learner.grades);

  /// 오늘 공부시간 = 순공 타이머 + 앱에서 공부한 시간 (겹친 시간은 한 번만).
  int get todayTotalStudyMs => totalStudyMsOn(dayKey(DateTime.now()));

  Timer? _reportTimer;

  /// Send today's study time to the ranking (masked name). Errors are ignored.
  Future<void> reportStudy({bool now = true}) async {
    final api = community;
    if (api == null || !learner.rankingOptIn) return;
    if (!now) {
      _reportTimer?.cancel();
      _reportTimer = Timer(const Duration(seconds: 8), () => reportStudy());
      return;
    }
    try {
      await api.reportStudy(
        name: profile.name,
        grade: learner.grade,
        day: dayKey(DateTime.now()),
        studyMs: todayTotalStudyMs,
        solved: todayCount,
      );
    } catch (e) {
      debugPrint('ranking report: $e');
    }
  }

  // ------------------------------------------------------------ content server
  /// 앱을 켤 때·로그인한 뒤 조용히 받아 온다 (결과를 기다리지 않는다).
  void syncContentSoon() {
    if (!autoSyncBooks || syncing) return;
    unawaited(syncContent());
  }

  Future<SyncResult> syncContent() async {
    if (syncing) return const SyncResult(false, 0, 0, '받는 중이에요');
    syncing = true;
    syncMessage = '문항을 받는 중…';
    notifyListeners();
    final sync = ContentSync(storage);
    final r = await sync.sync(serverAddress);
    if (r.ok) {
      final (packs, wbs) = await sync.loadCached();
      _packs = packs;
      _packWorkbooks = wbs;
      _composeContent();
      _rebuildBank();
    }
    syncing = false;
    syncMessage = r.message;
    _changed(save: false);
    return r;
  }

  // ------------------------------------------------------------ 무한 풀기
  /// Next problem for an endless session (adaptive difficulty).
  Problem? nextEndless(EndlessFeed f) {
    final source = f.workbookId != null
        ? (bank.workbook(f.workbookId!) == null ? const <Problem>[] : bank.problemsOf(bank.workbook(f.workbookId!)!))
        : myProblems;
    final pool = source.where((p) {
      if (f.courseId != null && p.subjectId != f.courseId) return false;
      if (f.unit != null && p.unit != f.unit) return false;
      if (f.topic != null && p.topic != f.topic) return false;
      return !f.seenFamilies.contains(p.familyId);
    }).toList();
    final target = f.level.round().clamp(1, 5);
    Problem? pick(List<Problem> l) {
      if (l.isEmpty) return null;
      l.shuffle(_rand);
      l.sort((a, b) => (a.difficulty - target).abs().compareTo((b.difficulty - target).abs()));
      final best = (l.first.difficulty - target).abs();
      final top = l.where((p) => (p.difficulty - target).abs() == best).toList();
      return top[_rand.nextInt(top.length)];
    }

    var p = pick(pool.where((p) => !isSolved(p.id)).toList()) ?? pick(pool);
    if (p == null) {
      // everything seen in this session: keep going with variants
      final again = source.where((x) {
        if (f.courseId != null && x.subjectId != f.courseId) return false;
        if (f.unit != null && x.unit != f.unit) return false;
        if (f.topic != null && x.topic != f.topic) return false;
        return hasVariant(x);
      }).toList();
      if (again.isEmpty) return null;
      p = makeVariant(again[_rand.nextInt(again.length)]);
    }
    f.seenFamilies.add(p.familyId);
    return p;
  }

  // ------------------------------------------------------------ 계정 (학생 / 선생님)
  Account? get account => profile.account;

  /// 앱이 쓰는 서버 주소. 보통 [kDefaultServer] 이고, 설정에 직접 넣은 주소가 있으면 그것(개발·테스트용).
  String get serverAddress {
    final set = settings.serverUrl.trim();
    if (set.isNotEmpty) return set;
    final last = lastServer.trim();
    return last.isNotEmpty ? last : kDefaultServer;
  }
  bool get signedIn => account != null;
  bool get isTeacher => account?.isTeacher == true;

  /// First screen: sign in, sign up, or use the app without an account.
  bool get needsWelcome => account == null && !offlineMode;

  AccountApi? get api {
    final a = account;
    return a == null ? null : AccountApi.of(a);
  }

  Future<void> login({required String server, required String loginId, required String password}) async {
    final (token, info) = await AccountApi(server).login(loginId.trim(), password);
    await _signIn(server: server, token: token, info: info);
  }

  Future<void> signup({
    required String server,
    required String role,
    required String loginId,
    required String password,
    required String name,
    String grade = '',
    List<String> grades = const <String>[],
    String teacherCode = '',
    String studentCode = '',
    bool learning = false,
    bool agreed = false,
  }) async {
    final (token, info) = await AccountApi(server).signup(
        role: role,
        loginId: loginId.trim(),
        password: password,
        name: name.trim(),
        grade: grade,
        grades: grades,
        teacherCode: teacherCode,
        studentCode: studentCode,
        learningVersion: learning ? LearningConsent.version : 0,
        agreed: agreed ? kLegalVersion : 0);
    await _signIn(server: server, token: token, info: info, fresh: true, grade: grade, grades: grades);
  }

  Future<void> _signIn({
    required String server,
    required String token,
    required MeInfo info,
    bool fresh = false,
    String grade = '',
    List<String> grades = const <String>[],
  }) async {
    final acc = Account(
      server: server.trim(),
      token: token,
      userId: info.userId,
      loginId: info.loginId,
      role: info.role,
      name: info.name,
      grade: info.grade,
      grades: info.grades,
      communityKey: info.communityKey,
      learning: info.learning,
    );
    if (ready) await saveNow();
    final pid = Profile.idForAccount(info.userId);
    var p = profiles.where((x) => x.id == pid).firstOrNull;
    if (p == null) {
      const colors = [0xFF2F6BFF, 0xFFFF6B4A, 0xFF169C6B, 0xFF8B5CF6, 0xFFE8A317, 0xFF0EA5E9, 0xFFEC4899];
      p = Profile(id: pid, name: info.name, color: colors[profiles.length % colors.length], createdAt: _now);
      profiles = [...profiles, p];
    }
    p
      ..account = acc
      ..name = info.name;
    profile = p;
    lastServer = acc.server;
    offlineMode = false;
    await _loadProfileData();
    // the account's server is also where problems, community and live view live
    if (settings.serverUrl.trim().isEmpty) settings.serverUrl = acc.server;
    if (fresh && !acc.isTeacher) {
      final gs = grades.isNotEmpty ? grades : (grade.isNotEmpty ? [grade] : const <String>[]);
      if (gs.isNotEmpty) learner.setGrades(gs);
    }
    me = info;
    await _saveProfiles();
    await saveNow();
    notifyListeners();
    await _afterSignIn(restore: !fresh);
  }

  /// Restore records on a new tablet, then keep syncing.
  Future<void> _afterSignIn({required bool restore}) async {
    final a = account;
    _meTimer?.cancel();
    if (a == null) return;
    _meTimer = Timer.periodic(const Duration(seconds: 90), (_) {
      refreshMe();
      notes.start();
      syncRecords();
      if (autoSyncBooks) unawaited(billing.tick());
      if (arriving.isNotEmpty && !bookSyncing) syncBooksSoon(); // 받다가 끊긴 교재
    });
    notes.start();
    // 서버 교재 창고에 있는 교재를 받아 온다 — 주소를 묻지 않고 저절로
    syncBooksSoon();
    syncContentSoon();
    if (a.isTeacher) return;
    if (restore && attempts.isEmpty) recordSync.restoring = true;
    await syncRecords();
  }

  Future<void> logout() async {
    final a = account;
    if (a == null) return;
    await syncRecords();
    if (notes.waiting > 0) await notes.sync().timeout(const Duration(seconds: 15), onTimeout: () => false);
    try {
      await AccountApi.of(a).logout();
    } catch (_) {}
    await saveNow();
    _meTimer?.cancel();
    _recordsTimer?.cancel();
    profile.account = null;
    await billing.load(null, '');
    me = null;
    offlineMode = false;
    await _saveProfiles();
    notifyListeners();
  }

  /// 계정 삭제: 서버의 자료를 모두 지운 뒤 이 기기에 있는 그 계정의 기록과 필기도 지운다. 못 지웠으면 [ApiError] 이고 아무것도 바뀌지 않는다.
  Future<void> deleteAccount(String password) async {
    final a = account;
    if (a == null) return;
    await accountApi(a).deleteMe(password);
    final gone = profile;
    _meTimer?.cancel();
    _recordsTimer?.cancel();
    _reportTimer?.cancel();
    _saveTimer?.cancel();
    _noteBoxes.remove(gone.id)?.close(wipe: true);
    gone.account = null;
    profiles = profiles.where((p) => p.id != gone.id).toList();
    var next = profiles.where((p) => !p.isAccountProfile && p.account == null).firstOrNull;
    if (next == null) {
      next = Profile(id: _newId(), name: '학생', color: 0xFF2F6BFF, createdAt: _now);
      profiles = [...profiles, next];
    }
    profile = next;
    offlineMode = false;
    await billing.load(null, '');
    await _loadProfileData();
    await _saveProfiles();
    await storage.deleteDir('profiles/${gone.id}');
    _configureLive();
    notifyListeners();
  }

  /// "로그인 없이 쓰기": keep records on this tablet only.
  Future<void> useOffline() async {
    offlineMode = true;
    if (profile.isAccountProfile || profile.account != null) {
      final local = profiles.where((p) => !p.isAccountProfile && p.account == null).firstOrNull;
      if (local != null) {
        profile = local;
      } else {
        final p = Profile(id: _newId(), name: '학생', color: 0xFF2F6BFF, createdAt: _now);
        profiles = [...profiles, p];
        profile = p;
      }
      await _loadProfileData();
    }
    await _saveProfiles();
    notifyListeners();
  }

  /// Back to the welcome screen from the offline mode (to sign in).
  Future<void> showWelcome() async {
    offlineMode = false;
    await _saveProfiles();
    notifyListeners();
  }

  /// "AI 학습에 활용" 을 켰나 (선택 동의). null = 선생님이거나 로그인하지 않았거나 서버가 모른다 → 스위치도 없고 모으지도 않는다.
  bool? get learningOn => isTeacher ? null : account?.learning;

  /// 서버에 먼저 적는다 — 켜고 끈 상태는 계정의 것이다. (설정은 [LearningService.set] 을 쓴다)
  Future<void> setLearning(bool on) async {
    final a = account;
    if (a == null) return;
    await _noteMe(a, await accountApi(a).setLearning(on, LearningConsent.version));
  }

  Future<void> _noteMe(Account a, MeInfo info) async {
    if (!identical(account, a)) return; // 기다리는 사이 다른 계정으로 바꿨다
    me = info;
    if (info.name != a.name || info.learning != a.learning) {
      a.name = info.name;
      a.learning = info.learning;
      profile.name = info.name;
      await _saveProfiles();
    }
    notifyListeners();
  }

  /// Account details changed on the server (name, grade, teachers, counts). 서버의 답을 받았으면 true.
  Future<bool> refreshMe() async {
    final a = account;
    if (a == null) return false;
    try {
      await _noteMe(a, await accountApi(a).me());
      return true;
    } on ApiError catch (e) {
      if (e.unauthorized) {
        // 비밀번호를 바꾸는 등으로 로그인이 끊김 → 다시 로그인
        profile.account = null;
        await billing.load(null, '');
        me = null;
        await _saveProfiles();
        _configureLive();
        notifyListeners();
      }
    } catch (_) {}
    return false;
  }

  Future<PersonRef> joinTeacher(String code) async {
    final t = await api!.joinTeacher(code);
    await refreshMe();
    return t;
  }

  Future<void> leaveTeacher(String teacherId) async {
    await api!.leaveTeacher(teacherId);
    await refreshMe();
  }

  List<PersonRef> get myTeachers => me?.teachers ?? const [];
  int get unreadAnswers => me?.unreadQuestions ?? 0;
  int get openQuestions => me?.openQuestions ?? 0;

  void _scheduleRecordsSync() {
    if (account == null || isTeacher) return;
    _recordsTimer?.cancel();
    _recordsTimer = Timer(const Duration(seconds: 4), syncRecords);
  }

  /// Send new attempts, 학습 설정 and the 오답노트 to the server (teacher view, other tablets).
  /// 다른 기기에서 바뀐 것도 함께 받아 합친다.
  Future<bool> syncRecords() {
    _recordsTimer?.cancel();
    return recordSync.sync(this);
  }

  int get unsyncedCount => recordSync.unsent.length;

  /// 서버와 나누는 프로필인가 (로그인 없이 쓰는 프로필은 보낼 것을 적어 두지 않는다).
  bool get _shared => account != null || profile.isAccountProfile;

  // record_sync.dart 가 부른다
  void recordsSynced(String message) {
    lastRecordsSync = message;
    _scheduleSave();
  }

  void recordsMerged({bool newDevice = false}) {
    if (newDevice) _daily = null;
    _changed();
    _markServerInk();
    reportStudy(now: false);
  }

  void recordsDropped(List<Attempt> gone) {
    _daily = null;
    for (final a in gone) {
      storage.delete(_pp('ink/${a.id}.json'));
    }
  }

  // ------------------------------------------------------------ reset
  Future<void> resetRecords() async {
    attempts = [];
    states = {};
    _daily = null;
    final now = _now;
    recordSync.resetAt(now);
    studyClock.forgetSolving(now);
    await notes.clearSolving();
    await LearningService.of(this).clear();
    _changed();
    _scheduleRecordsSync();
  }

  // ------------------------------------------------------------ stats
  _Stats? _statsCache;
  _Stats get _stats => _statsCache ??= _Stats.compute(attempts, _now);

  int get revision => _revision;
  int get totalSolved => attempts.length;
  int get totalCorrect => _stats.correct;
  double get accuracy => attempts.isEmpty ? 0 : _stats.correct / attempts.length;
  int get streak => _stats.streak;
  int get todayCount => _stats.today.solved;
  int get todayCorrect => _stats.today.correct;
  Map<String, Tally> get daily => _stats.daily;
  Map<String, Tally> get bySubject => _stats.bySubject;
  Map<String, Tally> get byUnit => _stats.byUnit;
  Map<int, Tally> get byDifficulty {
    final m = <int, Tally>{};
    for (final a in attempts) {
      final d = problem(a.problemId)?.difficulty ?? 3;
      final t = m.putIfAbsent(d, Tally.new);
      t.solved++;
      if (a.correct) t.correct++;
      t.timeMs += a.timeMs;
    }
    return m;
  }

  int get avgTimeMs => attempts.isEmpty ? 0 : _stats.totalTime ~/ attempts.length;

  /// 보완이 필요한 유형 (과목마다 따로, 정답률이 낮은 것부터).
  List<StudyStat> get weakTopics => (topicStats.where((s) => s.oftenWrong && s.accuracy < 0.75).toList()
        ..sort((a, b) => a.accuracy.compareTo(b.accuracy)))
      .take(6)
      .toList();

  Tally subjectTally(String subjectId) => _stats.bySubject[subjectId] ?? Tally();

  /// Fraction of a subject's base problems solved at least once.
  double coverage(Subject s) {
    if (s.problems.isEmpty) return 0;
    var n = 0;
    for (final p in s.problems) {
      if (isSolved(p.id)) n++;
    }
    return n / s.problems.length;
  }

  Attempt? get lastAttempt => attempts.isEmpty ? null : attempts.last;

  List<Attempt> attemptsFor(String baseId) => attempts.where((a) => a.baseId == baseId).toList();

  @override
  void dispose() {
    recordSync = RecordSync(); // 오가던 답은 버린다
    _saveTimer?.cancel();
    _reportTimer?.cancel();
    _recordsTimer?.cancel();
    _meTimer?.cancel();
    for (final n in _noteBoxes.values) {
      n.close();
    }
    billing.dispose();
    bookDownloads.dispose();
    _live?.dispose();
    super.dispose();
  }
}

class _Stats {
  int correct = 0;
  int totalTime = 0;
  int streak = 0;
  Tally today = Tally();
  final Map<String, Tally> daily = {};
  final Map<String, Tally> bySubject = {};
  final Map<String, Tally> byUnit = {};

  static _Stats compute(List<Attempt> attempts, int now) {
    final s = _Stats();
    for (final a in attempts) {
      if (a.correct) s.correct++;
      s.totalTime += a.timeMs;
      final dk = dayKey(DateTime.fromMillisecondsSinceEpoch(a.at));
      for (final t in [
        s.daily.putIfAbsent(dk, Tally.new),
        s.bySubject.putIfAbsent(a.subjectId, Tally.new),
        s.byUnit.putIfAbsent('${a.subjectId}|${a.unit}', Tally.new),
      ]) {
        t.solved++;
        if (a.correct) t.correct++;
        t.timeMs += a.timeMs;
      }
    }
    final todayDate = DateTime.fromMillisecondsSinceEpoch(now);
    s.today = s.daily[dayKey(todayDate)] ?? Tally();
    var d = todayDate;
    if (!s.daily.containsKey(dayKey(d))) d = d.subtract(const Duration(days: 1));
    while (s.daily.containsKey(dayKey(d))) {
      s.streak++;
      d = d.subtract(const Duration(days: 1));
    }
    return s;
  }
}

/// Gives widgets access to [AppState].
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) {
    final s = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(s != null, 'AppScope missing');
    return s!.notifier!;
  }

  static AppState read(BuildContext context) {
    final s = context.getInheritedWidgetOfExactType<AppScope>();
    return s!.notifier!;
  }
}

/// State of one 무한 풀기 session: what to draw from and how hard.
class EndlessFeed {
  EndlessFeed({this.courseId, this.unit, this.topic, this.workbookId, this.level = 2.5});

  /// Problems come from 내 교재 (or only this book).
  final String? workbookId;
  final String? courseId;
  final String? unit;
  final String? topic;
  double level;
  final Set<String> seenFamilies = {};

  /// Adapt: right answers push difficulty up, wrong ones down.
  void report(bool correct) {
    level = (level + (correct ? 0.5 : -0.7)).clamp(1.0, 5.0);
  }

  String get title => topic ?? unit ?? '무한 풀기';
}
