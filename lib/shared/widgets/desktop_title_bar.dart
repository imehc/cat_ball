import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../../app/theme/app_breakpoints.dart';
import '../../app/theme/app_tokens.dart';
import '../../core/utils/platform_utils.dart';

/// 桌面端自定义窗口标题栏组件
///
/// 处理各桌面平台差异：
/// - **macOS**：左侧预留红绿灯窗口按钮安全区（当处于窗口最左侧且无侧边栏遮挡时），
///   空白区由 `DragToMoveArea` 接管原生窗口拖拽与双击最大化；
/// - **Windows**：右侧渲染自定义最小化、最大化/还原、关闭按钮；
/// - **Linux**：保留系统原生标题栏以兼容不同桌面环境，仅渲染内容控件。
class DesktopTitleBar extends StatelessWidget {
  const DesktopTitleBar({
    super.key,
    this.leading,
    this.center,
    this.trailing,
    this.reserveMacTrafficLightSpace = false,
    this.showWindowControls = true,
    this.backgroundColor,
    this.showBottomBorder = true,
  });

  /// 顶栏左侧插槽（如侧边栏折叠按钮、返回按钮）
  final Widget? leading;

  /// 顶栏居中插槽（如模型选择器胶囊、标题）
  final Widget? center;

  /// 顶栏右侧插槽（如导出按钮、会话设置按钮）
  final Widget? trailing;

  /// 是否在左侧预留 macOS 红绿灯安全距离
  final bool reserveMacTrafficLightSpace;

  /// 是否在 Windows 上显示自定义窗口控制按钮
  final bool showWindowControls;

  /// 可选背景色，默认使用 [AppTokens.canvas]
  final Color? backgroundColor;

  /// 是否在底部绘制 0.6px 细分割线
  final bool showBottomBorder;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final isMac = PlatformUtils.isMacOS;
    final showWinControls = showWindowControls && PlatformUtils.isWindows;

    return Container(
      height: AppBreakpoints.desktopTitleBarHeight,
      decoration: BoxDecoration(
        color: backgroundColor ?? tokens.canvas,
        border: showBottomBorder
            ? Border(bottom: BorderSide(color: tokens.borderSubtle, width: 0.6))
            : null,
      ),
      child: Stack(
        children: [
          // 底层铺满原生拖拽区域，仅在桌面隐藏标题栏模式下启用
          if (PlatformUtils.isMacOS || PlatformUtils.isWindows)
            Positioned.fill(
              child: DragToMoveArea(child: const SizedBox.expand()),
            ),
          // 前景控件行
          Row(
            children: [
              if (isMac && reserveMacTrafficLightSpace)
                const SizedBox(width: AppBreakpoints.macTrafficLightInset),
              const SizedBox(width: 8),
              ?leading,
              Expanded(
                child: center == null
                    ? const SizedBox.shrink()
                    : Center(child: center),
              ),
              ?trailing,
              if (showWinControls) const _DesktopWindowButtons(),
              const SizedBox(width: 6),
            ],
          ),
        ],
      ),
    );
  }
}

/// Windows 桌面窗口右上角最小化、最大化、关闭按钮组
class _DesktopWindowButtons extends StatefulWidget {
  const _DesktopWindowButtons();

  @override
  State<_DesktopWindowButtons> createState() => _DesktopWindowButtonsState();
}

class _DesktopWindowButtonsState extends State<_DesktopWindowButtons> {
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    _syncMaximized();
  }

  Window? _currentWindow() {
    try {
      return WindowManager.instance.getCurrent();
    } catch (_) {
      return null;
    }
  }

  void _syncMaximized() {
    final window = _currentWindow();
    if (window == null) return;
    setState(() => _isMaximized = window.isMaximized);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _WindowControlButton(
          icon: CupertinoIcons.minus,
          color: tokens.textSecondary,
          hoverBackground: tokens.surfaceHover,
          onTap: () => _currentWindow()?.minimize(),
        ),
        _WindowControlButton(
          icon: _isMaximized
              ? CupertinoIcons.square_on_square
              : CupertinoIcons.square,
          color: tokens.textSecondary,
          hoverBackground: tokens.surfaceHover,
          onTap: () {
            final window = _currentWindow();
            if (window == null) return;
            if (window.isMaximized) {
              window.unmaximize();
            } else {
              window.maximize();
            }
            _syncMaximized();
          },
        ),
        _WindowControlButton(
          icon: CupertinoIcons.xmark,
          color: tokens.textSecondary,
          hoverBackground: tokens.danger,
          hoverIconColor: CupertinoColors.white,
          onTap: () => _currentWindow()?.close(),
        ),
      ],
    );
  }
}

class _WindowControlButton extends StatefulWidget {
  const _WindowControlButton({
    required this.icon,
    required this.color,
    required this.hoverBackground,
    required this.onTap,
    this.hoverIconColor,
  });

  final IconData icon;
  final Color color;
  final Color hoverBackground;
  final Color? hoverIconColor;
  final VoidCallback onTap;

  @override
  State<_WindowControlButton> createState() => _WindowControlButtonState();
}

class _WindowControlButtonState extends State<_WindowControlButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 34,
          height: 30,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            color: _hovered
                ? widget.hoverBackground
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          alignment: Alignment.center,
          child: Icon(
            widget.icon,
            size: 14,
            color: _hovered
                ? (widget.hoverIconColor ?? widget.color)
                : widget.color,
          ),
        ),
      ),
    );
  }
}
