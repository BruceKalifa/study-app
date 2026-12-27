import 'package:flutter/material.dart';

import '../core/problem.dart' show isUniversity, kUnivGeneric;
import 'app_state.dart';
import 'theme.dart';

/// 학교마다 다른 색 묶음. 옆 메뉴, 이어서 풀기 면, 채운 버튼, 진행 줄, 고른 탭이 이것을 읽는다.
///
/// 학교 상징색을 그대로 쓰지 않고 앱에 맞게 다듬었다: 강조색은 흰 글자를 얹어도, 옅은 면 위의 글자로 써도 명암비 4.5 이상.
/// 빨강 계열은 오답 빨강([AppColors.wrong])과 헷갈리지 않게 버건디로 어둡게, 초록 계열은 정답 초록보다 어둡게.
/// 정답·오답·주의·펜 색과 문제지는 학교와 상관없이 늘 같다. 학교 로고·교표·마스코트는 쓰지 않는다.
///
/// 학교를 더하거나 고치려면 아래 [_schools] 만 바꾼다. 상징색을 학교 페이지에서 확인한 학교만 넣고, 나머지는 [base].
@immutable
class SchoolLook extends ThemeExtension<SchoolLook> {
  const SchoolLook(this.accent,
      {required this.soft, required this.menu, required this.selected, Color? picked})
      : picked = picked ?? accent;

  /// 채운 버튼 바탕, 진행 줄, 지금 할 줄의 글자.
  final Color accent;

  /// 이어서 풀기 면 ([FocusPanel]). 학교 이름 상자의 바탕으로도 쓴다.
  final Color soft;

  /// 메뉴 바탕의 옅은 물듦.
  final Color menu;

  /// 고른 메뉴·탭의 바탕.
  final Color selected;

  /// 고른 메뉴·탭의 글자, 체크.
  final Color picked;

  /// 솔빗 기본 파랑: 학교를 안 고른 사람, 선생님, 로그인 전, 상징색을 확인하지 못한 학교.
  static const base = SchoolLook(AppColors.accent,
      soft: AppColors.panel, menu: AppColors.paper, selected: AppColors.paperDeep, picked: AppColors.ink);

  static SchoolLook of(BuildContext context) => Theme.of(context).extension<SchoolLook>() ?? base;

  /// 그 학교의 색. 바탕 [soft] 위에 글자 [accent] 를 얹을 수 있다.
  static SchoolLook forSchool(String school) => _schools[school] ?? base;

  /// 고른 학년·과정 가운데 첫 학교의 색.
  static SchoolLook forGrades(Iterable<String> grades) => forSchool(schoolOf(grades));

  /// 고른 것 가운데 첫 학교 이름 (없으면 '').
  static String schoolOf(Iterable<String> grades) =>
      grades.firstWhere((g) => isUniversity(g) && g != kUnivGeneric, orElse: () => '');

  /// 지금 쓰는 사람의 색. 가입·설정에서 아직 저장하기 전의 [grades] 를 주면 그것으로 미리 본다.
  static SchoolLook forApp(AppState app, {Iterable<String>? grades}) {
    if (app.isTeacher || !app.settings.schoolColors) return base;
    if (grades != null) return forGrades(grades);
    return app.needsWelcome || app.needsOnboarding ? base : forGrades(app.learner.grades);
  }

  /// 이름 옆 [] 는 근거: [값] 학교가 색 값을 적어 둔 것, [이름] 색 이름은 학교가 적고 값은 그 쪽의 그림에서 읽은 것,
  /// [그림] 학교 UI 쪽의 심벌 그림에서만 읽은 것. 확인 2026-12-28.
  /// 확인하지 못해 기본 파랑인 학교: 동국대, 한국항공대, DGIST.
  static const _schools = <String, SchoolLook>{
    // [값] Hanyang Blue #1D2475. https://it.hanyang.ac.kr/-21
    '한양대': SchoolLook(Color(0xFF222C7D), soft: Color(0xFFF0F4FE), menu: Color(0xFFF9FAFF), selected: Color(0xFFE8EDFF)),
    // [값] SNU Blue Pantone 2748C, SNU Beige 453C. https://identity.snu.ac.kr/color/1
    '서울대': SchoolLook(Color(0xFF1B2887), soft: Color(0xFFF5F5E8), menu: Color(0xFFFBFBF6), selected: Color(0xFFF0EFD9)),
    // [값] 연세블루, PANTONE 281C. https://www.yonsei.ac.kr/sc/339/subview.do
    '연세대': SchoolLook(Color(0xFF003477), soft: Color(0xFFEEF5FE), menu: Color(0xFFF8FBFF), selected: Color(0xFFE4EFFE)),
    // [값] Crimson, PANTONE 202C. https://www.korea.ac.kr/ko/378/subview.do
    '고려대': SchoolLook(Color(0xFF781C2F), soft: Color(0xFFFBF1F2), menu: Color(0xFFFDF9F9), selected: Color(0xFFFBE9EA)),
    // [값] 서강 카디널 PANTONE 1805C·704C. https://www.sogang.ac.kr/intro/symbol/data/Sogang_UI_renewal.pdf
    '서강대': SchoolLook(Color(0xFF721B24), soft: Color(0xFFFBF1F1), menu: Color(0xFFFDF9F9), selected: Color(0xFFFBE9E8)),
    // [값] Pantone 541C, 367C. https://www.skku.edu/skku/about/symbol/symbol_01.do
    '성균관대': SchoolLook(Color(0xFF13366D), soft: Color(0xFFF0F7EB), menu: Color(0xFFF9FBF7), selected: Color(0xFFE7F2DD)),
    // [값] CAU BLUE 2945C. https://www.cau.ac.kr/cms/FR_CON/index.do?MENU_ID=230
    '중앙대': SchoolLook(Color(0xFF2155A4), soft: Color(0xFFEEF5FE), menu: Color(0xFFF8FBFF), selected: Color(0xFFE4EFFE)),
    // [그림] 심벌의 짙은 빨강. https://www.khu.ac.kr/kor/user/contents/view.do?menuNo=200028
    '경희대': SchoolLook(Color(0xFF7A1F25), soft: Color(0xFFFBF1F1), menu: Color(0xFFFDF9F9), selected: Color(0xFFFBE9E8)),
    // [값] 청록 Pantone 315C. https://www.hufs.ac.kr/hufs/11128/subview.do
    '한국외대': SchoolLook(Color(0xFF016D79), soft: Color(0xFFEAF7F9), menu: Color(0xFFF6FCFC), selected: Color(0xFFDBF3F7)),
    // [값] UOS Signature Blue, Emerald. https://www.uos.ac.kr/kor/html/auos/symbol/ui/ui3.do?identified=anonymous
    '서울시립대': SchoolLook(Color(0xFF014296), soft: Color(0xFFEBF8F4), menu: Color(0xFFF6FCFA), selected: Color(0xFFDDF4ED)),
    // [이름] 헤리티지 그린 (값은 그림에서). https://www.konkuk.ac.kr/konkuk/2109/subview.do
    '건국대': SchoolLook(Color(0xFF045D35), soft: Color(0xFFEDF7F0), menu: Color(0xFFF7FCF9), selected: Color(0xFFE1F3E7)),
    // [값] Hongik Medium Blue #1833DB. https://www.hongik.ac.kr/kr/introduction/color.do
    '홍익대': SchoolLook(Color(0xFF2847CE), soft: Color(0xFFF0F4FE), menu: Color(0xFFF9FAFF), selected: Color(0xFFE6EEFF)),
    // [값] KMU Blue 2728C, Sky Blue. https://www.kookmin.ac.kr/comm/menu/user/0a4f7cf187cc3164678352bc3f4575b3/content/index.do
    '국민대': SchoolLook(Color(0xFF004F9F), soft: Color(0xFFEBF6FC), menu: Color(0xFFF7FBFE), selected: Color(0xFFDDF1FD)),
    // [값] Pantone 308, 3135, 325. https://ssu.ac.kr/학교소개/학교상징/ui/전용-색상/
    '숭실대': SchoolLook(Color(0xFF046D91), soft: Color(0xFFEAF7F7), menu: Color(0xFFF6FCFB), selected: Color(0xFFDBF4F3)),
    // [그림] 교표의 진홍. https://www.sejong.ac.kr/kor/intro/ui-guide.do
    '세종대': SchoolLook(Color(0xFF891F30), soft: Color(0xFFFBF1F1), menu: Color(0xFFFDF9F9), selected: Color(0xFFFBE9E9)),
    // [그림] UI의 파랑. https://www.dankook.ac.kr/web/kor/dku_ui
    '단국대': SchoolLook(Color(0xFF00529C), soft: Color(0xFFEEF5FE), menu: Color(0xFFF8FBFF), selected: Color(0xFFE3EFFE)),
    // [이름] KwangWoon Brown (값은 그림에서). https://www.kw.ac.kr/ko/life/symbol01.jsp
    '광운대': SchoolLook(Color(0xFF6B2D19), soft: Color(0xFFFBF2EF), menu: Color(0xFFFDF9F8), selected: Color(0xFFFAEAE5)),
    // [이름] 청색 (값은 그림에서). https://www.mju.ac.kr/mjukr/328/subview.do
    '명지대': SchoolLook(Color(0xFF08366F), soft: Color(0xFFECF6FD), menu: Color(0xFFF7FBFE), selected: Color(0xFFDFF1FE)),
    // [값] SM Blue #0E207F, SM Gold. https://www.smu.ac.kr/kor/intro/uiColor.do
    '상명대': SchoolLook(Color(0xFF142988), soft: Color(0xFFFBF3E8), menu: Color(0xFFFDFAF5), selected: Color(0xFFF9ECD8)),
    // [값] 가톨릭 블루·골드 (색상표 그림). https://www.catholic.ac.kr/ko/about/signiture.do
    '가톨릭대': SchoolLook(Color(0xFF0C2E87), soft: Color(0xFFFBF3E8), menu: Color(0xFFFDFAF5), selected: Color(0xFFFAEBD8)),
    // [값] Ewha Green 336C, Yellow Green. https://www.ewha.ac.kr/ewha/intro/ui-si04.do
    '이화여대': SchoolLook(Color(0xFF034A2E), soft: Color(0xFFF4F6E9), menu: Color(0xFFFAFBF6), selected: Color(0xFFEDF1DA)),
    // [값] Royal Blue 287C, Light Blue 285C. https://www.sookmyung.ac.kr/kr/intro/ui.do
    '숙명여대': SchoolLook(Color(0xFF003087), soft: Color(0xFFEDF5FE), menu: Color(0xFFF8FBFE), selected: Color(0xFFE3EFFE)),
    // [그림] 심벌의 남색. https://www.seoultech.ac.kr/intro/symbol/logo/symbol
    '서울과기대': SchoolLook(Color(0xFF193175), soft: Color(0xFFEFF4FE), menu: Color(0xFFF8FAFF), selected: Color(0xFFE6EEFF)),
    // [값] #005BAC, #00AFEC. https://www.inha.ac.kr/kr/1828/subview.do
    '인하대': SchoolLook(Color(0xFF005BAC), soft: Color(0xFFEBF6FC), menu: Color(0xFFF7FBFE), selected: Color(0xFFDDF1FD)),
    // [값] INU Blue·Yellow. https://www.inu.ac.kr/inu/728/subview.do
    '인천대': SchoolLook(Color(0xFF01499B), soft: Color(0xFFFBF3E8), menu: Color(0xFFFDFAF5), selected: Color(0xFFFAECD8)),
    // [값] AJOU BLUE 285, YELLOW 137. https://ajou.ac.kr/kr/intro/uiapplication01.do
    '아주대': SchoolLook(Color(0xFF0265B1), soft: Color(0xFFFAF2ED), menu: Color(0xFFFDFAF7), selected: Color(0xFFF8EBE1)),
    // [값] Gachon Blue·Light Blue (색상표 그림). https://www.gachon.ac.kr/pr/1459/subview.do
    '가천대': SchoolLook(Color(0xFF004E96), soft: Color(0xFFEBF6FC), menu: Color(0xFFF6FBFE), selected: Color(0xFFDDF2FC)),
    // [값] TU BLUE #1758A8, TU MINT #01B3CD. https://www.tukorea.ac.kr/tukorea/8199/subview.do
    '한국공학대': SchoolLook(Color(0xFF1758A8), soft: Color(0xFFEAF7FA), menu: Color(0xFFF6FCFD), selected: Color(0xFFDBF3F8)),
    // [값] 오렌지 M40~75 Y100. https://www.koreatech.ac.kr/menu.es?mid=a10101030100
    '한국기술교육대': SchoolLook(Color(0xFF8C400F), soft: Color(0xFFFBF2EE), menu: Color(0xFFFDFAF8), selected: Color(0xFFFAEAE3)),
    // [그림] 로고의 파랑. https://www.kaist.ac.kr/kr/html/kaist/010401.html
    'KAIST': SchoolLook(Color(0xFF004C98), soft: Color(0xFFECF6FD), menu: Color(0xFFF7FBFE), selected: Color(0xFFDFF1FE)),
    // [값] POSTECH Red 215C, Orange 130C. https://postech.ac.kr/eng/about/logo.do
    'POSTECH': SchoolLook(Color(0xFF861C4A), soft: Color(0xFFFBF3E8), menu: Color(0xFFFDFAF5), selected: Color(0xFFFAEBD8)),
    // [값] Navy #001B54, Emerald #44C1C4. https://www.unist.ac.kr/unist/introduction/ui.do
    'UNIST': SchoolLook(Color(0xFF14346F), soft: Color(0xFFEAF7F7), menu: Color(0xFFF6FCFC), selected: Color(0xFFDBF4F4)),
    // [값] 대표색 C8 M95 Y100, 회록색. https://www.gist.ac.kr/kr/html/sub01/01030301.html
    'GIST': SchoolLook(Color(0xFF8B2729), soft: Color(0xFFF2F5F3), menu: Color(0xFFF9FBFA), selected: Color(0xFFEAEFEB)),
    // [그림] 심벌의 청색·녹색. https://www.pusan.ac.kr/kor/CMS/Contents/Contents.do?mCode=MN154
    '부산대': SchoolLook(Color(0xFF005BAA), soft: Color(0xFFEDF7EF), menu: Color(0xFFF8FCF8), selected: Color(0xFFE2F3E5)),
    // [값] KNU RED C10 M100 Y100, GRAY. https://www.knu.ac.kr/wbbs/wbbs/contents/index.action?menu_url=intro/about04&menu_idx=194
    '경북대': SchoolLook(Color(0xFF831922), soft: Color(0xFFF6F4F1), menu: Color(0xFFFBFAF9), selected: Color(0xFFF1EDE8)),
    // [값] 녹색 #008535. https://www.jnu.ac.kr/MainIntro/Symbol/jnuUI
    '전남대': SchoolLook(Color(0xFF16632A), soft: Color(0xFFEEF7EF), menu: Color(0xFFF8FCF8), selected: Color(0xFFE3F3E4)),
    // [값] CNU Blue 661C, 금색 871C. https://plus.cnu.ac.kr/html/kr/sub01/sub01_010503.html
    '충남대': SchoolLook(Color(0xFF004098), soft: Color(0xFFF8F4E8), menu: Color(0xFFFCFAF5), selected: Color(0xFFF5EDD8)),
    // [값] CBNU Red 7425C. https://www.chungbuk.ac.kr/www/selectWebSymbol.do?key=594&symbol=1
    '충북대': SchoolLook(Color(0xFF911F43), soft: Color(0xFFFBF1F3), menu: Color(0xFFFDF9FA), selected: Color(0xFFFAE9EB)),
    // [그림] 심벌의 파랑. https://www.jbnu.ac.kr/web/intro/university/sub05.do
    '전북대': SchoolLook(Color(0xFF004386), soft: Color(0xFFEEF5FE), menu: Color(0xFFF8FBFF), selected: Color(0xFFE3EFFE)),
    // [이름] KNU Blue·Orange (값은 그림에서). https://www.kangwon.ac.kr/ko/conts/921/web.do
    '강원대': SchoolLook(Color(0xFF1E50A3), soft: Color(0xFFFBF2EE), menu: Color(0xFFFDFAF8), selected: Color(0xFFFAEAE3)),
    // [이름] 에메랄드 블루 (값은 그림에서). https://www.gnu.ac.kr/main/cm/cntnts/cntntsView.do?mi=13278&cntntsId=6225
    '경상국립대': SchoolLook(Color(0xFF006E9F), soft: Color(0xFFECF6FD), menu: Color(0xFFF7FBFE), selected: Color(0xFFDFF1FE)),
    // [이름] Navy Blue·Sky Blue (값은 그림에서). https://www.pknu.ac.kr/main/46
    '부경대': SchoolLook(Color(0xFF003876), soft: Color(0xFFEBF6FD), menu: Color(0xFFF7FBFE), selected: Color(0xFFDEF1FD)),
    // [이름] 청색 (값은 그림에서). https://www.ulsan.ac.kr/kor/CMS/Contents/Contents.do?mCode=MN027
    '울산대': SchoolLook(Color(0xFF0053A4), soft: Color(0xFFEEF5FE), menu: Color(0xFFF8FBFF), selected: Color(0xFFE3EFFE)),
  };

  /// 고유 색이 있는 학교 이름들.
  static Iterable<String> get known => _schools.keys;

  @override
  SchoolLook copyWith({Color? accent, Color? soft, Color? menu, Color? selected, Color? picked}) => SchoolLook(
      accent ?? this.accent,
      soft: soft ?? this.soft,
      menu: menu ?? this.menu,
      selected: selected ?? this.selected,
      picked: picked ?? this.picked);

  @override
  SchoolLook lerp(SchoolLook? other, double t) => other == null
      ? this
      : SchoolLook(Color.lerp(accent, other.accent, t)!,
          soft: Color.lerp(soft, other.soft, t)!,
          menu: Color.lerp(menu, other.menu, t)!,
          selected: Color.lerp(selected, other.selected, t)!,
          picked: Color.lerp(picked, other.picked, t)!);
}

/// 아직 저장하기 전에 고른 학교를 미리 보여 준다 (가입, 학습 설정). 색은 부드럽게 바뀐다.
class SchoolLookPreview extends StatelessWidget {
  const SchoolLookPreview({super.key, required this.grades, required this.child});
  final List<String> grades;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedTheme(
        data: AppTheme.light(SchoolLook.forApp(AppScope.of(context), grades: grades)),
        duration: kSchoolLookFade,
        child: child,
      );
}

const kSchoolLookFade = Duration(milliseconds: 200);
