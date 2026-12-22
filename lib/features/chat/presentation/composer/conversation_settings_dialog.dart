import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../protocols/llm_protocol.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../assistants/application/assistant_service.dart';
import '../../application/chat_controller.dart';
import '../../domain/conversation_parameters.dart';

/// 会话级参数与系统提示词配置弹窗
///
/// 支持为当前对话单独配置 System Prompt、快速套用助手预设、调节采样温度、
/// 限制上下文携带消息数以及调整默认思考强度。
Future<void> showConversationSettingsDialog({
  required BuildContext context,
  ConversationEntity? conversation,
}) {
  return showCupertinoDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _ConversationSettingsDialog(conversation: conversation),
  );
}

class _ConversationSettingsDialog extends HookConsumerWidget {
  const _ConversationSettingsDialog({this.conversation});

  final ConversationEntity? conversation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final draft = ref.watch(chatDraftProvider);
    final assistants = ref.watch(assistantListProvider).value ?? const [];

    final initialParams = conversation != null
        ? ConversationParameters.fromJsonString(conversation!.parametersJson)
        : draft.parameters;
    final initialPrompt =
        conversation?.systemPromptOverride ?? draft.systemPromptOverride ?? '';

    final promptCtrl = useTextEditingController(text: initialPrompt);
    final useCustomTemp = useState(initialParams.temperature != null);
    final temperature = useState(initialParams.temperature ?? 0.7);
    final contextLimit = useState<int?>(initialParams.contextMessageLimit);
    final thinkingEffort = useState(initialParams.thinkingEffort);
    final selectedAssistantId = useState<String?>(
      conversation?.assistantId ?? draft.assistantId,
    );

    Future<void> handleSave() async {
      final nextParams = initialParams.copyWith(
        temperature: useCustomTemp.value ? temperature.value : null,
        clearTemperature: !useCustomTemp.value,
        contextMessageLimit: contextLimit.value,
        clearContextMessageLimit: contextLimit.value == null,
        thinkingEffort: thinkingEffort.value,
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

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: tokens.border, width: 0.9),
              boxShadow: [
                BoxShadow(
                  color: CupertinoColors.black.withValues(alpha: 0.22),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.sessionSettingsTitle,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 快速套用助手预设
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
                          GestureDetector(
                            onTap: () {
                              selectedAssistantId.value = a.id;
                              promptCtrl.text = a.systemPrompt;
                              if (a.temperature != null) {
                                useCustomTemp.value = true;
                                temperature.value = a.temperature!;
                              }
                              thinkingEffort.value = ThinkingEffort.fromStorage(
                                a.thinkingEffort,
                              );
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
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],

                  // 系统提示词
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
                  const SizedBox(height: 16),

                  // 思考模式强度
                  Text(
                    l10n.thinkingLabel,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: CupertinoSlidingSegmentedControl<ThinkingEffort>(
                      groupValue: thinkingEffort.value,
                      onValueChanged: (v) {
                        if (v != null) thinkingEffort.value = v;
                      },
                      children: {
                        ThinkingEffort.off: Text(l10n.thinkingEffortOff),
                        ThinkingEffort.low: Text(l10n.thinkingEffortLow),
                        ThinkingEffort.medium: Text(l10n.thinkingEffortMedium),
                        ThinkingEffort.high: Text(l10n.thinkingEffortHigh),
                      },
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 采样温度开关与滑块
                  Row(
                    children: [
                      Text(
                        l10n.temperatureLabel,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const Spacer(),
                      if (useCustomTemp.value)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Text(
                            temperature.value.toStringAsFixed(1),
                            style: TextStyle(
                              color: tokens.accent,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      CupertinoSwitch(
                        value: useCustomTemp.value,
                        activeTrackColor: tokens.accent,
                        onChanged: (v) => useCustomTemp.value = v,
                      ),
                    ],
                  ),
                  if (useCustomTemp.value)
                    SizedBox(
                      width: double.infinity,
                      child: CupertinoSlider(
                        value: temperature.value,
                        min: 0.0,
                        max: 2.0,
                        divisions: 20,
                        activeColor: tokens.accent,
                        onChanged: (v) => temperature.value = v,
                      ),
                    ),
                  const SizedBox(height: 12),

                  // 携带上下文消息数限制
                  Row(
                    children: [
                      Text(
                        l10n.contextLimitLabel,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        contextLimit.value == null
                            ? l10n.contextLimitUnlimited
                            : '${contextLimit.value}',
                        style: TextStyle(
                          color: tokens.accent,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final option in <int?>[null, 6, 12, 24, 50])
                        GestureDetector(
                          onTap: () => contextLimit.value = option,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: contextLimit.value == option
                                  ? tokens.accentSoft
                                  : tokens.surfaceSecondary,
                              borderRadius: BorderRadius.circular(
                                AppTokens.radiusSm,
                              ),
                            ),
                            child: Text(
                              option == null
                                  ? l10n.contextLimitUnlimited
                                  : '$option',
                              style: TextStyle(
                                color: contextLimit.value == option
                                    ? tokens.accent
                                    : tokens.textSecondary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),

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
                          vertical: 10,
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
          ),
        ),
      ),
    );
  }
}
