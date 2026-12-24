import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

/// 应用外观主题模式
enum AppThemeMode {
  /// 跟随操作系统明暗设置
  system,

  /// 强制浅色主题
  light,

  /// 强制深色主题
  dark,
}

/// 应用 Cupertino 主题工厂
///
/// 根据 [AppTokens] 生成匹配的 [CupertinoThemeData]，确保原生 Cupertino 控件
/// （导航栏、输入框、开关、分段控件、弹窗等）与自定义设计令牌色彩统一，
/// 同时为 Windows / Linux 桌面端提供清晰的原生中英文字体与等宽字体回退链。
class AppTheme {
  AppTheme._();

  /// 当前平台推荐的主 UI 字体（Apple 平台留空以继承原生 SF Pro / 苹方）
  static String? get uiFontFamily {
    if (PlatformUtils.isWindows) return 'Segoe UI';
    return null;
  }

  /// 当前平台主 UI 字体回退链（保障 Windows / Linux 中英文混排基线对齐与清晰度）
  static List<String>? get uiFontFamilyFallback {
    if (PlatformUtils.isWindows) {
      return const [
        'Microsoft YaHei UI',
        'Microsoft YaHei',
        'Segoe UI Symbol',
        'Segoe UI Emoji',
      ];
    }
    if (PlatformUtils.isLinux) {
      return const [
        'Ubuntu',
        'Cantarell',
        'Noto Sans CJK SC',
        'Source Han Sans SC',
        'WenQuanYi Micro Hei',
        'DejaVu Sans',
      ];
    }
    return null;
  }

  /// 跨平台推荐的代码 / Diff 等宽主字体
  static String get monoFontFamily {
    if (PlatformUtils.isWindows) return 'Cascadia Mono';
    if (PlatformUtils.isLinux) return 'JetBrains Mono';
    if (PlatformUtils.isMacOS) return 'Menlo';
    return 'monospace';
  }

  /// 跨平台等宽字体回退链（兼顾代码符号与中文注释清晰渲染）
  static List<String> get monoFontFamilyFallback {
    if (PlatformUtils.isWindows) {
      return const [
        'Consolas',
        'Microsoft YaHei UI',
        'Courier New',
        'monospace',
      ];
    }
    if (PlatformUtils.isLinux) {
      return const [
        'Ubuntu Mono',
        'DejaVu Sans Mono',
        'Noto Sans Mono CJK SC',
        'Noto Sans CJK SC',
        'monospace',
      ];
    }
    return const ['SF Mono', 'Monaco', 'PingFang SC', 'monospace'];
  }

  /// 构建浅色 [CupertinoThemeData]
  static CupertinoThemeData light() => _build(AppTokens.light);

  /// 构建深色 [CupertinoThemeData]
  static CupertinoThemeData dark() => _build(AppTokens.dark);

  /// 根据目标模式与当前平台亮度解析实际明暗值
  static Brightness resolveBrightness(
    AppThemeMode mode,
    Brightness platformBrightness,
  ) {
    return switch (mode) {
      AppThemeMode.light => Brightness.light,
      AppThemeMode.dark => Brightness.dark,
      AppThemeMode.system => platformBrightness,
    };
  }

  static CupertinoThemeData _build(AppTokens tokens) {
    final fontFamily = uiFontFamily;
    final fontFallback = uiFontFamilyFallback;
    return CupertinoThemeData(
      brightness: tokens.brightness,
      primaryColor: tokens.accent,
      primaryContrastingColor: tokens.onAccent,
      scaffoldBackgroundColor: tokens.canvas,
      barBackgroundColor: tokens.barBackground,
      textTheme: CupertinoTextThemeData(
        primaryColor: tokens.accent,
        textStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 15,
          height: 1.45,
          letterSpacing: -0.1,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
        ),
        navTitleTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
        ),
        navLargeTitleTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 28,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
        ),
      ),
    );
  }
}
