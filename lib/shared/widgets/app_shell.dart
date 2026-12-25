import 'package:cat_ball/app/theme/app_breakpoints.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

/// 跨平台自适应主工作区壳层（Adaptive Shell）
///
/// 严格遵循基于 `LayoutBuilder` 约束宽度的响应式切换，并精细区分桌面端与移动端交互差异：
/// - **宽屏（`>= 1024px`）**：左侧常驻侧边栏，支持平滑折叠动画与中缝拖拽调节宽度（220~360px）；
/// - **中屏 / 紧凑屏（`< 1024px`）**：主内容占满全宽，侧边栏以左滑抽屉 + 半透明遮罩层叠呈现，
///   支持点击遮罩或左滑手势关闭；
/// - **桌面端快捷键**：统一绑定 `Cmd/Ctrl + N`（新建对话）、`Cmd/Ctrl + B`（折叠侧边栏）、
///   `Cmd/Ctrl + ,`（打开设置）与 `Cmd/Ctrl + K`（聚焦搜索）。
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.sidebar,
    required this.body,
    required this.sidebarWidth,
    required this.sidebarCollapsed,
    required this.drawerOpen,
    required this.onDrawerChanged,
    required this.onSidebarWidthChanged,
    this.onToggleSidebar,
    this.onNewChat,
    this.onOpenSettings,
    this.onFocusSearch,
  });

  /// 左侧会话导航栏内容
  final Widget sidebar;

  /// 右侧主工作区内容
  final Widget body;

  /// 桌面端侧边栏当前宽度
  final double sidebarWidth;

  /// 桌面端侧边栏是否处于折叠状态
  final bool sidebarCollapsed;

  /// 紧凑/中屏模式下侧滑抽屉是否展开
  final bool drawerOpen;

  /// 抽屉展开/关闭状态变更回调
  final ValueChanged<bool> onDrawerChanged;

  /// 桌面端拖拽调整侧边栏宽度结束后的持久化回调
  final ValueChanged<double> onSidebarWidthChanged;

  /// 快捷键：折叠/展开侧边栏
  final VoidCallback? onToggleSidebar;

  /// 快捷键：新建对话
  final VoidCallback? onNewChat;

  /// 快捷键：打开设置
  final VoidCallback? onOpenSettings;

  /// 快捷键：聚焦搜索框
  final VoidCallback? onFocusSearch;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  double? _draggingWidth;
  bool _resizerHovered = false;

  double get _effectiveSidebarWidth => _draggingWidth ?? widget.sidebarWidth;

  /// 构建跨平台快捷键映射（Apple 平台用 Cmd，Windows/Linux 用 Ctrl）
  Map<ShortcutActivator, VoidCallback> _buildShortcuts() {
    final useMeta = PlatformUtils.isApple;
    final map = <ShortcutActivator, VoidCallback>{};

    if (widget.onNewChat != null) {
      map[SingleActivator(
            LogicalKeyboardKey.keyN,
            meta: useMeta,
            control: !useMeta,
          )] =
          widget.onNewChat!;
    }
    if (widget.onToggleSidebar != null) {
      map[SingleActivator(
            LogicalKeyboardKey.keyB,
            meta: useMeta,
            control: !useMeta,
          )] =
          widget.onToggleSidebar!;
    }
    if (widget.onOpenSettings != null) {
      map[SingleActivator(
            LogicalKeyboardKey.comma,
            meta: useMeta,
            control: !useMeta,
          )] =
          widget.onOpenSettings!;
    }
    if (widget.onFocusSearch != null) {
      map[SingleActivator(
            LogicalKeyboardKey.keyK,
            meta: useMeta,
            control: !useMeta,
          )] =
          widget.onFocusSearch!;
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);

    return CallbackShortcuts(
      bindings: _buildShortcuts(),
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final layoutSize = AppBreakpoints.fromWidth(constraints.maxWidth);
            if (layoutSize == AppLayoutSize.expanded) {
              return _buildExpandedDesktopLayout(tokens);
            }
            return _buildOverlayDrawerLayout(tokens, constraints.maxWidth);
          },
        ),
      ),
    );
  }

  /// 宽屏桌面布局：常驻可折叠 + 可拖拽调宽侧边栏 + 右侧主区
  Widget _buildExpandedDesktopLayout(AppTokens tokens) {
    final isCollapsed = widget.sidebarCollapsed;
    final targetWidth = isCollapsed ? 0.0 : _effectiveSidebarWidth;

    return Container(
      color: tokens.canvas,
      child: Row(
        children: [
          AnimatedContainer(
            duration: _draggingWidth != null
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: targetWidth,
            clipBehavior: Clip.hardEdge,
            decoration: BoxDecoration(color: tokens.sidebarBackground),
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: _effectiveSidebarWidth,
              maxWidth: _effectiveSidebarWidth,
              child: widget.sidebar,
            ),
          ),
          // 侧边栏展开时渲染 5px 可拖拽热区（视觉上为 0.6px 细分割线，悬浮高亮提示可拖拽）
          if (!isCollapsed)
            MouseRegion(
              cursor: SystemMouseCursors.resizeColumn,
              onEnter: (_) => setState(() => _resizerHovered = true),
              onExit: (_) => setState(() => _resizerHovered = false),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: (_) {
                  setState(() => _draggingWidth = widget.sidebarWidth);
                },
                onHorizontalDragUpdate: (details) {
                  final next = (_effectiveSidebarWidth + details.delta.dx)
                      .clamp(
                        AppBreakpoints.sidebarMinWidth,
                        AppBreakpoints.sidebarMaxWidth,
                      );
                  setState(() => _draggingWidth = next);
                },
                onHorizontalDragEnd: (_) {
                  final finalWidth = _draggingWidth;
                  setState(() => _draggingWidth = null);
                  if (finalWidth != null) {
                    widget.onSidebarWidthChanged(finalWidth);
                  }
                },
                child: SizedBox(
                  width: 5,
                  height: double.infinity,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: _resizerHovered ? 2.0 : 0.6,
                      color: _resizerHovered
                          ? tokens.accent.withValues(alpha: 0.6)
                          : tokens.border,
                    ),
                  ),
                ),
              ),
            ),
          Expanded(child: widget.body),
        ],
      ),
    );
  }

  /// 紧凑/中屏布局：主区全宽 + 左滑抽屉与暗色遮罩（支持 Android 返回键优先收起抽屉）
  Widget _buildOverlayDrawerLayout(AppTokens tokens, double maxWidth) {
    final drawerWidth = (maxWidth * 0.82).clamp(260.0, 320.0);

    return PopScope(
      canPop: !widget.drawerOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.drawerOpen) {
          widget.onDrawerChanged(false);
        }
      },
      child: Container(
        color: tokens.canvas,
        child: Stack(
          children: [
            Positioned.fill(child: widget.body),
            // iOS / 窄屏桌面：关闭态左侧边缘 22px 隐形右滑热区，单手即可顺滑拉出侧边栏；
            // Android 避开系统全面屏左边缘返回手势，不与之冲突
            if (!widget.drawerOpen && !PlatformUtils.isAndroid)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 22,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragEnd: (details) {
                    if ((details.primaryVelocity ?? 0) > 220) {
                      FocusManager.instance.primaryFocus?.unfocus();
                      widget.onDrawerChanged(true);
                    }
                  },
                ),
              ),
            // 遮罩层：展开时拦截点击关闭抽屉
            IgnorePointer(
              ignoring: !widget.drawerOpen,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 220),
                opacity: widget.drawerOpen ? 1.0 : 0.0,
                child: GestureDetector(
                  onTap: () => widget.onDrawerChanged(false),
                  child: Container(color: tokens.backdropScrim),
                ),
              ),
            ),
            // 侧滑抽屉容器：支持向左拖动关闭
            AnimatedPositioned(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              top: 0,
              bottom: 0,
              left: widget.drawerOpen ? 0 : -drawerWidth,
              width: drawerWidth,
              child: GestureDetector(
                onHorizontalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) < -250) {
                    widget.onDrawerChanged(false);
                  }
                },
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.sidebarBackground,
                    boxShadow: widget.drawerOpen
                        ? [
                            BoxShadow(
                              color: CupertinoColors.black.withValues(
                                alpha: 0.2,
                              ),
                              blurRadius: 24,
                              offset: const Offset(4, 0),
                            ),
                          ]
                        : null,
                  ),
                  child: SafeArea(right: false, child: widget.sidebar),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
