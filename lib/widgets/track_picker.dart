import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';

import '../app/school_look.dart';
import '../core/problem.dart';
import 'common.dart';

/// 가입·온보딩의 "과정" 고르기. 대학생 · 취준 · 편입 (예전 가입자는 고른 고등 과정도 그대로 보인다).
/// '대학생' 을 고르면 아래에 학교 고르는 칸이 나오고, 고른 학교 이름이 학년 값이 된다 (목록에 없으면 '대학생').
class TrackPicker extends StatelessWidget {
  const TrackPicker({
    super.key,
    required this.grades,
    required this.onChanged,
    this.allowed,
    this.keyPrefix = 'grade',
  });

  /// 지금 고른 학년 값 (학교 이름 포함). 이 목록을 직접 고친 뒤 [onChanged] 를 부른다.
  final List<String> grades;
  final VoidCallback onChanged;

  /// 추천코드가 허용하는 학년 값 (null 이면 새 가입 과정 전부).
  final List<String>? allowed;
  final String keyPrefix;

  List<String> get _schools {
    final a = allowed;
    if (a == null) return kUniversities;
    return [for (final u in kUniversities) if (a.contains(u)) u];
  }

  bool get _genericOk => allowed == null || allowed!.contains(kUnivGeneric);

  /// 테스트용: 고등 과정도 보이게 (고등 교재로 된 옛 시험 자료를 쓰는 테스트).
  @visibleForTesting
  static bool showLegacyTracks = false;

  /// 줄로 보일 과정: 학교들은 '대학생' 한 줄로 묶는다.
  List<String> get _tracks {
    final base = allowed ?? (showLegacyTracks ? kGrades : kSignupTracks);
    final out = <String>[];
    void add(String g) {
      final t = isUniversity(g) ? kUnivGeneric : g;
      if (!out.contains(t)) out.add(t);
    }

    for (final g in base) {
      add(g);
    }
    // 예전에 고른 과정(고1·N수 …)은 계속 보여서 뺄 수 있게
    for (final g in grades) {
      add(g);
    }
    return out;
  }

  bool _selected(String t) => t == kUnivGeneric ? grades.any(isUniversity) : grades.contains(t);

  void _toggle(String t) {
    if (t == kUnivGeneric) {
      if (grades.any(isUniversity)) {
        grades.removeWhere(isUniversity);
      } else {
        final s = _schools;
        grades.add(s.length == 1 ? s.first : kUnivGeneric);
      }
    } else if (!grades.remove(t)) {
      grades.add(t);
    }
    onChanged();
  }

  void _pickSchool(String school) {
    final i = grades.indexWhere(isUniversity);
    if (i >= 0) {
      grades[i] = school;
    } else {
      grades.add(school);
    }
    grades.removeWhere((g) => isUniversity(g) && g != school);
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final univ = grades.where(isUniversity).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final t in _tracks)
        PickRow(
          key: Key('$keyPrefix-$t'),
          label: t,
          selected: _selected(t),
          onTap: () => _toggle(t),
        ),
      if (univ != null) ...[
        const SizedBox(height: 20),
        _SchoolField(
          key: Key('$keyPrefix-school'),
          value: univ,
          schools: _schools,
          allowGeneric: _genericOk,
          onPicked: _pickSchool,
        ),
      ],
    ]);
  }
}

/// 고르는 목록의 한 줄: 차례 줄 그대로 두고, 고른 것만 오른쪽 끝에 가는 체크.
class PickRow extends StatelessWidget {
  const PickRow({super.key, required this.label, this.note, required this.selected, required this.onTap});
  final String label;
  final String? note;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          selected: selected,
          button: true,
          child: LedgerRow(label, note: note, trailing: PickMark(selected), onTap: onTap),
        ),
      );
}

/// 고른 것 표시. 고르지 않았을 때도 같은 자리를 비워 둬 글자가 움직이지 않는다.
class PickMark extends StatelessWidget {
  const PickMark(this.on, {super.key});
  final bool on;

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(dimension: 22, child: on ? Icon(Icons.check, size: 22, color: SchoolLook.of(context).picked) : null);
}

class _SchoolField extends StatelessWidget {
  const _SchoolField(
      {super.key, required this.value, required this.schools, required this.allowGeneric, required this.onPicked});
  final String value;
  final List<String> schools;
  final bool allowGeneric;
  final ValueChanged<String> onPicked;

  @override
  Widget build(BuildContext context) {
    final shown = value == kUnivGeneric ? '' : value;
    return Autocomplete<String>(
      key: ValueKey('school-$value'),
      initialValue: TextEditingValue(text: shown),
      optionsBuilder: (v) {
        // 고른 학교가 적혀 있을 때는 목록을 모두 보여 준다. 찾는 이름이 없으면 "목록에 없는 학교" 만 남는다
        final q = v.text.trim() == shown ? '' : v.text;
        final hits = searchUniversities(schools, q);
        return [...hits, if (allowGeneric && (hits.isEmpty || q.trim().isEmpty)) kUnivGeneric];
      },
      optionsMaxHeight: 320,
      displayStringForOption: (o) => o == kUnivGeneric ? '목록에 없는 학교' : o,
      onSelected: onPicked,
      fieldViewBuilder: (context, ctrl, focus, onSubmit) => TextField(
        controller: ctrl,
        focusNode: focus,
        // 다시 누르면 적힌 이름을 통째로 골라 바로 새로 적게 한다
        onTap: () => ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length),
        decoration: InputDecoration(
          labelText: '학교',
          hintText: '학교 이름',
          helperText: value == kUnivGeneric
              ? (allowGeneric ? '목록에 없으면 "목록에 없는 학교"를 고르세요 (모든 대학 공통 교재가 보여요)' : '학교를 골라 주세요')
              : '모든 대학 공통 교재가 보이고, $value 맞춤 교재가 있으면 함께 보여요',
          helperMaxLines: 2,
        ),
        onSubmitted: (t) {
          final hit = searchUniversities(schools, t).firstOrNull;
          if (hit != null && t.trim().isNotEmpty) onPicked(hit);
          onSubmit();
        },
      ),
    );
  }
}
