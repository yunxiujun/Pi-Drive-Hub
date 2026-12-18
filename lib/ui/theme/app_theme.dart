/// 精致桌面 UI 主题体系：
/// 融合《精致桌面 UI 与交互动效实战指南》与《日屿待办 + T3 Code》中性灰/深蓝锚点色板，
/// 提供浅色/深色双套精细表面层级、真实多字重排版与全局减少动态控制。
library;

import 'package:flutter/material.dart';

/// 桌面字体族（离线内置 Inter 400–700 西文/数字 + MiSans Regular 中文 + Consolas 等宽）。
class AppFonts {
  AppFonts._();

  static const String uiFamily = 'Inter';
  static const List<String> uiFallback = [
    'MiSans',
    'Segoe UI',
    'Microsoft YaHei UI',
    'PingFang SC',
    'Noto Sans CJK SC',
  ];

  static const String monoFamily = 'Consolas';
  static const List<String> monoFallback = [
    'MiSans',
    'Cascadia Mono',
    'Microsoft YaHei UI',
  ];

  /// 等宽数字特性（防止速度、大小、计数和百分比跳动）。
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];
}

/// 统一动效常量（尊重系统及应用内「减少动态效果」设置）。
class AppMotion {
  AppMotion._();

  static const Curve easeOut = Cubic(0.2, 0.8, 0.2, 1.0);
  static const Curve easeIn = Cubic(0.4, 0.0, 1.0, 1.0);

  static bool reduced(BuildContext context, {bool appReduceMotion = false}) {
    return appReduceMotion || MediaQuery.disableAnimationsOf(context);
  }

  static Duration duration(
    BuildContext context,
    Duration normal, {
    bool appReduceMotion = false,
  }) {
    return reduced(context, appReduceMotion: appReduceMotion)
        ? Duration.zero
        : normal;
  }

  static const Duration hover = Duration(milliseconds: 120);
  static const Duration press = Duration(milliseconds: 80);
  static const Duration release = Duration(milliseconds: 150);
  static const Duration tabSwitch = Duration(milliseconds: 180);
  static const Duration panel = Duration(milliseconds: 210);
}

/// 语义化表面与交互色板（ThemeExtension）。
class AppPalette extends ThemeExtension<AppPalette> {
  final Color paper;
  final Color surface;
  final Color surfaceSubtle;
  final Color sidebarBg;
  final Color sidebarBorder;
  final Color sidebarText;
  final Color sidebarMuted;
  final Color sidebarHover;
  final Color sidebarSelectedBg;
  final Color sidebarSelectedText;
  final Color ink;
  final Color sub;
  final Color muted;
  final Color edge;
  final Color accent;
  final Color accentHover;
  final Color pale;
  final Color glass;
  final Color glint;
  final Color shadowNear;
  final Color shadowFar;
  final Color success;
  final Color successBg;
  final Color warn;
  final Color warnBg;
  final Color danger;
  final Color dangerBg;

  const AppPalette({
    required this.paper,
    required this.surface,
    required this.surfaceSubtle,
    required this.sidebarBg,
    required this.sidebarBorder,
    required this.sidebarText,
    required this.sidebarMuted,
    required this.sidebarHover,
    required this.sidebarSelectedBg,
    required this.sidebarSelectedText,
    required this.ink,
    required this.sub,
    required this.muted,
    required this.edge,
    required this.accent,
    required this.accentHover,
    required this.pale,
    required this.glass,
    required this.glint,
    required this.shadowNear,
    required this.shadowFar,
    required this.success,
    required this.successBg,
    required this.warn,
    required this.warnBg,
    required this.danger,
    required this.dangerBg,
  });

  static const AppPalette light = AppPalette(
    paper: Color(0xFFF6F7F9),
    surface: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xFFF7F9FC),
    sidebarBg: Color(0xFFF9F9F9),
    sidebarBorder: Color(0xFFDCE4EF),
    sidebarText: Color(0xFF303034),
    sidebarMuted: Color(0xFF71717A),
    sidebarHover: Color(0xFFEAF0F8),
    sidebarSelectedBg: Color(0xFFDFEAFF),
    sidebarSelectedText: Color(0xFF194FAE),
    ink: Color(0xFF182E46),
    sub: Color(0xFF455E78),
    muted: Color(0xFF536981),
    edge: Color(0xFFE0E6EF),
    accent: Color(0xFF2259C9),
    accentHover: Color(0xFF194DB6),
    pale: Color(0xFFEEF4FF),
    glass: Color(0xD9FFFFFF),
    glint: Color(0xC2FFFFFF),
    shadowNear: Color(0x14111B2B),
    shadowFar: Color(0x1A111B2B),
    success: Color(0xFF16795E),
    successBg: Color(0xFFE7F6F1),
    warn: Color(0xFFAB5A13),
    warnBg: Color(0xFFFFF4E6),
    danger: Color(0xFFC32C3C),
    dangerBg: Color(0xFFFDECEF),
  );

  static const AppPalette dark = AppPalette(
    paper: Color(0xFF111316),
    surface: Color(0xFF1C2026),
    surfaceSubtle: Color(0xFF16191F),
    sidebarBg: Color(0xFF15181D),
    sidebarBorder: Color(0xFF282E38),
    sidebarText: Color(0xFFE4E7EC),
    sidebarMuted: Color(0xFF98A2B3),
    sidebarHover: Color(0xFF232934),
    sidebarSelectedBg: Color(0xFF233452),
    sidebarSelectedText: Color(0xFF9BBDFF),
    ink: Color(0xFFF4F5F7),
    sub: Color(0xFFC4CBD6),
    muted: Color(0xFF9CA6B6),
    edge: Color(0xFF323946),
    accent: Color(0xFF7BA7FF),
    accentHover: Color(0xFF9BBDFF),
    pale: Color(0xFF21304A),
    glass: Color(0xD91B1F26),
    glint: Color(0x1FFFFFFF),
    shadowNear: Color(0x38000000),
    shadowFar: Color(0x52000000),
    success: Color(0xFF4CD4A9),
    successBg: Color(0xFF17332A),
    warn: Color(0xFFF2B366),
    warnBg: Color(0xFF362815),
    danger: Color(0xFFF27986),
    dangerBg: Color(0xFF3A1D22),
  );

  static AppPalette of(BuildContext context) {
    return Theme.of(context).extension<AppPalette>() ?? light;
  }

  @override
  AppPalette copyWith({
    Color? paper,
    Color? surface,
    Color? surfaceSubtle,
    Color? sidebarBg,
    Color? sidebarBorder,
    Color? sidebarText,
    Color? sidebarMuted,
    Color? sidebarHover,
    Color? sidebarSelectedBg,
    Color? sidebarSelectedText,
    Color? ink,
    Color? sub,
    Color? muted,
    Color? edge,
    Color? accent,
    Color? accentHover,
    Color? pale,
    Color? glass,
    Color? glint,
    Color? shadowNear,
    Color? shadowFar,
    Color? success,
    Color? successBg,
    Color? warn,
    Color? warnBg,
    Color? danger,
    Color? dangerBg,
  }) {
    return AppPalette(
      paper: paper ?? this.paper,
      surface: surface ?? this.surface,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      sidebarBg: sidebarBg ?? this.sidebarBg,
      sidebarBorder: sidebarBorder ?? this.sidebarBorder,
      sidebarText: sidebarText ?? this.sidebarText,
      sidebarMuted: sidebarMuted ?? this.sidebarMuted,
      sidebarHover: sidebarHover ?? this.sidebarHover,
      sidebarSelectedBg: sidebarSelectedBg ?? this.sidebarSelectedBg,
      sidebarSelectedText: sidebarSelectedText ?? this.sidebarSelectedText,
      ink: ink ?? this.ink,
      sub: sub ?? this.sub,
      muted: muted ?? this.muted,
      edge: edge ?? this.edge,
      accent: accent ?? this.accent,
      accentHover: accentHover ?? this.accentHover,
      pale: pale ?? this.pale,
      glass: glass ?? this.glass,
      glint: glint ?? this.glint,
      shadowNear: shadowNear ?? this.shadowNear,
      shadowFar: shadowFar ?? this.shadowFar,
      success: success ?? this.success,
      successBg: successBg ?? this.successBg,
      warn: warn ?? this.warn,
      warnBg: warnBg ?? this.warnBg,
      danger: danger ?? this.danger,
      dangerBg: dangerBg ?? this.dangerBg,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      paper: Color.lerp(paper, other.paper, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      sidebarBg: Color.lerp(sidebarBg, other.sidebarBg, t)!,
      sidebarBorder: Color.lerp(sidebarBorder, other.sidebarBorder, t)!,
      sidebarText: Color.lerp(sidebarText, other.sidebarText, t)!,
      sidebarMuted: Color.lerp(sidebarMuted, other.sidebarMuted, t)!,
      sidebarHover: Color.lerp(sidebarHover, other.sidebarHover, t)!,
      sidebarSelectedBg:
          Color.lerp(sidebarSelectedBg, other.sidebarSelectedBg, t)!,
      sidebarSelectedText:
          Color.lerp(sidebarSelectedText, other.sidebarSelectedText, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      sub: Color.lerp(sub, other.sub, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      edge: Color.lerp(edge, other.edge, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentHover: Color.lerp(accentHover, other.accentHover, t)!,
      pale: Color.lerp(pale, other.pale, t)!,
      glass: Color.lerp(glass, other.glass, t)!,
      glint: Color.lerp(glint, other.glint, t)!,
      shadowNear: Color.lerp(shadowNear, other.shadowNear, t)!,
      shadowFar: Color.lerp(shadowFar, other.shadowFar, t)!,
      success: Color.lerp(success, other.success, t)!,
      successBg: Color.lerp(successBg, other.successBg, t)!,
      warn: Color.lerp(warn, other.warn, t)!,
      warnBg: Color.lerp(warnBg, other.warnBg, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerBg: Color.lerp(dangerBg, other.dangerBg, t)!,
    );
  }
}

class AppTheme {
  AppTheme._();

  static ThemeData build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final p = isDark ? AppPalette.dark : AppPalette.light;

    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.accent,
      onPrimary: isDark ? const Color(0xFF0A1931) : Colors.white,
      primaryContainer: p.pale,
      onPrimaryContainer: p.sidebarSelectedText,
      secondary: p.sub,
      onSecondary: isDark ? const Color(0xFF111316) : Colors.white,
      secondaryContainer: p.surfaceSubtle,
      onSecondaryContainer: p.ink,
      error: p.danger,
      onError: Colors.white,
      errorContainer: p.dangerBg,
      onErrorContainer: p.danger,
      surface: p.surface,
      onSurface: p.ink,
      onSurfaceVariant: p.muted,
      outline: p.edge,
      outlineVariant: p.edge.withValues(alpha: 0.6),
      shadow: p.shadowFar,
      scrim: Colors.black.withValues(alpha: 0.4),
      inverseSurface: isDark ? AppPalette.light.surface : AppPalette.dark.surface,
      onInverseSurface: isDark ? AppPalette.light.ink : AppPalette.dark.ink,
      inversePrimary: isDark ? AppPalette.light.accent : AppPalette.dark.accent,
    );

    final baseText = TextTheme(
      headlineSmall: TextStyle(
        fontFamily: AppFonts.uiFamily,
        fontFamilyFallback: AppFonts.uiFallback,
        fontSize: 22,
        height: 30 / 22,
        fontWeight: FontWeight.w600,
        color: p.ink,
        letterSpacing: -0.2,
      ),
      titleMedium: TextStyle(
        fontFamily: AppFonts.uiFamily,
        fontFamilyFallback: AppFonts.uiFallback,
        fontSize: 15,
        height: 22 / 15,
        fontWeight: FontWeight.w600,
        color: p.ink,
      ),
      titleSmall: TextStyle(
        fontFamily: AppFonts.uiFamily,
        fontFamilyFallback: AppFonts.uiFallback,
        fontSize: 14,
        height: 20 / 14,
        fontWeight: FontWeight.w600,
        color: p.ink,
      ),
      bodyMedium: TextStyle(
        fontFamily: AppFonts.uiFamily,
        fontFamilyFallback: AppFonts.uiFallback,
        fontSize: 14,
        height: 1.52,
        fontWeight: FontWeight.w400,
        color: p.ink,
      ),
      bodySmall: TextStyle(
        fontFamily: AppFonts.uiFamily,
        fontFamilyFallback: AppFonts.uiFallback,
        fontSize: 12.5,
        height: 18 / 12.5,
        fontWeight: FontWeight.w400,
        color: p.muted,
      ),
      labelMedium: TextStyle(
        fontFamily: AppFonts.uiFamily,
        fontFamilyFallback: AppFonts.uiFallback,
        fontSize: 12,
        height: 16 / 12,
        fontWeight: FontWeight.w500,
        color: p.muted,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: AppFonts.uiFamily,
      fontFamilyFallback: AppFonts.uiFallback,
      textTheme: baseText,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: p.accent,
        selectionColor:
            isDark ? p.accent.withValues(alpha: 0.34) : const Color(0xFFD0E2FF),
        selectionHandleColor: p.accent,
      ),
      scaffoldBackgroundColor: p.paper,
      dividerColor: p.edge,
      dividerTheme: DividerThemeData(
        color: p.edge,
        thickness: 1,
        space: 1,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.surface,
        foregroundColor: p.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: baseText.titleMedium?.copyWith(fontSize: 16),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: isDark ? const Color(0xFF0A1931) : Colors.white,
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
          ),
          textStyle: const TextStyle(
            fontFamily: AppFonts.uiFamily,
            fontFamilyFallback: AppFonts.uiFallback,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          side: BorderSide(color: p.edge),
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
          ),
          textStyle: const TextStyle(
            fontFamily: AppFonts.uiFamily,
            fontFamilyFallback: AppFonts.uiFallback,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accent,
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: const TextStyle(
            fontFamily: AppFonts.uiFamily,
            fontFamilyFallback: AppFonts.uiFallback,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surface,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        hintStyle: TextStyle(color: p.muted, fontSize: 13.5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: p.edge),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: p.edge),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: p.accent, width: 1.5),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.edge),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? const Color(0xFF282E38) : const Color(0xFF1B2029),
        contentTextStyle: const TextStyle(
          fontFamily: AppFonts.uiFamily,
          fontFamilyFallback: AppFonts.uiFallback,
          fontSize: 13.5,
          color: Colors.white,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF2A313C) : const Color(0xFF1F2633),
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: const TextStyle(
          fontFamily: AppFonts.uiFamily,
          fontFamilyFallback: AppFonts.uiFallback,
          fontSize: 12,
          color: Colors.white,
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: WidgetStateProperty.all(6),
        radius: const Radius.circular(6),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.dragged)) {
            return p.muted.withValues(alpha: 0.45);
          }
          return p.muted.withValues(alpha: 0.22);
        }),
      ),
      extensions: [p],
    );
  }
}
