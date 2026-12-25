import 'package:cat_ball/app/theme/app_breakpoints.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:window_manager/window_manager.dart';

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

    final barContent = Container(
      height: AppBreakpoints.desktopTitleBarHeight,
      decoration: BoxDecoration(
        color: backgroundColor ?? tokens.canvas,
        border: showBottomBorder
            ? Border(bottom: BorderSide(color: tokens.borderSubtle, width: 0.6))
            : null,
      ),
      child: Row(
        children: [
          if (isMac && reserveMacTrafficLightSpace)
            const SizedBox(width: AppBreakpoints.macTrafficLightInset),
          const SizedBox(width: 8),
          ?leading,
          Expanded(
            child: center == null
                ? const SizedBox.expand()
                : Center(child: center),
          ),
          ?trailing,
          if (showWinControls) ...[
            if (trailing != null) const SizedBox(width: 6),
            const _DesktopWindowButtons(),
          ] else
            const SizedBox(width: 6),
        ],
      ),
    );

    // 整条顶栏外层由 DragToMoveArea 接管，任意空闲区域按下拖动即可移动窗口、双击可缩放窗口，按钮点击仍正常优先响应
    if (PlatformUtils.isMacOS || PlatformUtils.isWindows) {
      return DragToMoveArea(child: barContent);
    }
    return barContent;
  }
}

/// Windows 11 原生风格右上角最小化、最大化/还原（支持 Snap Layouts）、关闭按钮组
///
/// 实时订阅 `WindowManager` 窗口状态事件，确保通过双击标题栏、`Win+↑` 或拖拽贴边
/// 最大化/还原时图标状态同步更新。
class _DesktopWindowButtons extends StatefulWidget {
  const _DesktopWindowButtons();

  @override
  State<_DesktopWindowButtons> createState() => _DesktopWindowButtonsState();
}

class _DesktopWindowButtonsState extends State<_DesktopWindowButtons> {
  bool _isMaximized = false;
  ListenerId? _listenerId;

  @override
  void initState() {
    super.initState();
    _syncMaximized();
    try {
      _listenerId = WindowManager.instance.addListener(_onWindowEvent);
    } catch (_) {}
  }

  @override
  void dispose() {
    final id = _listenerId;
    _listenerId = null;
    if (id != null) {
      try {
        WindowManager.instance.removeListener(id);
      } catch (_) {}
    }
    super.dispose();
  }

  Window? _currentWindow() {
    try {
      return WindowManager.instance.getCurrent();
    } catch (_) {
      return null;
    }
  }

  void _onWindowEvent(WindowEvent event) {
    switch (event) {
      case WindowMaximizedEvent():
      case WindowRestoredEvent():
      case WindowResizedEvent():
        _syncMaximized();
      default:
        break;
    }
  }

  void _syncMaximized() {
    final window = _currentWindow();
    if (window == null) return;
    final next = window.isMaximized;
    if (next != _isMaximized && mounted) {
      setState(() => _isMaximized = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = AppTokens.of(context).brightness;
    return SizedBox(
      height: AppBreakpoints.desktopTitleBarHeight,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WindowCaptionButton.minimize(
            brightness: brightness,
            onPressed: () {
              final window = _currentWindow();
              if (window == null) return;
              if (window.isMinimized) {
                window.restore();
              } else {
                window.minimize();
              }
            },
          ),
          MaximizeButtonArea(
            child: _isMaximized
                ? WindowCaptionButton.unmaximize(
                    brightness: brightness,
                    onPressed: () {
                      _currentWindow()?.unmaximize();
                      _syncMaximized();
                    },
                  )
                : WindowCaptionButton.maximize(
                    brightness: brightness,
                    onPressed: () {
                      _currentWindow()?.maximize();
                      _syncMaximized();
                    },
                  ),
          ),
          WindowCaptionButton.close(
            brightness: brightness,
            onPressed: () => _currentWindow()?.close(),
          ),
        ],
      ),
    );
  }
}
