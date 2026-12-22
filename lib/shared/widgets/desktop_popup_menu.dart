import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import '../../app/theme/app_tokens.dart';
import '../../core/utils/platform_utils.dart';
import '../extensions/context_extensions.dart';

/// 桌面端弹出菜单条目模型
class DesktopMenuItem<T> {
  const DesktopMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.isDestructive = false,
    this.isSelected = false,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool isDestructive;
  final bool isSelected;
  final bool dividerBefore;
}

/// 在桌面端指定锚点或鼠标坐标附近弹出轻量原生风格悬浮菜单
///
/// 替代桌面端违和的移动端底部 `CupertinoActionSheet`：
/// - 自动根据屏幕边界防溢出定位；
/// - 支持鼠标悬浮高亮、手型指针、`Esc` 键与点击外部关闭。
Future<T?> showDesktopPopupMenu<T>({
  required BuildContext context,
  required List<DesktopMenuItem<T>> items,
  Offset? globalPosition,
  GlobalKey? anchorKey,
  double minWidth = 172,
  double maxWidth = 260,
}) {
  assert(globalPosition != null || anchorKey != null);

  final screenSize = MediaQuery.sizeOf(context);
  Offset anchor = globalPosition ?? Offset.zero;
  double? preferredWidth;

  if (anchorKey != null) {
    final renderBox =
        anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox != null && renderBox.attached) {
      final topLeft = renderBox.localToGlobal(Offset.zero);
      anchor = Offset(topLeft.dx, topLeft.dy + renderBox.size.height + 4);
      preferredWidth = renderBox.size.width;
    }
  }

  final menuWidth = (preferredWidth ?? minWidth).clamp(minWidth, maxWidth);
  final estimatedHeight = items.length * 36.0 + 16.0;

  var left = anchor.dx;
  if (left + menuWidth > screenSize.width - 12) {
    left = (screenSize.width - menuWidth - 12).clamp(12.0, screenSize.width);
  }
  if (left < 12) left = 12;

  var top = anchor.dy;
  if (top + estimatedHeight > screenSize.height - 12) {
    top = (anchor.dy - estimatedHeight - 8).clamp(
      12.0,
      (screenSize.height - estimatedHeight - 12).clamp(12.0, screenSize.height),
    );
  }
  if (top < 12) top = 12;

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss menu',
    barrierColor: CupertinoColors.transparent,
    transitionDuration: const Duration(milliseconds: 110),
    pageBuilder: (dialogContext, _, _) {
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(dialogContext).pop(),
        },
        child: Focus(
          autofocus: true,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => Navigator.of(dialogContext).pop(),
                  onSecondaryTap: () => Navigator.of(dialogContext).pop(),
                ),
              ),
              Positioned(
                left: left,
                top: top,
                child: _DesktopPopupMenuSurface<T>(
                  width: menuWidth,
                  maxHeight: (screenSize.height - 40).clamp(180.0, 400.0),
                  items: items,
                  onSelected: (value) => Navigator.of(dialogContext).pop(value),
                ),
              ),
            ],
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(opacity: curved, child: child);
    },
  );
}

class _DesktopPopupMenuSurface<T> extends StatelessWidget {
  const _DesktopPopupMenuSurface({
    required this.width,
    required this.maxHeight,
    required this.items,
    required this.onSelected,
  });

  final double width;
  final double maxHeight;
  final List<DesktopMenuItem<T>> items;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      width: width,
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: tokens.border, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(
              alpha: context.isDark ? 0.42 : 0.14,
            ),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in items) ...[
              if (item.dividerBefore)
                Container(
                  height: 0.6,
                  margin: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  color: tokens.borderSubtle,
                ),
              _DesktopMenuItemTile<T>(
                item: item,
                onTap: () => onSelected(item.value),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DesktopMenuItemTile<T> extends StatefulWidget {
  const _DesktopMenuItemTile({required this.item, required this.onTap});

  final DesktopMenuItem<T> item;
  final VoidCallback onTap;

  @override
  State<_DesktopMenuItemTile<T>> createState() =>
      _DesktopMenuItemTileState<T>();
}

class _DesktopMenuItemTileState<T> extends State<_DesktopMenuItemTile<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final item = widget.item;
    final fg = item.isDestructive
        ? tokens.danger
        : item.isSelected
        ? tokens.accent
        : tokens.textPrimary;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered
                ? (item.isDestructive ? tokens.dangerSoft : tokens.surfaceHover)
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              if (item.icon != null) ...[
                Icon(item.icon, size: 14.5, color: fg),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13,
                    fontWeight: item.isSelected
                        ? FontWeight.w600
                        : FontWeight.w400,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              if (item.isSelected)
                Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 13.5,
                  color: tokens.accent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 纯 Cupertino 桌面端悬浮文字提示（鼠标悬停约 280ms 后在控件上方/下方轻量浮现）
class DesktopTooltip extends StatefulWidget {
  const DesktopTooltip({
    super.key,
    required this.message,
    required this.child,
    this.waitDuration = const Duration(milliseconds: 280),
  });

  final String? message;
  final Widget child;
  final Duration waitDuration;

  @override
  State<DesktopTooltip> createState() => _DesktopTooltipState();
}

class _DesktopTooltipState extends State<DesktopTooltip> {
  Timer? _timer;
  OverlayEntry? _entry;

  void _scheduleShow() {
    if (!PlatformUtils.isDesktop) return;
    final msg = widget.message?.trim();
    if (msg == null || msg.isEmpty) return;
    _timer?.cancel();
    _timer = Timer(widget.waitDuration, _showOverlay);
  }

  void _showOverlay() {
    if (!mounted || _entry != null) return;
    final msg = widget.message?.trim();
    if (msg == null || msg.isEmpty) return;
    final renderBox = context.findRenderObject() as RenderBox?;
    final overlay = Overlay.maybeOf(context);
    if (renderBox == null || !renderBox.attached || overlay == null) return;

    final targetOffset = renderBox.localToGlobal(Offset.zero);
    final targetSize = renderBox.size;
    final screenSize = MediaQuery.sizeOf(context);
    final tokens = AppTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;

    final showBelow = targetOffset.dy < 44;
    final centerX = targetOffset.dx + targetSize.width / 2;
    const estMaxWidth = 220.0;
    final clampedLeft = (centerX - estMaxWidth / 2).clamp(
      8.0,
      (screenSize.width - estMaxWidth - 8.0).clamp(8.0, screenSize.width),
    );

    _entry = OverlayEntry(
      builder: (_) => Positioned(
        left: clampedLeft,
        top: showBelow ? targetOffset.dy + targetSize.height + 6 : null,
        bottom: showBelow ? null : screenSize.height - targetOffset.dy + 6,
        width: estMaxWidth,
        child: IgnorePointer(
          child: Align(
            alignment: showBelow
                ? Alignment.topCenter
                : Alignment.bottomCenter,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF2F343E)
                    : const Color(0xFF1F2329),
                borderRadius: BorderRadius.circular(6),
                boxShadow: [
                  BoxShadow(
                    color: CupertinoColors.black.withValues(alpha: 0.2),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Text(
                msg,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_entry!);
  }

  void _hide() {
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry = null;
  }

  @override
  void dispose() {
    _hide();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final msg = widget.message?.trim();
    if (!PlatformUtils.isDesktop || msg == null || msg.isEmpty) {
      return widget.child;
    }
    return MouseRegion(
      onEnter: (_) => _scheduleShow(),
      onExit: (_) => _hide(),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _hide(),
        child: widget.child,
      ),
    );
  }
}

/// 桌面端通用悬浮图标按钮（带 hover 底色、手型指针与悬浮提示）
class DesktopIconButton extends StatefulWidget {
  const DesktopIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 30,
    this.iconSize = 17,
    this.color,
    this.hoverColor,
    this.semanticLabel,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final Color? color;
  final Color? hoverColor;
  final String? semanticLabel;

  @override
  State<DesktopIconButton> createState() => _DesktopIconButtonState();
}

class _DesktopIconButtonState extends State<DesktopIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final enabled = widget.onTap != null;
    final iconColor =
        widget.color ?? (enabled ? tokens.textSecondary : tokens.textTertiary);

    return DesktopTooltip(
      message: widget.semanticLabel,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              color: _hovered && enabled
                  ? (widget.hoverColor ?? tokens.surfaceHover)
                  : CupertinoColors.transparent,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            ),
            alignment: Alignment.center,
            child: Icon(
              widget.icon,
              size: widget.iconSize,
              color: iconColor,
              semanticLabel: widget.semanticLabel,
            ),
          ),
        ),
      ),
    );
  }
}

/// 支持 `Esc` 键关闭的桌面端对话框容器
class DesktopDialogShell extends StatelessWidget {
  const DesktopDialogShell({
    super.key,
    required this.child,
    this.maxWidth = 480,
    this.maxHeight,
    this.padding = const EdgeInsets.all(20),
  });

  final Widget child;
  final double maxWidth;
  final double? maxHeight;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: maxHeight ?? double.infinity,
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Container(
                padding: padding,
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                  border: Border.all(color: tokens.border, width: 0.9),
                  boxShadow: [
                    BoxShadow(
                      color: CupertinoColors.black.withValues(
                        alpha: context.isDark ? 0.45 : 0.18,
                      ),
                      blurRadius: 32,
                      offset: const Offset(0, 14),
                    ),
                  ],
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
