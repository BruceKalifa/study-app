/// Learning records: attempts and per-problem state (오답노트 / 복습 일정).
library;

import 'dart:math' as math;

import '../services/account_api.dart' show Account;
import 'theme.dart' show currentServer;

class Attempt {
  final String id;
  final String problemId; // may be a variant id "base~v123"
  final String baseId;
  final String subjectId;
  final String unit;
  final String topic;
  final String answer;
  final String expected;
  final bool correct;
  final int timeMs;
  final int at;
  final String mode; // practice | review | variant | today
  final bool hasInk;

  /// 공부시간을 저절로 재고 [ProblemState.isDue] 복습 규칙을 쓰는 앱에서 풀었다.
  /// 아니면(예전 풀이, 옛 앱을 쓰는 다른 기기) 걸린 시간을 따로 더하고 예전 복습 규칙으로 센다.
  final bool tracked;

  const Attempt({
    required this.id,
    required this.problemId,
    required this.baseId,
    required this.subjectId,
    required this.unit,
    required this.topic,
    required this.answer,
    required this.expected,
    required this.correct,
    required this.timeMs,
    required this.at,
    required this.mode,
    required this.hasInk,
    this.tracked = false,
  });

  bool get isVariant => problemId != baseId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'pid': problemId,
        'base': baseId,
        'sub': subjectId,
        'unit': unit,
        'topic': topic,
        'ans': answer,
        'exp': expected,
        'ok': correct,
        'ms': timeMs,
        'at': at,
        'mode': mode,
        'ink': hasInk,
        if (tracked) 'v': 2,
      };

  static Attempt fromJson(Map<String, dynamic> j) => Attempt(
        id: j['id'] as String,
        problemId: j['pid'] as String,
        baseId: (j['base'] as String?) ?? j['pid'] as String,
        subjectId: (j['sub'] as String?) ?? '',
        unit: (j['unit'] as String?) ?? '',
        topic: (j['topic'] as String?) ?? '',
        answer: (j['ans'] as String?) ?? '',
        expected: (j['exp'] as String?) ?? '',
        correct: j['ok'] == true,
        timeMs: (j['ms'] as num?)?.toInt() ?? 0,
        at: (j['at'] as num?)?.toInt() ?? 0,
        mode: (j['mode'] as String?) ?? 'practice',
        hasInk: j['ink'] == true,
        tracked: j['v'] == 2,
      );
}

/// Review intervals in days for 오답 복습 (stage 0 → 1 day, …).
const List<int> kReviewIntervals = [1, 3, 7, 14];

/// 손으로 정한 오답노트 상태(졸업 · 다시 넣기), 또는 예전 앱이 저장해 둔 상태. 여기서부터 그 뒤의 풀이를 이어 센다.
class ReviewMark {
  const ReviewMark({required this.open, required this.since, required this.at, this.stage = 0, this.next = 0});

  /// 오답노트에 있다.
  final bool open;

  /// 오답노트에 들어온(틀린) 때, 또는 졸업한 때.
  final int since;

  /// 이때까지의 풀이는 이 상태에 이미 들어 있다.
  final int at;
  final int stage;
  final int next;

  /// 두 기기의 상태가 다르면 나중 일이 이긴다 (server/record-sync.js 의 later 와 같다).
  static ReviewMark later(ReviewMark a, ReviewMark b) {
    for (final (x, y) in [
      (a.since, b.since),
      (a.open ? 1 : 0, b.open ? 1 : 0),
      (a.at, b.at),
      (a.stage, b.stage),
    ]) {
      if (x != y) return x > y ? a : b;
    }
    return a;
  }

  List<int> toJson() => [open ? 1 : 0, since, at, stage, next];

  static ReviewMark? fromJson(Object? j) {
    if (j is! List || j.length < 5 || j.any((x) => x is! num)) return null;
    final [o, s, a, g, n] = [for (final x in j.take(5)) (x as num).toInt()];
    return s <= 0 ? null : ReviewMark(open: o == 1, since: s, at: a, stage: g, next: n);
  }
}

class ProblemState {
  final String baseId;
  int attempts;
  int correct;
  int wrong;
  bool? lastCorrect;
  int lastAt;
  bool inWrongNote;
  int reviewStage;
  int? nextReviewAt;
  int? resolvedAt;
  bool bookmarked;
  String note;
  String? lastWrongAnswer;
  String? lastWrongAttemptId;

  ReviewMark? mark;

  /// 북마크 · 메모를 마지막으로 바꾼 때 (0 = 바꾼 적 없다).
  int bookmarkedAt;
  int noteAt;

  ProblemState(
    this.baseId, {
    this.attempts = 0,
    this.correct = 0,
    this.wrong = 0,
    this.lastCorrect,
    this.lastAt = 0,
    this.inWrongNote = false,
    this.reviewStage = 0,
    this.nextReviewAt,
    this.resolvedAt,
    this.bookmarked = false,
    this.note = '',
    this.lastWrongAnswer,
    this.lastWrongAttemptId,
    this.mark,
    this.bookmarkedAt = 0,
    this.noteAt = 0,
  });

  /// 복습할 날이 되었나. 시각이 아니라 날짜로 본다 (어젯밤 늦게 틀린 문제도 오늘 아침부터).
  bool isDue(int now) {
    if (!inWrongNote) return false;
    final d = DateTime.fromMillisecondsSinceEpoch(nextReviewAt ?? 0);
    return DateTime(d.year, d.month, d.day).millisecondsSinceEpoch <= now;
  }

  /// Apply one graded attempt (base or variant).
  void apply(Attempt a) {
    _count(a);
    _review(a);
  }

  void _count(Attempt a) {
    attempts++;
    lastAt = a.at;
    lastCorrect = a.correct;
    if (a.correct) {
      correct++;
    } else {
      wrong++;
      lastWrongAnswer = a.answer;
      lastWrongAttemptId = a.id;
    }
  }

  /// 복습할 날이 되어 맞혔을 때만 한 단계 오른다. 그 전에 맞히면 단계도 날짜도 그대로 둔다.
  void _review(Attempt a) {
    final at = a.at;
    if (a.correct) {
      if (a.tracked ? isDue(at) : inWrongNote) {
        reviewStage++;
        if (reviewStage >= kReviewIntervals.length - 1) {
          inWrongNote = false;
          resolvedAt = at;
          nextReviewAt = null;
        } else {
          nextReviewAt = at + kReviewIntervals[reviewStage] * Duration.millisecondsPerDay;
        }
      }
    } else {
      inWrongNote = true;
      reviewStage = 0;
      resolvedAt = null;
      // 틀린 날 바로 다시 맞힌 것은 복습으로 세지 않는다. 첫 복습은 내일
      nextReviewAt = at + kReviewIntervals[0] * Duration.millisecondsPerDay;
    }
  }

  /// 손으로 정한 상태로 바꾼다.
  void setMark(ReviewMark m) {
    mark = m;
    inWrongNote = m.open;
    reviewStage = m.stage;
    nextReviewAt = m.open ? m.next : null;
    resolvedAt = m.open ? null : m.since;
  }

  /// 풀이 기록 전체에서 문제별 상태를 다시 셈한다. 손으로 정한 상태 · 북마크 · 메모는 [old] 에서 이어받는다.
  /// [attempts] 는 오래된 것부터.
  static Map<String, ProblemState> rebuild(List<Attempt> attempts, Map<String, ProblemState> old) {
    final out = <String, ProblemState>{};
    final live = <String>{}; // 손으로 정한 상태보다 나중 풀이가 나온 문제
    for (final o in old.values) {
      if (o.mark == null && !o.bookmarked && o.bookmarkedAt == 0 && o.note.isEmpty && o.noteAt == 0) continue;
      final s = out[o.baseId] = ProblemState(o.baseId,
          bookmarked: o.bookmarked, bookmarkedAt: o.bookmarkedAt, note: o.note, noteAt: o.noteAt);
      if (o.mark case final m?) s.setMark(m);
    }
    for (final a in attempts) {
      final s = out[a.baseId] ??= ProblemState(a.baseId);
      s._count(a);
      final m = s.mark;
      if (m == null || live.contains(a.baseId) || a.at > m.at || (!a.correct && a.at > m.since)) {
        live.add(a.baseId);
        s._review(a);
      }
    }
    return out;
  }

  /// 예전 앱이 저장한 상태를 그대로 굳힌다 — 새 규칙으로 다시 셈해도 졸업한 문제가 되돌아오지 않는다.
  /// [wrongAt] 은 마지막으로 틀린 때.
  void freeze(int? wrongAt) {
    if (bookmarked) bookmarkedAt = 1;
    if (note.isNotEmpty) noteAt = 1;
    if (mark != null || (!inWrongNote && resolvedAt == null)) return;
    final since = math.max(1, inWrongNote ? wrongAt ?? lastAt : resolvedAt!);
    mark = ReviewMark(
        open: inWrongNote, since: since, at: math.max(lastAt, since), stage: reviewStage, next: nextReviewAt ?? 0);
  }

  Map<String, dynamic> toJson() => {
        'id': baseId,
        'n': attempts,
        'c': correct,
        'w': wrong,
        'last': lastCorrect,
        'lastAt': lastAt,
        'wn': inWrongNote,
        'stage': reviewStage,
        'next': nextReviewAt,
        'resolved': resolvedAt,
        'bm': bookmarked,
        'note': note,
        'lwa': lastWrongAnswer,
        'lwid': lastWrongAttemptId,
        if (mark != null) 'mark': mark!.toJson(),
        if (bookmarkedAt > 0) 'bmAt': bookmarkedAt,
        if (noteAt > 0) 'noteAt': noteAt,
      };

  static ProblemState fromJson(Map<String, dynamic> j) => ProblemState(
        j['id'] as String,
        attempts: (j['n'] as num?)?.toInt() ?? 0,
        correct: (j['c'] as num?)?.toInt() ?? 0,
        wrong: (j['w'] as num?)?.toInt() ?? 0,
        lastCorrect: j['last'] as bool?,
        lastAt: (j['lastAt'] as num?)?.toInt() ?? 0,
        inWrongNote: j['wn'] == true,
        reviewStage: (j['stage'] as num?)?.toInt() ?? 0,
        nextReviewAt: (j['next'] as num?)?.toInt(),
        resolvedAt: (j['resolved'] as num?)?.toInt(),
        bookmarked: j['bm'] == true,
        note: (j['note'] as String?) ?? '',
        lastWrongAnswer: j['lwa'] as String?,
        lastWrongAttemptId: j['lwid'] as String?,
        mark: ReviewMark.fromJson(j['mark']),
        bookmarkedAt: (j['bmAt'] as num?)?.toInt() ?? 0,
        noteAt: (j['noteAt'] as num?)?.toInt() ?? 0,
      );
}

class Profile {
  final String id;
  String name;
  int color;
  final int createdAt;

  /// Signed-in 학생/선생님 account (null = offline profile, records stay on this tablet).
  Account? account;

  Profile({required this.id, required this.name, required this.color, required this.createdAt, this.account});

  String get initial => name.isEmpty ? '?' : name.characters1;

  /// Profiles made for an account are named after its user id.
  static String idForAccount(String userId) => 'a_$userId';
  bool get isAccountProfile => id.startsWith('a_');

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'color': color, 'createdAt': createdAt, if (account != null) 'account': account!.toJson()};

  static Profile fromJson(Map<String, dynamic> j) => Profile(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? '학생',
        color: (j['color'] as num?)?.toInt() ?? 0xFF2F6BFF,
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        account: Account.fromJson(j['account']),
      );
}

extension _FirstChar on String {
  String get characters1 => runes.isEmpty ? '' : String.fromCharCode(runes.first);
}

class AppSettings {
  int dailyGoal;
  String serverUrl;
  bool liveEnabled;
  bool showTimer;
  bool handwritingAnswer;
  bool autoAdvance;

  /// 객관식은 선지를 고르는 순간 채점한다 (연습에서만). 손글씨 답은 잘못 읽을 수 있어 해당 없음.
  bool gradeOnPick;
  bool shuffleChoicesInVariants;

  /// Solve screen opens in full screen (only the paper and the pen tools).
  bool fullscreenSolve;

  /// Problems printed in a 명조 (exam paper) face instead of the UI font.
  bool examFont;

  /// 선생님만: 문항의 출처·머리표(기출 · 변형(원: …) 등)를 앱에서도 본다. 기본은 꺼짐 (올릴 때만 보면 되니까).
  bool showOrigin;

  /// 메뉴와 버튼을 고른 학교에 맞춘 색으로 (lib/app/school_look.dart). 끄면 기본 파랑.
  bool schoolColors;

  /// 새 버전을 묻지 않고 설치 (안드로이드 12+).
  bool autoUpdate;

  /// 개념책을 태블릿 가로에서 두 쪽 펼침으로 (끄면 한 쪽씩). 좁거나 세로면 늘 한 쪽.
  bool bookSpread;

  /// 폰으로 읽고 눌러 푸는 화면의 글자 크기 (1 이 보통).
  double quizScale;

  /// 과목 책마다 마지막에 고른 갈래 (책 id → BookPart 이름).
  final Map<String, String> bookParts;

  AppSettings({
    this.dailyGoal = 10,
    this.serverUrl = '',
    this.liveEnabled = false,
    this.showTimer = true,
    this.handwritingAnswer = true,
    this.autoAdvance = false,
    this.gradeOnPick = false,
    this.shuffleChoicesInVariants = true,
    this.fullscreenSolve = true,
    this.examFont = true,
    this.showOrigin = false,
    this.schoolColors = true,
    this.autoUpdate = true,
    this.bookSpread = true,
    this.quizScale = 1,
    Map<String, String>? bookParts,
  }) : bookParts = bookParts ?? {};

  Map<String, dynamic> toJson() => {
        'dailyGoal': dailyGoal,
        'serverUrl': serverUrl,
        'liveEnabled': liveEnabled,
        'showTimer': showTimer,
        'handwritingAnswer': handwritingAnswer,
        'autoAdvance': autoAdvance,
        'gradeOnPick': gradeOnPick,
        'fullscreenSolve': fullscreenSolve,
        'examFont': examFont,
        'showOrigin': showOrigin,
        'schoolColors': schoolColors,
        'autoUpdate': autoUpdate,
        'bookSpread': bookSpread,
        'quizScale': quizScale,
        if (bookParts.isNotEmpty) 'bookParts': bookParts,
      };

  static AppSettings fromJson(Map<String, dynamic> j) => AppSettings(
        dailyGoal: (j['dailyGoal'] as num?)?.toInt() ?? 10,
        serverUrl: currentServer((j['serverUrl'] as String?) ?? ''),
        liveEnabled: j['liveEnabled'] == true,
        showTimer: j['showTimer'] != false,
        handwritingAnswer: j['handwritingAnswer'] != false,
        autoAdvance: j['autoAdvance'] == true,
        gradeOnPick: j['gradeOnPick'] == true,
        fullscreenSolve: j['fullscreenSolve'] != false,
        examFont: j['examFont'] != false,
        showOrigin: j['showOrigin'] == true,
        schoolColors: j['schoolColors'] != false,
        autoUpdate: j['autoUpdate'] != false,
        bookSpread: j['bookSpread'] != false,
        quizScale: ((j['quizScale'] as num?)?.toDouble() ?? 1).clamp(.8, 1.6),
        bookParts: {
          if (j['bookParts'] case final Map m)
            for (final e in m.entries) '${e.key}': '${e.value}',
        },
      );
}
