import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../../shared/widgets/desktop_popup_menu.dart';
import '../../../../shared/widgets/gomao_toast.dart';
import '../../../assistants/application/assistant_service.dart';
import '../../application/chat_controller.dart';
import '../../domain/conversation_parameters.dart';

/// 会话级上下文、自动压缩、权限模式与系统提示词配置弹窗
Future<void> showConversationSettingsDialog({
  required BuildContext context,
  ConversationEntity? conversation,
  ModelConfigEntity? activeModel,
}) {
  return showCupertinoDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _ConversationSettingsDialog(
      conversation: conversation,
      activeModel: activeModel,
    ),
  );
}

class _ConversationSettingsDialog extends HookConsumerWidget {
  const _ConversationSettingsDialog({
    this.conversation,
    this.activeModel,
  });

  final ConversationEntity? conversation;
  final ModelConfigEntity? activeModel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final draft = ref.watch(chatDraftProvider);
    final assistants = ref.watch(assistantListProvider).value ?? const [];

    final convId = conversation?.id;
    final allMessages = convId == null
        ? const <MessageEntity>[]
        : (ref.watch(conversationMessagesProvider(convId)).value ??
              const <MessageEntity>[]);

    final initialParams = conversation != null
        ? ConversationParameters.fromJsonString(conversation!.parametersJson)
        : draft.parameters;
    final initialPrompt =
        conversation?.systemPromptOverride ?? draft.systemPromptOverride ?? '';

    final promptCtrl = useTextEditingController(text: initialPrompt);
    final contextTokenLimit = useState<int?>(initialParams.contextTokenLimit);
    final autoCompact = useState(initialParams.autoCompactContext);
    final permissionMode = useState(initialParams.permissionMode);
    final compacting = useState(false);
    final selectedAssistantId = useState<String?>(
      conversation?.assistantId ?? draft.assistantId,
    );

    final effectiveLimit =
        contextTokenLimit.value ?? activeModel?.contextWindow ?? 128000;
    final estimatedTokens = estimateConversationContextTokens(
      allMessages: allMessages,
      parameters: initialParams,
      systemPrompt: promptCtrl.text,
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

    Future<void> handleSave() async {
      final nextParams = initialParams.copyWith(
        contextTokenLimit: contextTokenLimit.value,
        clearContextTokenLimit: contextTokenLimit.value == null,
        autoCompactContext: autoCompact.value,
        permissionMode: permissionMode.value,
      );
      await ref
          .read(chatControllerProvider.notifier)
          .updateConversationSettings(
            conversationId: conversation?.id,
            systemPromptOverride: promptCtrl.text,
            clearSystemPrompt: promptCtrl.text.trim().isEmpty,
            assistantId: selectedAssistantId.value,
            parameters: nextParams,
          );
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    }

    return DesktopDialogShell(
      maxWidth: 480,
      maxHeight: 650,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  l10n.sessionSettingsTitle,
                  style: TextStyle(
                    color: tokens.textPrimary,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.none,
                  ),
                ),
                const Spacer(),
                DesktopIconButton(
                  icon: CupertinoIcons.xmark,
                  size: 28,
                  iconSize: 14,
                  semanticLabel: l10n.close,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 1. 上下文用量与自动压缩卡片
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: tokens.surfaceSecondary.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: tokens.borderSubtle, width: 0.7),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        l10n.contextUsageLabel,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${formatCompactTokens(estimatedTokens)} / ${formatCompactTokens(effectiveLimit)} ($usagePercent%)',
                        style: TextStyle(
                          color: ringColor,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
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
                  const SizedBox(height: 12),
                  Text(
                    l10n.contextWindowSettingLabel,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final opt in <int?>[
                        null,
                        32000,
                        64000,
                        128000,
                        200000,
                      ])
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => contextTokenLimit.value = opt,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: contextTokenLimit.value == opt
                                    ? tokens.accentSoft
                                    : tokens.surface,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: contextTokenLimit.value == opt
                                      ? tokens.accent
                                      : tokens.border,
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
                  const SizedBox(height: 12),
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
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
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
                        onChanged: (v) => autoCompact.value = v,
                      ),
                    ],
                  ),
                  if (convId != null && allMessages.length > 4) ...[
                    const SizedBox(height: 10),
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
            ),
            const SizedBox(height: 14),

            // 2. 权限模式选择（与底部操作栏同步）
            Text(
              l10n.permissionModeLabel,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 8),
            Column(
              children: [
                _PermissionOptionTile(
                  title: l10n.permissionAskTitle,
                  subtitle: l10n.permissionAskSubtitle,
                  selected:
                      permissionMode.value == AgentPermissionMode.askApproval,
                  onTap: () =>
                      permissionMode.value = AgentPermissionMode.askApproval,
                ),
                const SizedBox(height: 6),
                _PermissionOptionTile(
                  title: l10n.permissionSmartTitle,
                  subtitle: l10n.permissionSmartSubtitle,
                  selected:
                      permissionMode.value == AgentPermissionMode.autoSafe,
                  onTap: () =>
                      permissionMode.value = AgentPermissionMode.autoSafe,
                ),
                const SizedBox(height: 6),
                _PermissionOptionTile(
                  title: l10n.permissionFullTitle,
                  subtitle: l10n.permissionFullSubtitle,
                  selected:
                      permissionMode.value == AgentPermissionMode.fullAccess,
                  isWarning: true,
                  onTap: () =>
                      permissionMode.value = AgentPermissionMode.fullAccess,
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 3. 助手预设与系统提示词
            if (assistants.isNotEmpty) ...[
              Text(
                l10n.applyAssistantPreset,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final a in assistants)
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () {
                          selectedAssistantId.value = a.id;
                          promptCtrl.text = a.systemPrompt;
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: selectedAssistantId.value == a.id
                                ? tokens.accentSoft
                                : tokens.surfaceSecondary,
                            borderRadius: BorderRadius.circular(
                              AppTokens.radiusPill,
                            ),
                            border: Border.all(
                              color: selectedAssistantId.value == a.id
                                  ? tokens.accent
                                  : tokens.borderSubtle,
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            a.name,
                            style: TextStyle(
                              color: selectedAssistantId.value == a.id
                                  ? tokens.accent
                                  : tokens.textPrimary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],

            Text(
              l10n.systemPromptLabel,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 6),
            CupertinoTextField(
              controller: promptCtrl,
              placeholder: l10n.systemPromptHint,
              minLines: 3,
              maxLines: 6,
              padding: const EdgeInsets.all(10),
            ),
            const SizedBox(height: 18),

            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                CupertinoButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.cancel),
                ),
                const SizedBox(width: 8),
                CupertinoButton(
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 9,
                  ),
                  onPressed: handleSave,
                  child: Text(
                    l10n.save,
                    style: TextStyle(
                      color: tokens.onAccent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionOptionTile extends StatelessWidget {
  const _PermissionOptionTile({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.isWarning = false,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final warningColor = context.isDark
        ? const Color(0xFFF59E0B)
        : const Color(0xFF9A3412);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? (isWarning
                      ? warningColor.withValues(alpha: 0.1)
                      : tokens.surfaceSelected)
                : tokens.surfaceSecondary.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            border: Border.all(
              color: selected
                  ? (isWarning ? warningColor : tokens.accent)
                  : tokens.borderSubtle,
              width: 0.8,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: isWarning ? warningColor : tokens.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: isWarning
                            ? warningColor.withValues(alpha: 0.85)
                            : tokens.textSecondary,
                        fontSize: 12,
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 16,
                  color: isWarning ? warningColor : tokens.accent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 将 Token 数量格式化为紧凑字符串（如 `12.4K`、`128K`）
String formatCompactTokens(int tokens) {
  if (tokens >= 1000000) {
    final v = tokens / 1000000;
    return '${v == v.roundToDouble() ? v.toInt() : v.toStringAsFixed(1)}M';
  }
  if (tokens >= 1000) {
    final v = tokens / 1000;
    return '${v == v.roundToDouble() ? v.toInt() : v.toStringAsFixed(1)}K';
  }
  return '$tokens';
}
