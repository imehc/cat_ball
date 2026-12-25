import 'dart:async';
import 'dart:math' as math;

import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

/// 专用 MCP 连接器/插件图标（替代普通链接图标，清晰表达工具连接能力）
class McpConnectorIcon extends StatelessWidget {
  const McpConnectorIcon({super.key, this.size = 15, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _McpConnectorPainter(color: color)),
    );
  }
}

class _McpConnectorPainter extends CustomPainter {
  const _McpConnectorPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (s * 0.115).clamp(1.2, 2.0)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // 三个节点 + 中心连接弧线（经典 MCP / 插件拓扑意象）
    final topNode = Offset(s * 0.5, s * 0.22);
    final leftNode = Offset(s * 0.22, s * 0.74);
    final rightNode = Offset(s * 0.78, s * 0.74);
    final center = Offset(s * 0.5, s * 0.54);

    canvas.drawLine(topNode, center, stroke);
    canvas.drawLine(leftNode, center, stroke);
    canvas.drawLine(rightNode, center, stroke);

    final nodeR = s * 0.13;
    canvas.drawCircle(topNode, nodeR, fill);
    canvas.drawCircle(leftNode, nodeR, fill);
    canvas.drawCircle(rightNode, nodeR, fill);
    canvas.drawCircle(center, s * 0.085, fill);
  }

  @override
  bool shouldRepaint(covariant _McpConnectorPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 桌面端弹出菜单条目模型（支持副标题、自定义图标与多级级联子菜单）
class DesktopMenuItem<T> {
  const DesktopMenuItem({
    this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.iconWidget,
    this.color,
    this.isDestructive = false,
    this.isSelected = false,
    this.dividerBefore = false,
    this.enabled = true,
    this.children,
  });

  final T? value;
  final String label;
  final String? subtitle;
  final IconData? icon;
  final Widget? iconWidget;
  final Color? color;
  final bool isDestructive;
  final bool isSelected;
  final bool dividerBefore;
  final bool enabled;
  final List<DesktopMenuItem<T>>? children;

  bool get hasChildren => children != null && children!.isNotEmpty;
}

/// 在桌面端指定锚点或鼠标坐标附近弹出原生风格悬浮菜单（支持多级级联子菜单与贴边精准定位）
///
/// - 向上展开时使用 `bottom` 精确锚定到触发控件顶部上方 6px，彻底杜绝因高度估算偏差导致的飘移；
/// - 向下展开时使用 `top` 精确锚定到触发控件底部下方 6px；
/// - 支持鼠标悬停/点击展开多级级联子菜单，并自动处理右边界左翻与上下边界防裁剪。
Future<T?> showDesktopPopupMenu<T>({
  required BuildContext context,
  required List<DesktopMenuItem<T>> items,
  Offset? globalPosition,
  GlobalKey? anchorKey,
  double minWidth = 180,
  double maxWidth = 300,
  bool preferAbove = false,
  bool alignRight = false,
}) {
  assert(globalPosition != null || anchorKey != null);

  final screenSize = MediaQuery.sizeOf(context);
  Rect anchorRect;
  if (anchorKey != null) {
    final renderBox =
        anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox != null && renderBox.attached) {
      final topLeft = renderBox.localToGlobal(Offset.zero);
      anchorRect = topLeft & renderBox.size;
    } else {
      anchorRect = Rect.fromLTWH(
        globalPosition?.dx ?? 16,
        globalPosition?.dy ?? 16,
        0,
        0,
      );
    }
  } else {
    anchorRect = Rect.fromLTWH(globalPosition!.dx, globalPosition.dy, 0, 0);
  }

  final hasSubtitles = items.any((i) => i.subtitle != null);
  final effectiveMinWidth = hasSubtitles
      ? (minWidth < 268 ? 268.0 : minWidth)
      : minWidth;
  final menuWidth = effectiveMinWidth.clamp(160.0, maxWidth);

  final estItemHeight = hasSubtitles ? 54.0 : 34.0;
  final estimatedHeight = items.length * estItemHeight + 16.0;
  final spaceBelow = screenSize.height - anchorRect.bottom - 16;
  final spaceAbove = anchorRect.top - 16;

  final openAbove = preferAbove
      ? (spaceAbove >= 120 || spaceAbove >= spaceBelow)
      : (spaceBelow < estimatedHeight && spaceAbove > spaceBelow);

  var left = alignRight ? anchorRect.right - menuWidth : anchorRect.left;
  left = left.clamp(
    12.0,
    (screenSize.width - menuWidth - 12.0).clamp(12.0, screenSize.width),
  );

  const gap = 6.0;
  final double? top = openAbove ? null : (anchorRect.bottom + gap);
  final double? bottom = openAbove
      ? (screenSize.height - anchorRect.top + gap)
      : null;
  final maxHeight =
      (openAbove
              ? (anchorRect.top - gap - 12)
              : (screenSize.height - anchorRect.bottom - gap - 12))
          .clamp(140.0, 460.0);

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss menu',
    barrierColor: CupertinoColors.transparent,
    transitionDuration: const Duration(milliseconds: 115),
    pageBuilder: (dialogContext, _, _) {
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(dialogContext).pop(),
        },
        child: Focus(
          autofocus: true,
          child: _CascadingPopupOverlay<T>(
            rootItems: items,
            rootLeft: left,
            rootTop: top,
            rootBottom: bottom,
            rootWidth: menuWidth,
            rootMaxHeight: maxHeight,
            screenSize: screenSize,
            onSelected: (value) => Navigator.of(dialogContext).pop(value),
            onDismiss: () => Navigator.of(dialogContext).pop(),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
          alignment: openAbove
              ? (alignRight ? Alignment.bottomRight : Alignment.bottomLeft)
              : (alignRight ? Alignment.topRight : Alignment.topLeft),
          child: child,
        ),
      );
    },
  );
}

class _ActiveSubmenuState<T> {
  const _ActiveSubmenuState({
    required this.parentIndex,
    required this.items,
    required this.parentRowRect,
    required this.parentMenuRect,
  });

  final int parentIndex;
  final List<DesktopMenuItem<T>> items;
  final Rect parentRowRect;
  final Rect parentMenuRect;
}

class _CascadingPopupOverlay<T> extends StatefulWidget {
  const _CascadingPopupOverlay({
    required this.rootItems,
    required this.rootLeft,
    required this.rootTop,
    required this.rootBottom,
    required this.rootWidth,
    required this.rootMaxHeight,
    required this.screenSize,
    required this.onSelected,
    required this.onDismiss,
  });

  final List<DesktopMenuItem<T>> rootItems;
  final double rootLeft;
  final double? rootTop;
  final double? rootBottom;
  final double rootWidth;
  final double rootMaxHeight;
  final Size screenSize;
  final ValueChanged<T> onSelected;
  final VoidCallback onDismiss;

  @override
  State<_CascadingPopupOverlay<T>> createState() =>
      _CascadingPopupOverlayState<T>();
}

class _CascadingPopupOverlayState<T> extends State<_CascadingPopupOverlay<T>> {
  final List<_ActiveSubmenuState<T>> _openSubmenus = [];
  Timer? _closeTimer;

  @override
  void dispose() {
    _closeTimer?.cancel();
    super.dispose();
  }

  void _cancelCloseTimer() {
    _closeTimer?.cancel();
    _closeTimer = null;
  }

  void _openSubmenuAtDepth(
    int depth,
    int itemIndex,
    List<DesktopMenuItem<T>> children,
    Rect rowRect,
    Rect menuRect,
  ) {
    _cancelCloseTimer();
    setState(() {
      if (_openSubmenus.length > depth) {
        _openSubmenus.removeRange(depth, _openSubmenus.length);
      }
      _openSubmenus.add(
        _ActiveSubmenuState<T>(
          parentIndex: itemIndex,
          items: children,
          parentRowRect: rowRect,
          parentMenuRect: menuRect,
        ),
      );
    });
  }

  void _scheduleCloseFromDepth(int depth) {
    _cancelCloseTimer();
    _closeTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      if (_openSubmenus.length > depth) {
        setState(() {
          _openSubmenus.removeRange(depth, _openSubmenus.length);
        });
      }
    });
  }

  void _closeFromDepthImmediate(int depth) {
    _cancelCloseTimer();
    if (_openSubmenus.length > depth) {
      setState(() {
        _openSubmenus.removeRange(depth, _openSubmenus.length);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onDismiss,
            onSecondaryTap: widget.onDismiss,
          ),
        ),
        // 一级菜单
        Positioned(
          left: widget.rootLeft,
          top: widget.rootTop,
          bottom: widget.rootBottom,
          child: _DesktopPopupMenuSurface<T>(
            depth: 0,
            width: widget.rootWidth,
            maxHeight: widget.rootMaxHeight,
            items: widget.rootItems,
            activeSubmenuIndex: _openSubmenus.isNotEmpty
                ? _openSubmenus[0].parentIndex
                : null,
            onEnterSurface: _cancelCloseTimer,
            onHoverLeaf: () => _scheduleCloseFromDepth(0),
            onOpenSubmenu: (idx, children, rowRect, menuRect) =>
                _openSubmenuAtDepth(0, idx, children, rowRect, menuRect),
            onSelected: widget.onSelected,
          ),
        ),
        // 多级级联子菜单
        for (var depth = 0; depth < _openSubmenus.length; depth++)
          _buildSubmenuPositioned(depth, _openSubmenus[depth]),
      ],
    );
  }

  Widget _buildSubmenuPositioned(int depth, _ActiveSubmenuState<T> sub) {
    final screen = widget.screenSize;
    final hasSubtitles = sub.items.any((i) => i.subtitle != null);
    final subWidth = hasSubtitles ? 256.0 : 212.0;
    final estHeight = (sub.items.length * (hasSubtitles ? 54.0 : 34.0) + 16.0)
        .clamp(60.0, 380.0);

    // 默认在父菜单右侧 4px 展开；右侧空间不足时自动翻转至左侧
    var left = sub.parentMenuRect.right + 4;
    if (left + subWidth > screen.width - 12) {
      left = sub.parentMenuRect.left - subWidth - 4;
    }
    left = left.clamp(
      12.0,
      (screen.width - subWidth - 12.0).clamp(12.0, screen.width),
    );

    // 垂直对齐到触发的父菜单行，底部不溢出窗口
    final desiredTop = sub.parentRowRect.top - 5;
    final overflowBottom = (desiredTop + estHeight) - (screen.height - 12);
    double? top;
    double? bottom;
    if (overflowBottom > 0) {
      bottom = 12.0;
    } else {
      top = desiredTop.clamp(
        12.0,
        (screen.height - 80).clamp(12.0, screen.height),
      );
    }
    final maxHeight = (screen.height - 28).clamp(140.0, 420.0);

    return Positioned(
      key: ValueKey('submenu_${depth}_${sub.parentIndex}'),
      left: left,
      top: top,
      bottom: bottom,
      child: _DesktopPopupMenuSurface<T>(
        depth: depth + 1,
        width: subWidth,
        maxHeight: maxHeight,
        items: sub.items,
        activeSubmenuIndex: _openSubmenus.length > depth + 1
            ? _openSubmenus[depth + 1].parentIndex
            : null,
        onEnterSurface: _cancelCloseTimer,
        onHoverLeaf: () => _closeFromDepthImmediate(depth + 1),
        onOpenSubmenu: (idx, children, rowRect, menuRect) =>
            _openSubmenuAtDepth(depth + 1, idx, children, rowRect, menuRect),
        onSelected: widget.onSelected,
      ),
    );
  }
}

class _DesktopPopupMenuSurface<T> extends StatefulWidget {
  const _DesktopPopupMenuSurface({
    required this.depth,
    required this.width,
    required this.maxHeight,
    required this.items,
    required this.activeSubmenuIndex,
    required this.onEnterSurface,
    required this.onHoverLeaf,
    required this.onOpenSubmenu,
    required this.onSelected,
  });

  final int depth;
  final double width;
  final double maxHeight;
  final List<DesktopMenuItem<T>> items;
  final int? activeSubmenuIndex;
  final VoidCallback onEnterSurface;
  final VoidCallback onHoverLeaf;
  final void Function(
    int index,
    List<DesktopMenuItem<T>> children,
    Rect rowRect,
    Rect menuRect,
  )
  onOpenSubmenu;
  final ValueChanged<T> onSelected;

  @override
  State<_DesktopPopupMenuSurface<T>> createState() =>
      _DesktopPopupMenuSurfaceState<T>();
}

class _DesktopPopupMenuSurfaceState<T>
    extends State<_DesktopPopupMenuSurface<T>> {
  final GlobalKey _surfaceKey = GlobalKey();

  Rect _resolveMenuRect() {
    final box = _surfaceKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return Rect.zero;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return MouseRegion(
      onEnter: (_) => widget.onEnterSurface(),
      child: Container(
        key: _surfaceKey,
        width: widget.width,
        constraints: BoxConstraints(maxHeight: widget.maxHeight),
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: tokens.border, width: 0.85),
          boxShadow: [
            BoxShadow(
              color: CupertinoColors.black.withValues(
                alpha: context.isDark ? 0.44 : 0.14,
              ),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < widget.items.length; i++) ...[
                if (widget.items[i].dividerBefore)
                  Container(
                    height: 0.6,
                    margin: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    color: tokens.borderSubtle,
                  ),
                _DesktopMenuItemTile<T>(
                  item: widget.items[i],
                  isSubmenuOpen: widget.activeSubmenuIndex == i,
                  onHover: (rowRect) {
                    final item = widget.items[i];
                    if (item.hasChildren && item.enabled) {
                      widget.onOpenSubmenu(
                        i,
                        item.children!,
                        rowRect,
                        _resolveMenuRect(),
                      );
                    } else {
                      widget.onHoverLeaf();
                    }
                  },
                  onTap: (rowRect) {
                    final item = widget.items[i];
                    if (!item.enabled) return;
                    if (item.hasChildren) {
                      widget.onOpenSubmenu(
                        i,
                        item.children!,
                        rowRect,
                        _resolveMenuRect(),
                      );
                      return;
                    }
                    final value = item.value;
                    if (value != null) {
                      widget.onSelected(value);
                    }
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopMenuItemTile<T> extends StatefulWidget {
  const _DesktopMenuItemTile({
    required this.item,
    required this.isSubmenuOpen,
    required this.onHover,
    required this.onTap,
  });

  final DesktopMenuItem<T> item;
  final bool isSubmenuOpen;
  final ValueChanged<Rect> onHover;
  final ValueChanged<Rect> onTap;

  @override
  State<_DesktopMenuItemTile<T>> createState() =>
      _DesktopMenuItemTileState<T>();
}

class _DesktopMenuItemTileState<T> extends State<_DesktopMenuItemTile<T>> {
  bool _hovered = false;

  Rect _resolveRowRect() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return Rect.zero;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final item = widget.item;
    final fg = !item.enabled
        ? tokens.textTertiary
        : item.color ??
              (item.isDestructive
                  ? tokens.danger
                  : item.isSelected
                  ? tokens.accent
                  : tokens.textPrimary);
    final hasSubtitle = item.subtitle != null && item.subtitle!.isNotEmpty;
    final highlighted = item.enabled && (_hovered || widget.isSubmenuOpen);

    return MouseRegion(
      cursor: item.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onHover(_resolveRowRect());
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onTap(_resolveRowRect()),
        child: Container(
          constraints: BoxConstraints(minHeight: hasSubtitle ? 46 : 32),
          padding: EdgeInsets.symmetric(
            horizontal: 10,
            vertical: hasSubtitle ? 7 : 5,
          ),
          decoration: BoxDecoration(
            color: highlighted
                ? (item.isDestructive ? tokens.dangerSoft : tokens.surfaceHover)
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            crossAxisAlignment: hasSubtitle
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              if (item.iconWidget != null) ...[
                Padding(
                  padding: EdgeInsets.only(top: hasSubtitle ? 2 : 0),
                  child: item.iconWidget!,
                ),
                const SizedBox(width: 8),
              ] else if (item.icon != null) ...[
                Padding(
                  padding: EdgeInsets.only(top: hasSubtitle ? 2 : 0),
                  child: Icon(item.icon, size: 14.5, color: fg),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: 13,
                        fontWeight: item.isSelected || hasSubtitle
                            ? FontWeight.w600
                            : FontWeight.w400,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    if (hasSubtitle) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: item.color != null
                              ? item.color!.withValues(alpha: 0.82)
                              : tokens.textSecondary,
                          fontSize: 11.5,
                          height: 1.32,
                          fontWeight: FontWeight.w400,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (item.hasChildren) ...[
                const SizedBox(width: 6),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 12,
                  color: tokens.textTertiary,
                ),
              ] else if (item.isSelected) ...[
                const SizedBox(width: 6),
                Padding(
                  padding: EdgeInsets.only(top: hasSubtitle ? 2 : 0),
                  child: Icon(
                    CupertinoIcons.checkmark_alt,
                    size: 14,
                    color: item.color ?? tokens.accent,
                  ),
                ),
              ],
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
    final tokens = AppTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;

    final showBelow = targetOffset.dy < 44;
    final targetRect = targetOffset & targetSize;

    _entry = OverlayEntry(
      builder: (_) => Positioned.fill(
        child: IgnorePointer(
          child: CustomSingleChildLayout(
            delegate: _DesktopTooltipPositionDelegate(
              targetRect: targetRect,
              showBelow: showBelow,
            ),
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
                maxLines: 2,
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

/// 基于真实渲染尺寸精准居中的桌面悬浮提示定位代理（避免靠近窗口边缘时向内飘移）
class _DesktopTooltipPositionDelegate extends SingleChildLayoutDelegate {
  const _DesktopTooltipPositionDelegate({
    required this.targetRect,
    required this.showBelow,
  });

  final Rect targetRect;
  final bool showBelow;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxW = math.max(40.0, math.min(260.0, constraints.maxWidth - 16.0));
    return BoxConstraints(maxWidth: maxW);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const margin = 8.0;
    const gap = 6.0;
    final desiredX = targetRect.center.dx - childSize.width / 2;
    final maxX = math.max(margin, size.width - childSize.width - margin);
    final dx = desiredX.clamp(margin, maxX);

    final desiredY = showBelow
        ? targetRect.bottom + gap
        : targetRect.top - childSize.height - gap;
    final maxY = math.max(margin, size.height - childSize.height - margin);
    final dy = desiredY.clamp(margin, maxY);

    return Offset(dx, dy);
  }

  @override
  bool shouldRelayout(covariant _DesktopTooltipPositionDelegate oldDelegate) {
    return oldDelegate.targetRect != targetRect ||
        oldDelegate.showBelow != showBelow;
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

/// 自适应确认弹窗：桌面端采用原生极简卡片对话框（左对齐文案、右对齐按钮、支持 Esc/Enter），移动端保持 iOS 原生 `CupertinoAlertDialog`
Future<bool> showAdaptiveConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  String? cancelLabel,
  bool isDestructive = false,
}) async {
  final l10n = context.l10n;
  final effectiveCancel = cancelLabel ?? l10n.cancel;

  if (!PlatformUtils.isDesktop && context.isCompactLayout) {
    final result = await showCupertinoDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(effectiveCancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: isDestructive,
            isDefaultAction: !isDestructive,
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  final result = await showCupertinoDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (dialogCtx) {
      final tokens = dialogCtx.tokens;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter): () =>
              Navigator.of(dialogCtx).pop(true),
        },
        child: DesktopDialogShell(
          maxWidth: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 13.5,
                  height: 1.5,
                  fontWeight: FontWeight.w400,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      minimumSize: const Size(32, 32),
                      color: tokens.surfaceSecondary,
                      borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                      onPressed: () => Navigator.of(dialogCtx).pop(false),
                      child: Text(
                        effectiveCancel,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      minimumSize: const Size(32, 32),
                      color: isDestructive ? tokens.danger : tokens.accent,
                      borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                      onPressed: () => Navigator.of(dialogCtx).pop(true),
                      child: Text(
                        confirmLabel,
                        style: TextStyle(
                          color: isDestructive
                              ? CupertinoColors.white
                              : tokens.onAccent,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
  return result ?? false;
}
