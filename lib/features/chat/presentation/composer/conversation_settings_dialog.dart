import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/utils/text_utils.dart';
import 'package:cat_ball/features/chat/application/chat_controller.dart';
import 'package:cat_ball/features/chat/domain/conversation_parameters.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// 将 Token 数量格式化为紧凑人类可读字符串（如 `12.4k`、`128k`、`1m`）
String formatCompactTokens(int tokens) => TextUtils.formatCompactTokens(tokens);

/// 弹出「上下文与用量」面板（桌面端传入 [anchorKey] 时贴合锚点弹出，不含权限模式与助手预设）
Future<void> showConversationSettingsDialog({
  required BuildContext context,
  ConversationEntity? conversation,
  ModelConfigEntity? activeModel,
  GlobalKey? anchorKey,
  bool preferAbove = true,
  bool alignRight = true,
}) {
  if (!context.isCompactLayout && anchorKey != null) {
    final box = anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.attached) {
      final screenSize = MediaQuery.sizeOf(context);
      final anchorRect = box.localToGlobal(Offset.zero) & box.size;
      const popoverWidth = 340.0;
      const gap = 6.0;

      final spaceBelow = screenSize.height - anchorRect.bottom - 16;
      final spaceAbove = anchorRect.top - 16;
      final openAbove = preferAbove
          ? (spaceAbove >= 180 || spaceAbove >= spaceBelow)
          : (spaceBelow < 260 && spaceAbove > spaceBelow);

      var left = alignRight
          ? anchorRect.right - popoverWidth
          : anchorRect.left;
      left = left.clamp(
        12.0,
        (screenSize.width - popoverWidth - 12.0).clamp(12.0, screenSize.width),
      );

      final double? top = openAbove ? null : anchorRect.bottom + gap;
      final double? bottom = openAbove
          ? screenSize.height - anchorRect.top + gap
          : null;

      return showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss context usage popover',
        barrierColor: CupertinoColors.transparent,
        transitionDuration: const Duration(milliseconds: 115),
        pageBuilder: (dialogCtx, _, _) {
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  Navigator.of(dialogCtx).pop(),
            },
            child: Focus(
              autofocus: true,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => Navigator.of(dialogCtx).pop(),
                      onSecondaryTap: () => Navigator.of(dialogCtx).pop(),
                    ),
                  ),
                  Positioned(
                    left: left,
                    top: top,
                    bottom: bottom,
                    child: SizedBox(
                      width: popoverWidth,
                      child: _ContextUsageCard(
                        conversation: conversation,
                        activeModel: activeModel,
                        isPopover: true,
                      ),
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
  }

  // 移动端紧凑屏改用原生贴底半屏 Sheet（带顶部拖拽把手与底部安全区），单手拇指更易操作
  if (context.isCompactLayout) {
    return showCupertinoModalPopup<void>(
      context: context,
      barrierDismissible: true,
      builder: (sheetCtx) {
        final tokens = sheetCtx.tokens;
        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            border: Border(
              top: BorderSide(color: tokens.borderSubtle, width: 0.7),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 9, bottom: 2),
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                _ContextUsageCard(
                  conversation: conversation,
                  activeModel: activeModel,
                  isPopover: true,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  return showCupertinoDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => DesktopDialogShell(
      maxWidth: 380,
      padding: EdgeInsets.zero,
      child: _ContextUsageCard(
        conversation: conversation,
        activeModel: activeModel,
        isPopover: false,
      ),
    ),
  );
}

class _ContextUsageCard extends HookConsumerWidget {
  const _ContextUsageCard({
    this.conversation,
    this.activeModel,
    required this.isPopover,
  });

  final ConversationEntity? conversation;
  final ModelConfigEntity? activeModel;
  final bool isPopover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final draft = ref.watch(chatDraftProvider);

    final convId = conversation?.id;
    final allMessages = convId == null
        ? const <MessageEntity>[]
        : (ref.watch(conversationMessagesProvider(convId)).value ??
              const <MessageEntity>[]);

    final currentParams = conversation != null
        ? ConversationParameters.fromJsonString(conversation!.parametersJson)
        : draft.parameters;

    final compacting = useState(false);

    final effectiveLimit = currentParams.effectiveContextLimit(
      activeModel?.contextWindow,
    );
    final estimatedTokens = estimateConversationContextTokens(
      allMessages: allMessages,
      parameters: currentParams,
      systemPrompt:
          conversation?.systemPromptOverride ?? draft.systemPromptOverride,
    );
    final usageRatio = effectiveLimit > 0
        ? (estimatedTokens / effectiveLimit).clamp(0.0, 1.0)
        : 0.0;
    final usagePercent = (usageRatio * 100).round();
    final ringColor = usageRatio >= 0.85
        ? tokens.danger
        : usageRatio >= 0.65
        ? tokens.warning
        : tokens.accent;

    Future<void> handleCompactNow() async {
      if (convId == null || compacting.value) return;
      compacting.value = true;
      try {
        final didCompact = await ref
            .read(chatControllerProvider.notifier)
            .compactConversationContext(convId);
        if (context.mounted) {
          GomaoToast.show(
            context,
            didCompact ? l10n.contextCompacted : l10n.contextNothingToCompact,
            icon: CupertinoIcons.checkmark_circle_fill,
          );
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      } finally {
        if (context.mounted) compacting.value = false;
      }
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: isPopover
          ? BoxDecoration(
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
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标题 + 用量数字
          Row(
            children: [
              Text(
                l10n.sessionSettingsTitle,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.none,
                ),
              ),
              const Spacer(),
              Text(
                '${formatCompactTokens(estimatedTokens)} / ${formatCompactTokens(effectiveLimit)} ($usagePercent%)',
                style: TextStyle(
                  color: ringColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // 进度条
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 6,
              child: Stack(
                children: [
                  Container(color: tokens.borderSubtle),
                  FractionallySizedBox(
                    widthFactor: usageRatio,
                    child: Container(color: ringColor),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // 自动压缩说明（默认始终开启，无需额外开关）
          Text(
            l10n.autoCompactContextSubtitle,
            style: TextStyle(
              color: tokens.textTertiary,
              fontSize: 11.5,
              height: 1.4,
              decoration: TextDecoration.none,
              fontWeight: FontWeight.w400,
            ),
          ),

          if (convId != null && allMessages.length > 4) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: CupertinoButton.tinted(
                padding: const EdgeInsets.symmetric(vertical: 7),
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                onPressed: compacting.value ? null : handleCompactNow,
                child: compacting.value
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CupertinoActivityIndicator(radius: 6),
                          const SizedBox(width: 6),
                          Text(
                            l10n.compactingContext,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ],
                      )
                    : Text(
                        l10n.compactContextNow,
                        style: const TextStyle(fontSize: 12.5),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
