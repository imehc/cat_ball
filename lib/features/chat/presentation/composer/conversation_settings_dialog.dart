import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../../shared/widgets/desktop_popup_menu.dart';
import '../../../../shared/widgets/gomao_toast.dart';
import '../../application/chat_controller.dart';
import '../../domain/conversation_parameters.dart';

/// 将 Token 数量格式化为紧凑人类可读字符串（如 `12.4K`、`128K`、`1M`）
String formatCompactTokens(int tokens) {
  if (tokens >= 1000000) {
    final m = tokens / 1000000;
    return m == m.roundToDouble() ? '${m.round()}M' : '${m.toStringAsFixed(1)}M';
  }
  if (tokens >= 1000) {
    final k = tokens / 1000;
    return k >= 100 || k == k.roundToDouble()
        ? '${k.round()}K'
        : '${k.toStringAsFixed(1)}K';
  }
  return '$tokens';
}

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

    final contextTokenLimit = useState<int?>(currentParams.contextTokenLimit);
    final autoCompact = useState(currentParams.autoCompactContext);
    final compacting = useState(false);

    final effectiveLimit =
        contextTokenLimit.value ?? activeModel?.contextWindow ?? 128000;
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

    Future<void> persistParams({
      int? nextLimit,
      bool clearLimit = false,
      bool? nextAutoCompact,
    }) {
      final updated = currentParams.copyWith(
        contextTokenLimit: nextLimit,
        clearContextTokenLimit: clearLimit,
        autoCompactContext: nextAutoCompact ?? autoCompact.value,
      );
      return ref
          .read(chatControllerProvider.notifier)
          .updateConversationSettings(
            conversationId: conversation?.id,
            parameters: updated,
          );
    }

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
          const SizedBox(height: 14),

          // 上下文上限选项（点击即生效）
          Text(
            l10n.contextWindowSettingLabel,
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final opt in <int?>[null, 32000, 64000, 128000, 200000])
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () {
                      contextTokenLimit.value = opt;
                      persistParams(nextLimit: opt, clearLimit: opt == null);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: contextTokenLimit.value == opt
                            ? tokens.accentSoft
                            : tokens.surfaceSecondary,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: contextTokenLimit.value == opt
                              ? tokens.accent
                              : tokens.borderSubtle,
                          width: 0.7,
                        ),
                      ),
                      child: Text(
                        opt == null
                            ? l10n.contextWindowAuto
                            : formatCompactTokens(opt),
                        style: TextStyle(
                          color: contextTokenLimit.value == opt
                              ? tokens.accent
                              : tokens.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Container(height: 0.6, color: tokens.borderSubtle),
          const SizedBox(height: 12),

          // 自动压缩开关（切换即生效）
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.autoCompactContextTitle,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.autoCompactContextSubtitle,
                      style: TextStyle(
                        color: tokens.textTertiary,
                        fontSize: 11.5,
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CupertinoSwitch(
                value: autoCompact.value,
                activeTrackColor: tokens.accent,
                onChanged: (v) {
                  autoCompact.value = v;
                  persistParams(nextAutoCompact: v);
                },
              ),
            ],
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
