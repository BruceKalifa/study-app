import 'dart:ui' show FontFeature;

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'school_look.dart';

/// 앱 이름 — 바꿀 때는 여기와 tools/patch_android.sh 의 android:label 을 함께 고친다.
const String kAppName = 'Solvit';

/// 앱이 쓰는 서버. 학생·선생님이 주소를 입력할 일이 없게 여기서 정한다
/// (바꾸려면: 서버를 옮길 때 이 줄만 고치고 다시 배포하면 된다).
/// 무한 풀기 (내 교재·과목·단원·약점 유형을 끝없이 풀기). 지금은 숨겨 둠 — 나중에 쓸 때 true 로 바꾸면 진입점이 다시 나온다.
/// 코드(SolveScreen.endless, AppState.nextEndless)는 그대로 있다.
const bool kEndlessEnabled = false;

const String kDefaultServer = 'https://desktop-4e40r79.tail6b2110.ts.net:8443';

/// 예전에 쓰던 서버. 기기에 이 주소가 저장돼 있으면 [kDefaultServer] 로 바꿔 쓴다 (서버를 옮길 때 옛 주소를 여기에 더한다).
const kOldServers = ['pulinote-server.onrender.com'];
String currentServer(String saved) => kOldServers.contains(Uri.tryParse(saved.trim())?.host) ? kDefaultServer : saved;

/// 디자인 기준 — 부드럽고 조용하게 (Une, 2026-12-27: "딱딱하지 않게, 부드럽고 세련되게").
/// 구분은 상자와 진한 줄이 아니라 **여백과 옅은 색 면**으로 한다. 색 면([AppColors.panel])은 한 화면에 하나, 지금 할 일에만.
/// 글꼴은 고딕 한 가지. 명조는 로고와 문제 본문에만. 파랑은 누르는 것·지금 할 일에만.
/// 쓰지 않는 것: 카드 격자, 카드 안의 카드, 알약 딱지, 색 점, 아이콘 타일, 그라데이션, 큰 숫자 통계판, 장식 아이콘.
class AppColors {
  static const paper = Color(0xFFFFFFFF);
  static const paperDeep = Color(0xFFF4F6F9);
  static const surface = Color(0xFFFFFFFF);
  static const sheet = Color(0xFFFDFEFC);
  static const line = Color(0xFFECEFF2);
  static const lineStrong = Color(0xFFCDD3DA);

  /// 지금 할 일 하나를 받쳐 주는 옅은 면 (한 화면에 하나).
  static const panel = Color(0xFFF4F7FC);

  /// 모눈 (계산지 격자)
  static const grid = Color(0xFFEDF0F3);

  static const ink = Color(0xFF252B33);
  static const inkSoft = Color(0xFF56606C);
  static const inkMuted = Color(0xFF6F7985);

  /// 설계도 파랑 — 주요 동작·진행 (흰 글자가 올라간다)
  static const accent = Color(0xFF2B59C3);
  static const accentSoft = Color(0xFFEEF3FD);
  static const blue = Color(0xFF2B59C3);
  static const blueSoft = Color(0xFFEEF3FD);

  /// 형광펜 — 선택된 것·오늘 할 것 밑줄. 배경으로만 쓰고 위에는 흑연 글자.
  static const highlight = Color(0xFFFFE45C);
  static const highlightSoft = Color(0xFFFFF6BF);

  static const correct = Color(0xFF16956A);
  static const correctSoft = Color(0xFFDDF3E9);
  static const wrong = Color(0xFFE0443F);
  static const wrongSoft = Color(0xFFFCE3E2);
  static const review = Color(0xFFC77D0A);
  static const reviewSoft = Color(0xFFFCEFD6);

  static const rail = Color(0xFF1C2126);

  /// 어두운 바탕 위 로고의 파랑 (accent 는 묻혀서 밝게)
  static const logoOnDark = Color(0xFF8FB2FF);

  /// 숫자는 고정폭 (진도·시간이 바뀔 때 글자가 흔들리지 않게)
  static const tabular = [FontFeature.tabularFigures()];
}

/// 글자 기준. 화면마다 크기·굵기를 새로 정하지 말고 여기 것을 쓴다.
class AppText {
  static const _t = AppColors.tabular;

  /// 화면 제목·책 제목. 한 화면에 한 번.
  static const title =
      TextStyle(fontSize: 28, height: 1.35, fontWeight: FontWeight.w600, letterSpacing: -0.8, color: AppColors.ink);

  /// 폰처럼 좁은 화면의 제목.
  static const titleSmall =
      TextStyle(fontSize: 24, height: 1.35, fontWeight: FontWeight.w600, letterSpacing: -0.6, color: AppColors.ink);

  /// 구획 이름.
  static const section =
      TextStyle(fontSize: 18, height: 1.4, fontWeight: FontWeight.w600, letterSpacing: -0.4, color: AppColors.ink);

  /// 줄의 본문.
  static const row = TextStyle(
      fontSize: 16.5, height: 1.5, fontWeight: FontWeight.w500, letterSpacing: -0.3, color: AppColors.ink, fontFeatures: _t);

  /// 설명·날짜·보조 글.
  static const note = TextStyle(
      fontSize: 14, height: 1.55, fontWeight: FontWeight.w400, letterSpacing: -0.2, color: AppColors.inkMuted, fontFeatures: _t);
}

class AppTheme {
  static const String font = 'Pretendard';

  /// Exam-paper body face (나눔명조, OFL).
  static const String serif = 'NanumMyeongjo';

  /// TeX 원문 교재의 본문 글꼴 (Noto Serif KR, OFL) — texStyle 문항.
  static const String texSerif = 'NotoSerifKR';

  /// 교재 머리표 색 (원문 definecolor{accent}{RGB}{217,119,87}, faintgray 150,148,140).
  static const Color texAccent = Color(0xFFD97757);
  static const Color texFaint = Color(0xFF96948C);

  /// 버튼·입력 칸.
  static const double radius = 14;

  /// 지금 할 일을 받치는 옅은 면, 대화 상자, 아래에서 올라오는 판.
  static const double radiusLarge = 20;

  /// 누르는 줄, 고른 메뉴의 옅은 바탕.
  static const double radiusSmall = 10;

  static final Map<SchoolLook, ThemeData> _made = {};

  /// [look] 는 학교 색 묶음 (lib/app/school_look.dart). 버튼·고른 것의 색만 달라진다.
  static ThemeData light([SchoolLook look = SchoolLook.base]) => _made[look] ??= _light(look);

  static ThemeData _light(SchoolLook look) {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.ink,
      brightness: Brightness.light,
    ).copyWith(
      primary: AppColors.ink,
      onPrimary: Colors.white,
      secondary: look.accent,
      onSecondary: Colors.white,
      surface: AppColors.surface,
      onSurface: AppColors.ink,
      error: AppColors.wrong,
      outline: AppColors.line,
      outlineVariant: AppColors.line,
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: font,
      scaffoldBackgroundColor: AppColors.paper,
      splashFactory: InkRipple.splashFactory,
      splashColor: const Color(0x0A1C2126),
      highlightColor: const Color(0x0A1C2126),
      visualDensity: VisualDensity.standard,
    );
    final t = base.textTheme.apply(bodyColor: AppColors.ink, displayColor: AppColors.ink, fontFamily: font);
    return base.copyWith(
      extensions: [look],
      textTheme: t.copyWith(
        displaySmall: t.displaySmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -1),
        headlineMedium: t.headlineMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.8),
        headlineSmall: t.headlineSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.6),
        titleLarge: t.titleLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.4),
        titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.2),
        titleSmall: t.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        bodyLarge: t.bodyLarge?.copyWith(height: 1.55),
        bodyMedium: t.bodyMedium?.copyWith(height: 1.5, color: AppColors.ink),
        labelLarge: t.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: _IosPageTransitionsBuilder(),
      }),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.paper,
        foregroundColor: AppColors.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
            fontFamily: font, fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.ink, letterSpacing: -0.5),
      ),
      cardTheme: CardThemeData(
        color: AppColors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        // 카드는 테두리 없는 구획이다 (여백으로 나눈다)
        shape: const RoundedRectangleBorder(),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: AppColors.surface,
          foregroundColor: AppColors.inkSoft,
          selectedBackgroundColor: look.picked,
          selectedForegroundColor: Colors.white,
          side: const BorderSide(color: AppColors.line),
          textStyle: const TextStyle(fontFamily: font, fontSize: 14.5, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: look.accent,
          foregroundColor: Colors.white,
          minimumSize: const Size(64, 52),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
          textStyle: const TextStyle(fontFamily: font, fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.ink,
          minimumSize: const Size(64, 52),
          side: BorderSide.none,
          backgroundColor: AppColors.paperDeep,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
          textStyle: const TextStyle(fontFamily: font, fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.ink,
          textStyle: const TextStyle(fontFamily: font, fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: AppColors.surface,
        selectedColor: AppColors.ink,
        side: const BorderSide(color: AppColors.line),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        labelStyle: const TextStyle(fontFamily: font, fontWeight: FontWeight.w600, color: AppColors.ink),
        secondaryLabelStyle: const TextStyle(fontFamily: font, fontWeight: FontWeight.w600, color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
        showCheckmark: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.paperDeep,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide(color: look.accent, width: 1.4),
        ),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.line, thickness: 1, space: 1),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.ink,
        contentTextStyle: const TextStyle(fontFamily: font, color: Colors.white, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.ink : AppColors.lineStrong),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      sliderTheme: base.sliderTheme.copyWith(
        activeTrackColor: AppColors.ink,
        thumbColor: AppColors.ink,
        inactiveTrackColor: AppColors.line,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusLarge)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
        textStyle: const TextStyle(fontFamily: font, color: AppColors.ink, fontWeight: FontWeight.w600),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(radiusLarge))),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(radius)),
        textStyle: const TextStyle(fontFamily: font, color: Colors.white, fontSize: 13),
      ),
    );
  }
}

/// Small helpers used across screens.
class Gap extends StatelessWidget {
  const Gap(this.size, {super.key});
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(width: size, height: size);
}

Color subjectColor(int argb) => Color(argb);

/// Display label for a multiple-choice answer.
String circled(int n) => n <= 0 ? '-' : '$n번';

String fmtDuration(int ms) {
  final s = (ms / 1000).round();
  final m = s ~/ 60;
  final r = s % 60;
  if (m >= 60) return '${m ~/ 60}시간 ${m % 60}분';
  if (m > 0) return '$m분 ${r.toString().padLeft(2, '0')}초';
  return '$r초';
}

String fmtClock(int ms) {
  final s = ms ~/ 1000;
  return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
}

String fmtDate(int epochMs, {bool withTime = true}) {
  final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final date = '${d.month}월 ${d.day}일';
  if (!withTime) return date;
  final h = d.hour, m = d.minute.toString().padLeft(2, '0');
  final ap = h < 12 ? '오전' : '오후';
  final hh = h % 12 == 0 ? 12 : h % 12;
  return '$date $ap $hh:$m';
}

String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// iOS 기본 화면 넘김. 다만 왼쪽 끝을 밀어 뒤로 가는 동작은 손가락만 받는다 —
/// 개념 책 왼쪽 끝에서 펜으로 쓰기 시작하면 필기 대신 화면이 넘어가 버린다.
class _IosPageTransitionsBuilder extends CupertinoPageTransitionsBuilder {
  const _IosPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      super.buildTransitions<T>(
        route,
        context,
        animation,
        secondaryAnimation,
        Stack(fit: StackFit.passthrough, children: [
          child,
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: 20 + MediaQuery.paddingOf(context).left,
            child: RawGestureDetector(
              behavior: HitTestBehavior.translucent,
              excludeFromSemantics: true,
              gestures: {
                // 닿자마자 가져가 뒤로 가기가 시작되지 않게 한다 (필기는 Listener 로 받으므로 영향이 없다)
                EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                    () => EagerGestureRecognizer(
                        supportedDevices: const {PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus}),
                    (_) {}),
              },
            ),
          ),
        ]),
      );
}
