import 'package:cupertino_ui/cupertino_ui.dart';

/// Gomao（戈矛）语义化设计令牌（Design Tokens）
///
/// 集中定义浅色与深色两套精致克制的 Apple 风格语义色板、间距、圆角与排版规范。
/// 所有业务组件严禁硬编码 `Color(0xFF...)`，统一通过 `AppTokens.of(context)` 获取，
/// 确保深浅色主题切换无缝一致且易于后续品牌视觉升级。
@immutable
class AppTokens {
  const AppTokens({
    required this.brightness,
    required this.canvas,
    required this.sidebarBackground,
    required this.surface,
    required this.surfaceSecondary,
    required this.surfaceHover,
    required this.surfaceSelected,
    required this.border,
    required this.borderSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.userBubbleBackground,
    required this.userBubbleText,
    required this.thinkingBackground,
    required this.thinkingBorder,
    required this.codeBackground,
    required this.danger,
    required this.dangerSoft,
    required this.success,
    required this.warning,
    required this.barBackground,
    required this.backdropScrim,
  });

  /// 当前明暗模式
  final Brightness brightness;

  /// 主对话画布背景色
  final Color canvas;

  /// 侧边栏背景色
  final Color sidebarBackground;

  /// 卡片/输入面板表面背景色
  final Color surface;

  /// 次级填充背景色（搜索框、芯片、标签）
  final Color surfaceSecondary;

  /// 桌面端鼠标悬浮态背景色
  final Color surfaceHover;

  /// 选中态背景色（如当前激活会话项、设置左侧导航项）
  final Color surfaceSelected;

  /// 常规描边与分割线颜色
  final Color border;

  /// 极淡分割线颜色
  final Color borderSubtle;

  /// 主文本颜色
  final Color textPrimary;

  /// 次级文本颜色（副标题、元信息）
  final Color textSecondary;

  /// 弱提示文本颜色（占位符、时间戳）
  final Color textTertiary;

  /// 品牌主强调色（青玉色，沉稳克制）
  final Color accent;

  /// 品牌浅强调背景色（用于胶囊选中态、轻微高亮）
  final Color accentSoft;

  /// 品牌强调色上的前景色（按钮文字/图标）
  final Color onAccent;

  /// 用户消息胶囊背景色
  final Color userBubbleBackground;

  /// 用户消息胶囊文字色
  final Color userBubbleText;

  /// 深度思考卡片背景色
  final Color thinkingBackground;

  /// 深度思考卡片左侧强调线/边框色
  final Color thinkingBorder;

  /// 代码块背景色
  final Color codeBackground;

  /// 危险/删除强调色
  final Color danger;

  /// 危险操作浅底色
  final Color dangerSoft;

  /// 成功状态色（如连通性测试通过）
  final Color success;

  /// 警告状态色
  final Color warning;

  /// 半透明导航栏背景色
  final Color barBackground;

  /// 移动端抽屉与弹层遮罩色
  final Color backdropScrim;

  // ---- 统一间距与圆角令牌 ----

  static const double spaceXs = 4.0;
  static const double spaceSm = 8.0;
  static const double spaceMd = 12.0;
  static const double spaceLg = 16.0;
  static const double spaceXl = 24.0;
  static const double space2Xl = 32.0;

  static const double radiusSm = 8.0;
  static const double radiusMd = 12.0;
  static const double radiusLg = 16.0;
  static const double radiusPill = 999.0;

  /// 浅色主题设计令牌
  static const AppTokens light = AppTokens(
    brightness: Brightness.light,
    canvas: Color(0xFFFFFFFF),
    sidebarBackground: Color(0xFFF5F6F8),
    surface: Color(0xFFFFFFFF),
    surfaceSecondary: Color(0xFFF1F3F6),
    surfaceHover: Color(0xFFEAECEF),
    surfaceSelected: Color(0xFFE3F2F0),
    border: Color(0xFFE2E5EA),
    borderSubtle: Color(0xFFECEFF3),
    textPrimary: Color(0xFF14171A),
    textSecondary: Color(0xFF5B6470),
    textTertiary: Color(0xFF8C95A2),
    accent: Color(0xFF0E8A7D),
    accentSoft: Color(0x1A0E8A7D),
    onAccent: Color(0xFFFFFFFF),
    userBubbleBackground: Color(0xFFE7F5F3),
    userBubbleText: Color(0xFF102A27),
    thinkingBackground: Color(0xFFF6F7F9),
    thinkingBorder: Color(0xFFCBD5E1),
    codeBackground: Color(0xFFF5F7FA),
    danger: Color(0xFFD9383A),
    dangerSoft: Color(0x1AD9383A),
    success: Color(0xFF1F9D55),
    warning: Color(0xFFD97706),
    barBackground: Color(0xE6FFFFFF),
    backdropScrim: Color(0x52000000),
  );

  /// 深色主题设计令牌（采用护眼深炭灰层级，而非刺眼纯黑）
  static const AppTokens dark = AppTokens(
    brightness: Brightness.dark,
    canvas: Color(0xFF111316),
    sidebarBackground: Color(0xFF17191E),
    surface: Color(0xFF1D2026),
    surfaceSecondary: Color(0xFF242830),
    surfaceHover: Color(0xFF2B303A),
    surfaceSelected: Color(0xFF183633),
    border: Color(0xFF2D313B),
    borderSubtle: Color(0xFF22262E),
    textPrimary: Color(0xFFF1F3F5),
    textSecondary: Color(0xFFA0A8B4),
    textTertiary: Color(0xFF6E7684),
    accent: Color(0xFF3CC4B6),
    accentSoft: Color(0x263CC4B6),
    onAccent: Color(0xFF081F1C),
    userBubbleBackground: Color(0xFF163834),
    userBubbleText: Color(0xFFE6F7F5),
    thinkingBackground: Color(0xFF181B20),
    thinkingBorder: Color(0xFF333B47),
    codeBackground: Color(0xFF16181D),
    danger: Color(0xFFF26363),
    dangerSoft: Color(0x26F26363),
    success: Color(0xFF34D399),
    warning: Color(0xFFFBBF24),
    barBackground: Color(0xE6111316),
    backdropScrim: Color(0x80000000),
  );

  /// 从组件树上下文中读取当前主题的 [AppTokens]
  static AppTokens of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppTokensScope>();
    if (scope != null) return scope.tokens;
    final brightness = CupertinoTheme.brightnessOf(context);
    return brightness == Brightness.dark ? dark : light;
  }
}

/// 将 [AppTokens] 注入到子树中的 [InheritedWidget]
class AppTokensScope extends InheritedWidget {
  const AppTokensScope({super.key, required this.tokens, required super.child});

  final AppTokens tokens;

  @override
  bool updateShouldNotify(covariant AppTokensScope oldWidget) {
    return tokens != oldWidget.tokens;
  }
}
