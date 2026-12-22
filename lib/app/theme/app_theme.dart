import 'package:cupertino_ui/cupertino_ui.dart';

import 'app_tokens.dart';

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
/// （导航栏、输入框、开关、分段控件、弹窗等）与自定义设计令牌色彩统一。
class AppTheme {
  AppTheme._();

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
        ),
        navTitleTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        navLargeTitleTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 28,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
      ),
    );
  }
}
