import 'package:cupertino_ui/cupertino_ui.dart';

/// 应用响应式布局档位
///
/// 遵循 Flutter 官方自适应布局最佳实践：基于当前窗口/容器可用宽度决策布局，
/// 而非依赖物理设备类型或屏幕旋转方向，从而完美适配桌面端窗口缩放、iPad 分屏与折叠屏。
enum AppLayoutSize {
  /// 紧凑宽度（`< 680px`）：移动端竖屏形态，采用单栏 + 侧滑抽屉 + 底部弹窗
  compact,

  /// 中等宽度（`680px ~ 1023px`）：平板/小桌面窗口，侧边栏可叠层呼出，主区适度留白
  medium,

  /// 宽屏形态（`>= 1024px`）：桌面端/大屏平板，左侧常驻可调宽可折叠侧边栏 + 居中限宽主区
  expanded,
}

/// 全局响应式断点与桌面/移动端差异化尺寸规范
class AppBreakpoints {
  AppBreakpoints._();

  /// 紧凑屏与中等屏分界线
  static const double compactMax = 680.0;

  /// 中等屏与宽屏分界线
  static const double mediumMax = 1024.0;

  /// 对话阅读流最大宽度（防止超宽桌面显示器下文字单行过长造成视觉疲劳）
  static const double maxReadingWidth = 860.0;

  /// 设置页表单内容最大宽度
  static const double maxSettingsContentWidth = 720.0;

  /// 桌面端侧边栏宽度约束
  static const double sidebarMinWidth = 220.0;
  static const double sidebarDefaultWidth = 264.0;
  static const double sidebarMaxWidth = 360.0;

  /// 桌面端自定义融合顶栏高度
  static const double desktopTitleBarHeight = 46.0;

  /// macOS 左上角红绿灯按钮预留安全宽度
  static const double macTrafficLightInset = 76.0;

  /// 根据给定可用宽度计算布局档位
  static AppLayoutSize fromWidth(double width) {
    if (width < compactMax) return AppLayoutSize.compact;
    if (width < mediumMax) return AppLayoutSize.medium;
    return AppLayoutSize.expanded;
  }

  /// 基于当前窗口宽度（`MediaQuery.sizeOf`）获取布局档位
  static AppLayoutSize of(BuildContext context) {
    return fromWidth(MediaQuery.sizeOf(context).width);
  }

  /// 是否为紧凑布局（移动端交互范式）
  static bool isCompact(BuildContext context) =>
      of(context) == AppLayoutSize.compact;

  /// 是否为宽屏布局（桌面端常驻侧边栏交互范式）
  static bool isExpanded(BuildContext context) =>
      of(context) == AppLayoutSize.expanded;

  /// 按当前布局档位返回推荐的最小点击/触控热区尺寸
  ///
  /// 移动端遵循 Apple HIG `>= 44pt` 防误触标准；桌面端键鼠操作使用更紧凑的 `34pt`。
  static double minInteractiveDimension(AppLayoutSize size) {
    return size == AppLayoutSize.compact ? 44.0 : 34.0;
  }
}
