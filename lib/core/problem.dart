// Problem / Subject / Template models. See docs/problem-schema.md.

import 'pdf_ref.dart';

export 'pdf_ref.dart';

/// choice 객관식 · short 단답형 · essay 서술형 (답칸 없이 풀이를 쓰고 스스로 채점)
enum ProblemType { choice, short, essay }

/// 서술형 채점 기준 한 줄 ("치환을 바르게 세웠다", 2점).
class RubricItem {
  const RubricItem(this.text, this.points);
  final String text;
  final int points;

  /// {"text": "...", "points": 2} 또는 "치환을 세웠다 (2점)" / "치환을 세웠다 | 2"
  static RubricItem? fromJson(Object? j) {
    if (j is Map) {
      final t = '${j['text'] ?? ''}'.trim();
      final pts = j['points'];
      if (t.isEmpty) return null;
      return RubricItem(t, pts is num ? pts.toInt().clamp(0, 100) : 1);
    }
    if (j is String && j.trim().isNotEmpty) {
      final m = RegExp(r'^(.*?)[\s|:·\-]*\(?\s*(\d+)\s*점?\s*\)?\s*$').firstMatch(j.trim());
      if (m != null && m[1]!.trim().isNotEmpty) return RubricItem(m[1]!.trim(), int.parse(m[2]!));
      return RubricItem(j.trim(), 1);
    }
    return null;
  }

  Map<String, dynamic> toJson() => {'text': text, 'points': points};
}


// ---------------------------------------------------------------------------
// JSON helpers (JSON numbers may arrive as int or double; maps may be untyped)

String _str(Object? v, [String fallback = '']) {
  if (v == null) return fallback;
  if (v is String) return v;
  if (v is int) return v.toString();
  if (v is double) {
    if (v.isFinite && v == v.roundToDouble() && v.abs() < 1e15) {
      return v.toInt().toString();
    }
    return v.toString();
  }
  return v.toString();
}

String? _strOrNull(Object? v) => v == null ? null : _str(v);

int _clampInt(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

double? _dbl(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

int? _int(Object? v) {
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

List<String> _strList(Object? v) {
  if (v is List) {
    return List<String>.unmodifiable(v.map((e) => _str(e)));
  }
  return const <String>[];
}

Map<String, dynamic>? _map(Object? v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) {
    return v.map((k, val) => MapEntry(k.toString(), val));
  }
  return null;
}

/// Parses "#RRGGBB" / "RRGGBB" / "#AARRGGBB" (or an int) into ARGB.
int parseColor(Object? v, [int fallback = 0xFF5B6475]) {
  if (v is int) return v;
  if (v is! String) return fallback;
  var s = v.trim();
  if (s.startsWith('#')) s = s.substring(1);
  if (s.startsWith('0x') || s.startsWith('0X')) s = s.substring(2);
  final n = int.tryParse(s, radix: 16);
  if (n == null) return fallback;
  if (s.length == 6) return 0xFF000000 | n;
  if (s.length == 8) return n;
  return fallback;
}

String colorToHex(int argb) {
  final rgb = argb & 0xFFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

// ---------------------------------------------------------------------------

class ParamSpec {
  final double? min;
  final double? max;
  final double? step;
  final List<double>? values;

  const ParamSpec({this.min, this.max, this.step, this.values});

  factory ParamSpec.fromJson(Map<String, dynamic> j) {
    final rawValues = j['values'];
    List<double>? values;
    if (rawValues is List) {
      values = List<double>.unmodifiable(
          rawValues.map((e) => _dbl(e)).whereType<double>());
    }
    return ParamSpec(
      min: _dbl(j['min']),
      max: _dbl(j['max']),
      step: _dbl(j['step']),
      values: values,
    );
  }

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{};
    if (min != null) m['min'] = min;
    if (max != null) m['max'] = max;
    if (step != null) m['step'] = step;
    final vs = values;
    if (vs != null) m['values'] = List<double>.of(vs);
    return m;
  }
}

class ProblemTemplate {
  final Map<String, ParamSpec> params;
  final List<String> require;
  final String stem;
  final String answer;
  final int? round;
  final List<String>? choiceExprs;
  final String choiceFormat;
  final String? solution;
  final String? hint;

  const ProblemTemplate({
    required this.params,
    this.require = const <String>[],
    required this.stem,
    required this.answer,
    this.round,
    this.choiceExprs,
    this.choiceFormat = '[[v]]',
    this.solution,
    this.hint,
  });

  factory ProblemTemplate.fromJson(Map<String, dynamic> j) {
    final params = <String, ParamSpec>{};
    final rawParams = _map(j['params']);
    if (rawParams != null) {
      for (final entry in rawParams.entries) {
        final k = entry.key;
        final v = entry.value;
        final m = _map(v);
        if (m != null) {
          params[k] = ParamSpec.fromJson(m);
        } else if (v is num) {
          // shorthand: "a": 3  -> fixed value
          params[k] = ParamSpec(values: <double>[v.toDouble()]);
        } else if (v is List) {
          params[k] = ParamSpec.fromJson(<String, dynamic>{'values': v});
        }
      }
    }
    final rawChoices = j['choiceExprs'];
    final fmt = j['choiceFormat'];
    return ProblemTemplate(
      params: Map<String, ParamSpec>.unmodifiable(params),
      require: _strList(j['require']),
      stem: _str(j['stem']),
      answer: _str(j['answer']),
      round: _int(j['round']),
      choiceExprs: rawChoices is List ? _strList(rawChoices) : null,
      choiceFormat: (fmt is String && fmt.isNotEmpty) ? fmt : '[[v]]',
      solution: _strOrNull(j['solution']),
      hint: _strOrNull(j['hint']),
    );
  }

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{
      'params': <String, dynamic>{
        for (final e in params.entries) e.key: e.value.toJson(),
      },
      'require': List<String>.of(require),
      'stem': stem,
      'answer': answer,
      'choiceFormat': choiceFormat,
    };
    if (round != null) m['round'] = round;
    final ce = choiceExprs;
    if (ce != null) m['choiceExprs'] = List<String>.of(ce);
    if (solution != null) m['solution'] = solution;
    if (hint != null) m['hint'] = hint;
    return m;
  }
}

class Problem {
  final String id;
  final String subjectId;
  final String subjectName;
  final String unit;
  final String topic;

  /// 교재 목차 (예: 수업, DAY 1) — 교재를 목차별로 묶어 풀 때 쓴다. 없으면 단원으로 묶는다.
  final String section;
  final String stem;
  final String answer;
  final String solution;
  final int difficulty;
  final ProblemType type;
  final List<String> boxItems;
  final List<String> choices;
  final String? answerUnit;
  final String? hint;
  final double tolerance;
  final List<String> tags;
  final ProblemTemplate? template;
  final String? variantOf;
  final int? variantSeed;

  /// 지문형: id of the passage this question belongs to.
  final String? passageId;

  /// Authored twin (쌍둥이 변형) of another problem.
  final String? twinOf;

  /// 출처 (기출 문항: "2024학년도 9월 모의평가 15번").
  final String? source;

  /// Created by the user in the app.
  final bool custom;

  /// 교재 머리표 (예: 기출문제, 변형, 심화, 숙제 1 (중)) — 원문처럼 검은/주황 상자에 찍힌다.
  final String? label;
  final bool labelAccent;

  /// 머리표 상자 색 (ARGB, 교재마다 다름 — 원문 \definecolor). null → 검정 (labelAccent 면 주황).
  final int? labelColor;

  /// TeX 원문을 옮긴 문항: 원문처럼 본문 글꼴(Noto Serif KR)과 글줄 수식(text style)으로 그린다.
  final bool texStyle;

  /// 배점 (null → 난이도로 2·3·4점, 0 → 표시하지 않음).
  final int? points;

  /// 교재에 찍힌 문항 번호 (예: 12, N01-4). 비면 앱이 차례대로 매긴다.
  final String no;

  /// 원본 PDF 의 문항 영역 — 있으면 본문 대신 PDF 를 그대로 그린다 ([stem] 은 검색·목록용 글).
  final PdfRegion? pdf;

  /// 원본 PDF 의 해설 영역 — 있으면 해설 글 대신 그대로 보여 준다.
  final PdfRegion? solutionPdf;

  const Problem({
    required this.id,
    required this.subjectId,
    required this.subjectName,
    this.unit = '',
    this.topic = '',
    this.section = '',
    required this.stem,
    required this.answer,
    this.solution = '',
    this.difficulty = 1,
    this.type = ProblemType.short,
    this.boxItems = const <String>[],
    this.choices = const <String>[],
    this.answerUnit,
    this.hint,
    this.tolerance = 0,
    this.tags = const <String>[],
    this.template,
    this.variantOf,
    this.variantSeed,
    this.passageId,
    this.twinOf,
    this.source,
    this.custom = false,
    this.label,
    this.labelAccent = false,
    this.labelColor,
    this.texStyle = false,
    this.points,
    this.no = '',
    this.pdf,
    this.solutionPdf,
    this.rubric = const <RubricItem>[],
  });

  /// 서술형 채점 기준 (없으면 다 맞음 / 일부 / 틀림 세 단계로 스스로 매긴다).
  final List<RubricItem> rubric;

  bool get isTwin => twinOf != null;
  bool get isEssay => type == ProblemType.essay;

  /// 답칸에 손글씨로 답을 쓰고 자동 채점하는 문항.
  bool get isShort => type == ProblemType.short;

  /// 서술형 만점 (채점 기준의 합 · 없으면 배점 · 그것도 없으면 10).
  int get essayMax {
    final r = rubric.fold<int>(0, (a, b) => a + b.points);
    if (r > 0) return r;
    return (points ?? 0) > 0 ? points! : 10;
  }

  /// The problem whose 오답 record this problem feeds (variant/twin → original).
  String get familyId => variantOf ?? twinOf ?? id;

  bool get isVariant => variantOf != null;
  bool get hasTemplate => template != null;
  bool get isChoice => type == ProblemType.choice;

  bool get hasSolution => solution.trim().isNotEmpty || solutionPdf != null;

  /// 선지 수 — 원본 PDF 문항은 PDF 에서 찾은 선지 자리 수 (못 찾았으면 5).
  int get choiceCount {
    if (choices.isNotEmpty) return choices.length;
    final r = pdf;
    if (r != null && isChoice) return r.choices.isNotEmpty ? r.choices.length : 5;
    return 0;
  }

  /// `subjectId`/`subjectName` keys inside [j] (as written by [toJson]) take
  /// precedence; the named arguments are used when the JSON lacks them
  /// (problems inside a subject file).
  factory Problem.fromJson(
    Map<String, dynamic> j, {
    required String subjectId,
    required String subjectName,
  }) {
    final typeStr = _str(j['type']).trim().toLowerCase();
    final choices = _strList(j['choices']);
    final ProblemType type;
    if (typeStr == 'choice') {
      type = ProblemType.choice;
    } else if (typeStr == 'essay' || typeStr == '서술형' || typeStr == '서술') {
      type = ProblemType.essay;
    } else if (typeStr == 'short') {
      type = ProblemType.short;
    } else {
      type = choices.isNotEmpty ? ProblemType.choice : ProblemType.short;
    }
    final tpl = _map(j['template']);
    final jSubjectId = j['subjectId'];
    final jSubjectName = j['subjectName'];
    final unitRaw = _strOrNull(j['answerUnit']);
    return Problem(
      id: _str(j['id']),
      subjectId: (jSubjectId is String && jSubjectId.isNotEmpty)
          ? jSubjectId
          : subjectId,
      subjectName: (jSubjectName is String && jSubjectName.isNotEmpty)
          ? jSubjectName
          : subjectName,
      unit: _str(j['unit']),
      topic: _str(j['topic']),
      section: _str(j['section']),
      stem: _str(j['stem']),
      answer: _str(j['answer']).trim(),
      solution: _str(j['solution']),
      difficulty: _clampInt(_int(j['difficulty']) ?? 1, 1, 5),
      type: type,
      boxItems: _strList(j['boxItems']),
      choices: choices,
      answerUnit: (unitRaw == null || unitRaw.trim().isEmpty) ? null : unitRaw,
      hint: _strOrNull(j['hint']),
      tolerance: (_dbl(j['tolerance']) ?? 0).abs(),
      tags: _strList(j['tags']),
      template: tpl == null ? null : ProblemTemplate.fromJson(tpl),
      variantOf: _strOrNull(j['variantOf']),
      variantSeed: _int(j['variantSeed']),
      passageId: _strOrNull(j['passageId']),
      twinOf: _strOrNull(j['twinOf']),
      source: _strOrNull(j['source']),
      custom: j['custom'] == true,
      label: (_strOrNull(j['label']) ?? '').trim().isEmpty ? null : _str(j['label']).trim(),
      labelAccent: j['labelAccent'] == true,
      labelColor: j['labelColor'] == null ? null : parseColor(j['labelColor'], 0xFF000000),
      texStyle: j['texStyle'] == true,
      points: _int(j['points']),
      no: _str(j['no']).trim(),
      pdf: PdfRegion.fromJson(j['pdf']),
      solutionPdf: PdfRegion.fromJson(j['solutionPdf']),
      rubric: [
        if (j['rubric'] is List)
          for (final r in j['rubric'] as List)
            if (RubricItem.fromJson(r) case final item?) item
      ],
    );
  }

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{
      'id': id,
      'subjectId': subjectId,
      'subjectName': subjectName,
      'unit': unit,
      'topic': topic,
      if (section.isNotEmpty) 'section': section,
      'difficulty': difficulty,
      'type': switch (type) { ProblemType.choice => 'choice', ProblemType.essay => 'essay', _ => 'short' },
      'stem': stem,
      'answer': answer,
      'solution': solution,
      'tolerance': tolerance,
    };
    if (boxItems.isNotEmpty) m['boxItems'] = List<String>.of(boxItems);
    if (choices.isNotEmpty) m['choices'] = List<String>.of(choices);
    if (answerUnit != null) m['answerUnit'] = answerUnit;
    if (hint != null) m['hint'] = hint;
    if (tags.isNotEmpty) m['tags'] = List<String>.of(tags);
    final t = template;
    if (t != null) m['template'] = t.toJson();
    if (variantOf != null) m['variantOf'] = variantOf;
    if (variantSeed != null) m['variantSeed'] = variantSeed;
    if (passageId != null) m['passageId'] = passageId;
    if (twinOf != null) m['twinOf'] = twinOf;
    if (source != null) m['source'] = source;
    if (custom) m['custom'] = true;
    if (label != null) m['label'] = label;
    if (labelAccent) m['labelAccent'] = true;
    if (labelColor != null) m['labelColor'] = colorToHex(labelColor!);
    if (texStyle) m['texStyle'] = true;
    if (points != null) m['points'] = points;
    if (no.isNotEmpty) m['no'] = no;
    if (pdf != null) m['pdf'] = pdf!.toJson();
    if (solutionPdf != null) m['solutionPdf'] = solutionPdf!.toJson();
    if (rubric.isNotEmpty) m['rubric'] = [for (final r in rubric) r.toJson()];
    return m;
  }

  /// Nullable fields can be cleared with the `clear*` flags.
  Problem copyWith({
    String? id,
    String? subjectId,
    String? subjectName,
    String? unit,
    String? topic,
    String? section,
    String? stem,
    String? answer,
    String? solution,
    int? difficulty,
    ProblemType? type,
    List<String>? boxItems,
    List<String>? choices,
    String? answerUnit,
    String? hint,
    double? tolerance,
    List<String>? tags,
    ProblemTemplate? template,
    String? variantOf,
    int? variantSeed,
    bool? custom,
    bool clearAnswerUnit = false,
    bool clearHint = false,
    bool clearTemplate = false,
    bool clearVariant = false,
  }) {
    return Problem(
      id: id ?? this.id,
      subjectId: subjectId ?? this.subjectId,
      subjectName: subjectName ?? this.subjectName,
      unit: unit ?? this.unit,
      topic: topic ?? this.topic,
      section: section ?? this.section,
      stem: stem ?? this.stem,
      answer: answer ?? this.answer,
      solution: solution ?? this.solution,
      difficulty: difficulty ?? this.difficulty,
      type: type ?? this.type,
      boxItems: boxItems ?? this.boxItems,
      choices: choices ?? this.choices,
      answerUnit: clearAnswerUnit ? null : (answerUnit ?? this.answerUnit),
      hint: clearHint ? null : (hint ?? this.hint),
      tolerance: tolerance ?? this.tolerance,
      tags: tags ?? this.tags,
      template: clearTemplate ? null : (template ?? this.template),
      variantOf: clearVariant ? null : (variantOf ?? this.variantOf),
      variantSeed: clearVariant ? null : (variantSeed ?? this.variantSeed),
      passageId: passageId,
      twinOf: twinOf,
      source: source,
      custom: custom ?? this.custom,
      label: label,
      labelAccent: labelAccent,
      labelColor: labelColor,
      texStyle: texStyle,
      points: points,
      no: no,
      pdf: pdf,
      solutionPdf: solutionPdf,
      rubric: rubric,
    );
  }

  @override
  String toString() => 'Problem($id)';
}

/// 지문 (국어·영어 지문형 문항).
class Passage {
  final String id;
  final String title;
  final String body;
  final String? source;
  const Passage({required this.id, this.title = '', required this.body, this.source});

  factory Passage.fromJson(Map<String, dynamic> j) => Passage(
        id: _str(j['id']),
        title: _str(j['title']),
        body: _str(j['body']),
        source: _strOrNull(j['source']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        if (source != null) 'source': source,
      };
}

/// 개념 종류 (교재의 읽는 쪽).
const List<String> kConceptKinds = ['개념', '실전개념', '공식 정리'];

/// 개념 페이지 — 문제 없이 읽는 쪽 (개념 정리, 실전개념, 공식 정리). 교재 목차(section) 안에 문제와 섞여 나온다.
/// 본문은 문제와 같은 표기법($수식$, 표, 그림, 상자 …). 문제와는 [links] (또는 [topic]) 가 문제의 유형(topic)과 맞으면 이어진다.
class Concept {
  final String id;
  final String title;

  /// 개념 | 실전개념 | 공식 정리
  final String kind;
  final String unit;
  final String topic;

  /// 교재 목차 이름 (문항의 section 과 같게 쓰면 그 목차 안에 나온다).
  final String section;
  final String body;
  final String? source;

  /// 이 개념이 설명하는 문제 유형들. 문제의 유형(`·` 로 나눈 토막)과 같으면 "관련 개념" 으로 이어진다. 비면 [topic] 을 쓴다.
  final List<String> links;

  /// PDF 에서 만든 쪽 이미지 (`data:image/webp;base64,…` 또는 주소). 있으면 본문 대신 이 그림들을 위아래로 펼쳐 PDF 그대로 보여 준다.
  final List<String> images;

  /// 3D 모션 그래픽 수업 (docs/lesson3d.md) — `Solvit3D.lesson(…)` 이 든 HTML 한 장. 있으면 앱이 3D 수업으로 연다.
  final String lesson3d;

  /// 원본 PDF 의 쪽들 — 있으면 개념책 화면에서 PDF 그대로 넘겨 읽는다.
  final PdfPages? pdf;
  const Concept({
    required this.id,
    this.title = '',
    this.kind = '개념',
    this.unit = '',
    this.topic = '',
    this.section = '',
    required this.body,
    this.source,
    this.links = const <String>[],
    this.images = const <String>[],
    this.lesson3d = '',
    this.pdf,
  });

  factory Concept.fromJson(Map<String, dynamic> j) {
    final kind = _str(j['kind'], '개념');
    return Concept(
      id: _str(j['id']),
      title: _str(j['title']),
      kind: kind.isEmpty ? '개념' : kind,
      unit: _str(j['unit']),
      topic: _str(j['topic']),
      section: _str(j['section']),
      body: _str(j['body']),
      source: _strOrNull(j['source']),
      links: _strList(j['links']),
      images: _strList(j['images']),
      lesson3d: _str(j['lesson3d']),
      pdf: PdfPages.fromJson(j['pdf']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (kind != '개념') 'kind': kind,
        if (unit.isNotEmpty) 'unit': unit,
        if (topic.isNotEmpty) 'topic': topic,
        if (section.isNotEmpty) 'section': section,
        'body': body,
        if (source != null) 'source': source,
        if (links.isNotEmpty) 'links': links,
        if (images.isNotEmpty) 'images': images,
        if (lesson3d.isNotEmpty) 'lesson3d': lesson3d,
        if (pdf != null) 'pdf': pdf!.toJson(),
      };

  /// 이 개념이 설명하는 문제인가 — 문제 유형을 `·` 로 나눈 토막이 연결 이름과 같으면.
  bool explains(Problem p) {
    final keys = <String>[
      for (final l in (links.isNotEmpty ? links : <String>[topic])) if (l.trim().isNotEmpty) l.trim(),
    ];
    if (keys.isEmpty) return false;
    final t = p.topic.trim();
    final parts = [for (final x in t.split('·')) x.trim()];
    for (final k in keys) {
      if (t == k || parts.contains(k)) return true;
    }
    return false;
  }
}

/// 교과군 (국어·수학·영어·사회·과학).
class SubjectGroup {
  final String id;
  final String name;
  final int color;
  const SubjectGroup(this.id, this.name, this.color);

  static const all = <SubjectGroup>[
    SubjectGroup('kor', '국어', 0xFFD9534F),
    SubjectGroup('math', '수학', 0xFFE0703B),
    SubjectGroup('eng', '영어', 0xFF2F9E6E),
    SubjectGroup('soc', '사회', 0xFF8C5BD6),
    SubjectGroup('sci', '과학', 0xFF2F6BFF),
    SubjectGroup('apt', '인적성', 0xFF0E7C86),
    SubjectGroup('univ', '대학', 0xFF6D4AFF),
  ];

  static SubjectGroup? byId(String id) {
    for (final g in all) {
      if (g.id == id) return g;
    }
    return null;
  }
}

/// 대학생이 고르는 학교 — 전국의 대학교·교대·전문대·사이버대·사관학교. 학교 이름이 곧 학년 값이다 (예: '인하대').
/// 목록에 없는 학교는 [kUnivGeneric] ('대학생'). 분교와 캠퍼스는 본교 이름으로 고른다.
/// 이미 있는 이름은 바꾸거나 지우지 않는다 (가입한 학생의 학년 값이다). 자료: 공공데이터포털 전국대학및전문대학정보표준데이터.
/// server/http-util.js · server/public/admin/schema.js · tools/text_book.py 의 UNIVERSITIES 와 같아야 한다.
const List<String> kUniversities = [
  '한양대', '서울대', '연세대', '고려대', '서강대', '성균관대', '중앙대', '경희대', '한국외대', '서울시립대',
  '건국대', '동국대', '홍익대', '국민대', '숭실대', '세종대', '단국대', '광운대', '명지대', '상명대',
  '가톨릭대', '이화여대', '숙명여대', '서울과기대', '한국항공대', '인하대', '인천대', '아주대', '가천대', '한국공학대',
  '한국기술교육대', 'KAIST', 'POSTECH', 'UNIST', 'GIST', 'DGIST', '부산대', '경북대', '전남대', '충남대',
  '충북대', '전북대', '강원대', '경상국립대', '부경대', '울산대', '가야대', '가톨릭관동대', '가톨릭꽃동네대', '가톨릭상지대',
  '감리교신학대', '강남대', '강동대', '강릉영동대', '강릉원주대', '강서대', '강원도립대', '거제대', '건양대', '건양사이버대',
  '경국대', '경기과기대', '경기대', '경남대', '경남도립거창대', '경남도립남해대', '경남정보대', '경동대', '경민대', '경복대',
  '경북과학대', '경북보건대', '경북전문대', '경성대', '경운대', '경인교대', '경인여대', '경일대', '경찰대', '경희사이버대',
  '계명대', '계명문화대', '계원예대', '고려사이버대', '고신대', '공군사관학교', '공주교대', '공주대', '광신대', '광양보건대',
  '광주가톨릭대', '광주교대', '광주대', '광주보건대', '광주여대', '구미대', '구세군사관학교', '국군간호사관학교', '국제대', '국제사이버대',
  '군산간호대', '군산대', '군장대', '극동대', '글로벌사이버대', '금강대', '금오공대', '기독간호대', '김천대', '김포대',
  '김해대', '나사렛대', '나주대', '남부대', '남서울대', '농협대', '대경대', '대구가톨릭대', '대구공업대', '대구과학대',
  '대구교대', '대구대', '대구보건대', '대구사이버대', '대구예대', '대구한의대', '대덕대', '대동대', '대림대', '대신대',
  '대원대', '대전가톨릭대', '대전과기대', '대전대', '대전보건대', '대전신학대', '대진대', '덕성여대', '동강대', '동남보건대',
  '동덕여대', '동명대', '동서대', '동서울대', '동신대', '동아대', '동아방송예대', '동아보건대', '동양대', '동양미래대',
  '동원과기대', '동원대', '동의과학대', '동의대', '두원공대', '디지털서울문화예대', '루터대', '마산대', '명지전문대', '목원대',
  '목포가톨릭대', '목포과학대', '목포대', '목포해양대', '문경대', '배재대', '배화여대', '백석대', '백석문화대', '백제예대',
  '부산가톨릭대', '부산경상대', '부산과기대', '부산교대', '부산디지털대', '부산보건대', '부산여대', '부산예대', '부산외대', '부산장신대',
  '부천대', '사이버한국외대', '삼육대', '삼육보건대', '상지대', '서경대', '서영대', '서울교대', '서울기독대', '서울디지털대',
  '서울사이버대', '서울신학대', '서울여대', '서울여자간호대', '서울예대', '서울장신대', '서울한영대', '서원대', '서일대', '서정대',
  '선린대', '선문대', '성결대', '성공회대', '성신여대', '성운대', '세경대', '세명대', '세종사이버대', '세한대',
  '송곡대', '송원대', '송호대', '수성대', '수원가톨릭대', '수원과학대', '수원대', '수원여대', '순복음총회신학교', '순천대',
  '순천제일대', '순천향대', '숭실사이버대', '숭의여대', '신경주대', '신구대', '신라대', '신성대', '신안산대', '신한대',
  '아신대', '아주자동차대', '안동과학대', '안산대', '안양대', '여주대', '연성대', '연암공대', '연암대', '영남대',
  '영남신학대', '영남외대', '영남이공대', '영산대', '영산선학대', '영진사이버대', '영진전문대', '예수대', '예원예대', '오산대',
  '용인대', '용인예술과학대', '우석대', '우송대', '우송정보대', '울산과학대', '웅지세무대', '원광대', '원광디지털대', '원광보건대',
  '위덕대', '유원대', '유한대', '육군사관학교', '을지대', '인덕대', '인제대', '인천가톨릭대', '인하공전', '장로회신학대',
  '장안대', '재능대', '전남과학대', '전남도립대', '전북과학대', '전주교대', '전주기전대', '전주대', '전주비전대', '정석대',
  '제주관광대', '제주국제대', '제주대', '제주한라대', '조선간호대', '조선대', '조선이공대', '중부대', '중앙승가대', '중원대',
  '진주교대', '진주보건대', '차의과학대', '창신대', '창원대', '창원문성대', '청강문화산업대', '청암대', '청운대', '청주교대',
  '청주대', '초당대', '총신대', '추계예대', '춘천교대', '춘해보건대', '충남도립대', '충북도립대', '충북보건과학대', '충청대',
  '칼빈대', '태재대', '평택대', '포항대', '한경국립대', '한국골프과기대', '한국관광대', '한국교원대', '한국교통대', '한국농수산대',
  '한국방송통신대', '한국복지사이버대', '한국성서대', '한국승강기대', '한국에너지공대', '한국열린사이버대', '한국영상대', '한국예술종합학교', '한국전통문화대', '한국체대',
  '한국침례신학대', '한국폴리텍대', '한국해양대', '한남대', '한동대', '한라대', '한림대', '한림성심대', '한밭대', '한서대',
  '한성대', '한세대', '한신대', '한양사이버대', '한양여대', '한영대', '한일장신대', '해군사관학교', '협성대', '혜전대',
  '호남대', '호남신학대', '호산대', '호서대', '호원대', '화성의과학대', '화신사이버대',
];

/// 모든 대학생에게 보이는 교재·과목의 대상 값, 또 목록에 없는 학교 학생의 학년 값.
const String kUnivGeneric = '대학생';

final Set<String> _universities = kUniversities.toSet();

bool isUniversity(String g) => g == kUnivGeneric || _universities.contains(g);

/// 찾을 때 함께 통하는 이름 (분교, 줄인 이름, 옛 이름).
const Map<String, String> kUniversityAliases = {
  '한양대': '에리카 erica', '고려대': '고대 세종캠퍼스', '연세대': '연대 미래캠퍼스 원주', '건국대': '건대 글로컬 충주',
  '동국대': '와이즈 wise 경주', '성균관대': '성대', '이화여대': '이대', '한국외대': '외대', '서울시립대': '시립대', '홍익대': '홍대',
  '서울과기대': '과기대', '한국항공대': '항공대', '숙명여대': '숙대', '중앙대': '중대', '한국공학대': '한국산업기술대 산기대 tu', '한국기술교육대': '코리아텍 koreatech 한기대',
  'KAIST': '카이스트 한국과학기술원', 'POSTECH': '포스텍 포항공대', 'UNIST': '유니스트 울산과학기술원', 'GIST': '지스트 광주과학기술원',
  'DGIST': '디지스트 대구경북과학기술원', '한국에너지공대': '켄텍 kentech', '한국예술종합학교': '한예종', '한국방송통신대': '방통대 방송대',
  '한국폴리텍대': '폴리텍 kopo', '한국체대': '한체대', '한국교원대': '교원대', '인하공전': '인하공업전문대', '육군사관학교': '육사', '해군사관학교': '해사',
  '공군사관학교': '공사', '국군간호사관학교': '국간사', '감리교신학대': '감신대', '장로회신학대': '장신대', '경국대': '안동대 경북도립대',
  '화성의과학대': '신경대', '한경국립대': '한국복지대', '용인예술과학대': '용인송담대', '나주대': '고구려대', '강서대': 'kc대 그리스도대',
};

String _searchKey(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'\s'), '')
    .replaceAll(RegExp(r'^국립'), '')
    .replaceAll('대학교', '대')
    .replaceAll('여자대', '여대')
    .replaceAll('외국어대', '외대')
    .replaceAll('과학기술대', '과기대')
    .replaceAll('공과대', '공대')
    .replaceAll('예술대', '예대')
    .replaceAll('체육대', '체대')
    .replaceAll(RegExp(r'교육대$'), '교대')
    .replaceAll(RegExp(r'대학$'), '대');

/// 학교 찾기. '한양대학교'·'이화여자대학교'처럼 다 적어도, '한예종'처럼 줄여 적어도 찾는다.
/// 이름이 그 글자로 시작하는 학교가 먼저, 그다음 가나다순.
List<String> searchUniversities(Iterable<String> schools, String query) {
  final sorted = schools.toList()..sort((a, b) => _latin(a) != _latin(b) ? (_latin(a) ? 1 : -1) : a.compareTo(b));
  final raw = query.trim().toLowerCase(), q = _searchKey(query);
  if (q.isEmpty) return sorted;
  int rank(String s) {
    final k = _searchKey(s);
    if (k == q || k == '$q대' || s.toLowerCase() == raw) return 0; // '서울' 이라고만 적어도 서울대부터
    final alias = (kUniversityAliases[s] ?? '').split(' ');
    if (alias.any((a) => a.isNotEmpty && (a == raw || _searchKey(a) == q))) return 1;
    if (k.startsWith(q)) return 2;
    if (k.contains(q)) return 3;
    return alias.any((a) => a.isNotEmpty && _searchKey(a).startsWith(q)) ? 4 : 9;
  }

  final ranks = {for (final s in sorted) s: rank(s)};
  return [
    for (var r = 0; r < 5; r++)
      for (final s in sorted)
        if (ranks[s] == r) s
  ];
}

bool _latin(String s) => s.codeUnitAt(0) < 128;

/// 책 이름의 "한양대판" 에서 학교를 읽는다. "남서울대판" 을 서울대로 읽지 않게 가장 긴 이름을 고른다.
String? schoolInTitle(String title) {
  for (final m in '판'.allMatches(title)) {
    final before = title.substring(0, m.start).trimRight();
    String? hit;
    for (final u in kUniversities) {
      if (before.endsWith(u) && u.length > (hit?.length ?? 0)) hit = u;
    }
    if (hit != null) return hit;
  }
  return null;
}

/// 학년 값 (schema `grades`). 고등·N수는 예전 가입자용(새 가입은 받지 않는다) · 인적성(취준) · 대학(학교별) · 편입.
const List<String> kGrades = ['고1', '고2', '고3', 'N수', '취준', kUnivGeneric, ...kUniversities, '편입'];

/// 새로 가입할 때 고르는 과정. '대학생' 을 고르면 학교를 고른다.
const List<String> kSignupTracks = [kUnivGeneric, '취준', '편입'];

/// 비교용으로 넓힌 학년 값: 학교를 고른 학생은 '대학생' (모든 대학 공통) 교재도 본다.
Set<String> expandGrades(Iterable<String> grades) {
  final out = <String>{...grades};
  if (out.any(isUniversity)) out.add(kUnivGeneric);
  return out;
}

/// 과목 대상과 학생 학년이 겹치는지. 과목 쪽 학교 값도 '대학생' 으로 넓혀서 본다
/// (예전에 '한양대' 로만 올린 공업수학·미분적분학 과목도 모든 대학생에게 보인다 — 어느 학교 판인지는 교재의 `schools`).
bool gradesOverlap(Iterable<String> courseGrades, Iterable<String> learnerGrades) {
  final c = courseGrades.toList();
  if (c.isEmpty) return true;
  final l = expandGrades(learnerGrades);
  return expandGrades(c).any(l.contains);
}

/// 과목 이름 정리: 고등학교 수학 과목(`math`)은 "수학" 이 아니라 "고등수학" 으로 보인다
/// (편입수학·대학수학·공업수학 등과 헷갈리지 않게). 이미 올라가 있는 교재 파일에도 똑같이 적용된다.
String canonicalSubjectName(String id, String name) {
  final n = name.trim();
  if (id == 'math' && n == '수학') return '고등수학';
  // 대학 미적분 과목은 "미분적분학1·2" (예전에 올린 교재 파일의 "미적분학1·2" 도 똑같이 보인다)
  if (id == 'calc1' && n == '미적분학1') return '미분적분학1';
  if (id == 'calc2' && n == '미적분학2') return '미분적분학2';
  return name;
}

/// A course (과목): 물리학Ⅰ, 수학Ⅰ, 국어(독서)… — one JSON file.
class Subject {
  final String id;
  final String name;

  /// ARGB, parsed from "#RRGGBB".
  final int color;

  /// Problems shown in lists / 무한 풀기 (authored twins are kept in [twins]).
  final List<Problem> problems;
  final List<Problem> twins;
  final List<Passage> passages;

  /// 개념 페이지 (문제 없이 읽는 쪽).
  final List<Concept> concepts;

  /// kor | math | eng | soc | sci ('' for 내 문제).
  final String group;

  /// mid | high
  final String level;
  final List<String> grades;
  final String track;

  /// 교재 목록에서 묶을 분야 (예: 수학, 공학). 비면 과목 이름으로 정한다 (lib/core/subject_field.dart).
  final String field;
  final List<String> unitOrder;

  const Subject({
    required this.id,
    required this.name,
    required this.color,
    required this.problems,
    this.twins = const <Problem>[],
    this.passages = const <Passage>[],
    this.concepts = const <Concept>[],
    this.group = '',
    this.level = 'high',
    this.grades = const <String>[],
    this.track = '',
    this.field = '',
    this.unitOrder = const <String>[],
  });

  bool get isMiddle => level == 'mid';

  /// Units (대단원): declared order first, then any others in first-appearance order.
  List<String> get units {
    final seen = <String>{};
    final out = <String>[];
    final present = {for (final p in problems) p.unit};
    for (final u in unitOrder) {
      if (present.contains(u) && seen.add(u)) out.add(u);
    }
    for (final p in problems) {
      if (seen.add(p.unit)) out.add(p.unit);
    }
    return out;
  }

  List<Problem> problemsInUnit(String unit) =>
      problems.where((p) => p.unit == unit).toList();

  Passage? passage(String? id) {
    if (id == null) return null;
    for (final p in passages) {
      if (p.id == id) return p;
    }
    return null;
  }

  Subject copyWith(
          {List<Problem>? problems, List<Problem>? twins, List<Passage>? passages, List<Concept>? concepts, String? field}) =>
      Subject(
        id: id,
        name: name,
        color: color,
        problems: problems ?? this.problems,
        twins: twins ?? this.twins,
        passages: passages ?? this.passages,
        concepts: concepts ?? this.concepts,
        group: group,
        level: level,
        grades: grades,
        track: track,
        field: field ?? this.field,
        unitOrder: unitOrder,
      );

  factory Subject.fromJson(Map<String, dynamic> j) {
    final id = _str(j['subjectId'], _str(j['id']));
    final name = canonicalSubjectName(id, _str(j['subject'], _str(j['name'], id)));
    final raw = j['problems'];
    final problems = <Problem>[];
    final twins = <Problem>[];
    if (raw is List) {
      for (final e in raw) {
        final m = _map(e);
        if (m == null) continue;
        final p = Problem.fromJson(m, subjectId: id, subjectName: name);
        (p.isTwin ? twins : problems).add(p);
      }
    }
    final passages = <Passage>[];
    final rawP = j['passages'];
    if (rawP is List) {
      for (final e in rawP) {
        final m = _map(e);
        if (m != null) passages.add(Passage.fromJson(m));
      }
    }
    final concepts = <Concept>[];
    final rawC = j['concepts'];
    if (rawC is List) {
      for (final e in rawC) {
        final m = _map(e);
        if (m == null) continue;
        final c = Concept.fromJson(m);
        if (c.id.isNotEmpty) concepts.add(c);
      }
    }
    return Subject(
      id: id,
      name: name,
      color: parseColor(j['color']),
      problems: List<Problem>.unmodifiable(problems),
      twins: List<Problem>.unmodifiable(twins),
      passages: List<Passage>.unmodifiable(passages),
      concepts: List<Concept>.unmodifiable(concepts),
      group: _str(j['group']),
      level: _str(j['level'], 'high'),
      grades: _strList(j['grades']),
      track: _str(j['track']),
      field: _str(j['field']).trim(),
      unitOrder: _strList(j['units']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'subject': name,
        'subjectId': id,
        'color': colorToHex(color),
        if (group.isNotEmpty) 'group': group,
        'level': level,
        if (grades.isNotEmpty) 'grades': grades,
        if (track.isNotEmpty) 'track': track,
        if (field.isNotEmpty) 'field': field,
        if (unitOrder.isNotEmpty) 'units': unitOrder,
        if (passages.isNotEmpty) 'passages': [for (final p in passages) p.toJson()],
        if (concepts.isNotEmpty) 'concepts': [for (final c in concepts) c.toJson()],
        'problems': [for (final p in [...problems, ...twins]) p.toJson()],
      };
}

/// 커리큘럼 단계 — 교재 고르기 화면이 이 순서로 보여 준다. 저장·교재 파일에 쓰는 값이고, 화면 이름은 [stageLabel].
const List<String> kWorkbookStages = ['개념', '유형', '기출', 'N제', '모의고사'];

/// 단계의 화면 이름. 저장값 'N제' 는 "연습문제" 로 보인다.
String stageLabel(String stage) => stage == 'N제' ? '연습문제' : stage;

String _stageFromLevel(String level) => switch (level) {
      '기본' => '개념',
      '모의고사' => '모의고사',
      _ => 'N제',
    };

/// 교재 한 권 (assets/problems/workbooks.json).
class Workbook {
  final String id;
  final String title;
  final String course;
  final String level;
  final String desc;
  final List<String> problemIds;

  /// 이 교재에 든 개념 페이지 id (읽는 순서). 문제와 같은 목차 안에 섞여 나온다.
  final List<String> conceptIds;

  /// 시리즈 이름 (예: FLOW TYPE) — such workbooks may mix several courses.
  final String series;

  /// 커리큘럼 단계: 개념 | 유형 | 기출 | N제 | 모의고사 (없으면 level 로 짐작).
  final String stage;

  /// 범위 (예: 수학Ⅰ, 공통수학1, 역학) — 같은 과목 안에서 다시 나눌 때.
  final String scope;

  /// 만든 곳 (예: LAST30 ITEM LAB).
  final String publisher;

  /// 어느 학교 수업에 맞춘 판인지 (예: ['인하대']). 비면 일반판.
  /// 교재를 숨기는 데 쓰지 않는다 — 추천 순서와 "한양대 코스" 같은 바로가기에만 쓴다 (lib/core/subject_book.dart).
  final List<String> schools;

  /// 과목 책 id. 같은 값의 문제집들(개념 · N제 · 모의고사)은 1권·2권으로 된 책 한 권으로 보인다. 비면 예전처럼 따로.
  final String book;

  /// 과목 책의 이름 (비면 첫 문제집 이름).
  final String bookTitle;

  /// 시험 시간(분): 목차(문항의 section) → 분. 빈 이름은 문제집 전체. 인적성처럼 영역마다 시간이 정해진 시험에 적는다.
  final Map<String, int> minutes;

  /// '시험처럼 풀기' 의 제한시간. 정해진 시간이 없으면 한 문항에 3분.
  static int limitMs(int? minutes, int problems) => (minutes ?? problems * 3) * 60000;

  /// 문제집 전체를 한 번에 풀 때의 시간(분). 정해지지 않았으면 null.
  int? get totalMinutes =>
      minutes[''] ?? (minutes.isEmpty ? null : minutes.values.fold<int>(0, (a, b) => a + b));

  const Workbook({
    required this.id,
    required this.title,
    required this.course,
    this.level = '기본',
    this.desc = '',
    this.problemIds = const <String>[],
    this.conceptIds = const <String>[],
    this.series = '',
    this.stage = '개념',
    this.scope = '',
    this.publisher = '',
    this.schools = const <String>[],
    this.book = '',
    this.bookTitle = '',
    this.minutes = const <String, int>{},
  });

  int get stageIndex {
    final i = kWorkbookStages.indexOf(stage);
    return i < 0 ? kWorkbookStages.length : i;
  }

  factory Workbook.fromJson(Map<String, dynamic> j) {
    final level = _str(j['level'], '기본');
    final stage = _str(j['stage']);
    return Workbook(
      id: _str(j['id']),
      title: _str(j['title']),
      course: _str(j['course']),
      level: level,
      desc: _str(j['desc']),
      problemIds: _strList(j['problems']),
      conceptIds: _strList(j['concepts']),
      series: _str(j['series']),
      stage: kWorkbookStages.contains(stage) ? stage : _stageFromLevel(level),
      scope: _str(j['scope']),
      publisher: _str(j['publisher']),
      schools: _strList(j['schools']),
      book: _str(j['book']).trim(),
      bookTitle: _str(j['bookTitle']).trim(),
      minutes: {
        for (final e in (_map(j['minutes']) ?? const <String, dynamic>{}).entries)
          if ((_int(e.value) ?? 0) > 0) e.key.trim(): _int(e.value)!,
      },
    );
  }

  Workbook copyWith({List<String>? schools, String? book, String? bookTitle}) => Workbook(
        id: id,
        title: title,
        course: course,
        level: level,
        desc: desc,
        problemIds: problemIds,
        conceptIds: conceptIds,
        series: series,
        stage: stage,
        scope: scope,
        publisher: publisher,
        schools: schools ?? this.schools,
        book: book ?? this.book,
        bookTitle: bookTitle ?? this.bookTitle,
        minutes: minutes,
      );

  static List<Workbook> listFromJson(Object? decoded) {
    final m = _map(decoded);
    final raw = m == null ? decoded : m['workbooks'];
    final out = <Workbook>[];
    if (raw is List) {
      for (final e in raw) {
        final w = _map(e);
        if (w != null) out.add(Workbook.fromJson(w));
      }
    }
    return out;
  }
}
