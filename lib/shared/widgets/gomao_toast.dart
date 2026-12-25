import 'dart:async';

import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

/// 跨平台轻提示（Toast）组件
///
/// 替代旧版仅支持移动端的 `fluttertoast`，基于 Flutter [Overlay] 实现，
/// 在 macOS / Windows / Linux / iOS / Android 上均呈现统一的 Apple 极简悬浮胶囊提示。
class GomaoToast {
  GomaoToast._();

  static OverlayEntry? _currentEntry;
  static Timer? _dismissTimer;

  /// 在当前界面顶部（桌面端）或底部上方（移动端）显示一条轻提示
  static void show(
    BuildContext context,
    String message, {
    IconData? icon,
    bool isError = false,
    Duration duration = const Duration(milliseconds: 2200),
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    _dismiss();

    final tokens = AppTokens.of(context);
    final entry = OverlayEntry(
      builder: (overlayContext) {
        final topInset = MediaQuery.paddingOf(overlayContext).top;
        return Positioned(
          top: topInset + 56,
          left: 24,
          right: 24,
          child: IgnorePointer(
            child: Center(
              child: _ToastPill(
                message: message,
                icon: icon,
                isError: isError,
                tokens: tokens,
              ),
            ),
          ),
        );
      },
    );

    _currentEntry = entry;
    overlay.insert(entry);
    _dismissTimer = Timer(duration, _dismiss);
  }

  static void _dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    _currentEntry?.remove();
    _currentEntry = null;
  }
}

class _ToastPill extends StatelessWidget {
  const _ToastPill({
    required this.message,
    required this.tokens,
    this.icon,
    this.isError = false,
  });

  final String message;
  final AppTokens tokens;
  final IconData? icon;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final borderColor = isError ? tokens.danger : tokens.border;
    final foreground = isError ? tokens.danger : tokens.textPrimary;

    return Container(
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusPill),
        border: Border.all(color: borderColor, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(alpha: 0.12),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: foreground),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: foreground,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
