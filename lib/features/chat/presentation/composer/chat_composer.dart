import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/network/llm_exception.dart';
import '../../../../core/utils/platform_utils.dart';
import '../../../../protocols/llm_protocol.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../../shared/widgets/gomao_toast.dart';
import '../../../settings/domain/app_settings.dart';
import '../../application/chat_controller.dart';
import '../../domain/conversation_parameters.dart';
import 'conversation_settings_dialog.dart';

/// 现代多行复合对话输入面板
///
/// 针对桌面端与移动端差异化打磨输入体验：
/// - **多行自适应**：随内容从 1 行平滑增长至 6 行后内部滚动，彻底告别旧版固定 40px 单行框；
/// - **桌面端键盘行为**：读取 `appSettings.sendWithEnter`，支持 `Enter` 发送 / `Shift+Enter` 换行，
///   或关闭后切换为 `Enter` 换行 / `Cmd(Ctrl)+Enter` 发送；
/// - **移动端**：软键盘回车自然换行，右侧提供醒目的发送/停止按钮；
/// - **快捷工具条**：支持一键切换深度思考强度（关闭 / 轻度 / 均衡 / 深度）与打开会话参数弹窗。
class ChatComposer extends HookConsumerWidget {
  const ChatComposer({
    super.key,
    required this.activeConversation,
    required this.activeModel,
    required this.isStreaming,
    this.onOpenProviderSettings,
  });

  final ConversationEntity? activeConversation;
  final ModelConfigEntity? activeModel;
  final bool isStreaming;
  final VoidCallback? onOpenProviderSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController();
    final focusNode = useFocusNode();
    final hasText = useState(false);
    final settings = ref.watch(appSettingsProvider);
    final draft = ref.watch(chatDraftProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;

    useEffect(() {
      void listener() {
        final next = controller.text.trim().isNotEmpty;
        if (hasText.value != next) hasText.value = next;
      }

      controller.addListener(listener);
      return () => controller.removeListener(listener);
    }, [controller]);

    final currentParams = activeConversation != null
        ? ConversationParameters.fromJsonString(
            activeConversation!.parametersJson,
          )
        : draft.parameters;

    Future<void> handleSend() async {
      final text = controller.text.trim();
      if (text.isEmpty || isStreaming) return;
      controller.clear();
      try {
        await ref.read(chatControllerProvider.notifier).sendMessage(text: text);
      } on LlmException catch (err) {
        if (context.mounted) {
          GomaoToast.show(
            context,
            err.message,
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            isError: true,
          );
          if (err.kind == LlmErrorKind.unsupported) {
            onOpenProviderSettings?.call();
          }
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      }
    }

    void handleStop() {
      final convId = activeConversation?.id;
      if (convId != null) {
        ref.read(chatControllerProvider.notifier).stopGeneration(convId);
      }
    }

    Future<void> handleCycleThinkingEffort() async {
      final order = ThinkingEffort.values;
      final nextIndex =
          (order.indexOf(currentParams.thinkingEffort) + 1) % order.length;
      final nextEffort = order[nextIndex];
      await ref
          .read(chatControllerProvider.notifier)
          .updateConversationSettings(
            conversationId: activeConversation?.id,
            parameters: currentParams.copyWith(thinkingEffort: nextEffort),
          );
    }

    /// 桌面端键盘拦截：区分 Enter 发送 vs Shift+Enter 换行 vs Cmd/Ctrl+Enter 发送
    KeyEventResult handleKeyEvent(FocusNode node, KeyEvent event) {
      if (!PlatformUtils.isDesktop) return KeyEventResult.ignored;
      if (event is! KeyDownEvent) return KeyEventResult.ignored;

      final isEnter =
          event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter;
      if (!isEnter) return KeyEventResult.ignored;

      final hardware = HardwareKeyboard.instance;
      final hasShift = hardware.isShiftPressed;
      final hasPrimaryMod = PlatformUtils.isApple
          ? hardware.isMetaPressed
          : hardware.isControlPressed;

      if (settings.sendWithEnter) {
        // 默认 Enter 直接发送，Shift+Enter 插入换行
        if (!hasShift && !hardware.isAltPressed) {
          handleSend();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      } else {
        // 关闭直接发送时：仅 Cmd/Ctrl + Enter 发送，普通 Enter 换行
        if (hasPrimaryMod) {
          handleSend();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
    }

    final effortLabel = switch (currentParams.thinkingEffort) {
      ThinkingEffort.off => l10n.thinkingEffortOff,
      ThinkingEffort.low => l10n.thinkingEffortLow,
      ThinkingEffort.medium => l10n.thinkingEffortMedium,
      ThinkingEffort.high => l10n.thinkingEffortHigh,
    };
    final thinkingOn = currentParams.thinkingEffort != ThinkingEffort.off;
    final showThinkingToggle = activeModel?.supportsReasoning ?? true;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          border: Border.all(color: tokens.border, width: 0.9),
          boxShadow: [
            BoxShadow(
              color: CupertinoColors.black.withValues(
                alpha: context.isDark ? 0.24 : 0.06,
              ),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Focus(
              onKeyEvent: handleKeyEvent,
              child: CupertinoTextField(
                controller: controller,
                focusNode: focusNode,
                placeholder: l10n.inputPlaceholder,
                minLines: 1,
                maxLines: 6,
                textInputAction: TextInputAction.newline,
                decoration: null,
                padding: const EdgeInsets.symmetric(vertical: 4),
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 15,
                  height: 1.45,
                ),
                placeholderStyle: TextStyle(
                  color: tokens.textTertiary,
                  fontSize: 15,
                ),
              ),
            ),
            const SizedBox(height: 8),
            // 底部快捷工具栏（思考模式档位 + 会话参数设置 + 发送/停止主按钮）
            Row(
              children: [
                if (showThinkingToggle) ...[
                  GestureDetector(
                    onTap: handleCycleThinkingEffort,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: thinkingOn
                            ? tokens.accentSoft
                            : tokens.surfaceSecondary,
                        borderRadius: BorderRadius.circular(
                          AppTokens.radiusPill,
                        ),
                        border: Border.all(
                          color: thinkingOn
                              ? tokens.accent.withValues(alpha: 0.5)
                              : tokens.borderSubtle,
                          width: 0.7,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.lightbulb,
                            size: 13.5,
                            color: thinkingOn
                                ? tokens.accent
                                : tokens.textSecondary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '${l10n.thinkingLabel}: $effortLabel',
                            style: TextStyle(
                              color: thinkingOn
                                  ? tokens.accent
                                  : tokens.textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                CupertinoButton(
                  padding: const EdgeInsets.all(6),
                  minimumSize: const Size(32, 32),
                  onPressed: () {
                    showConversationSettingsDialog(
                      context: context,
                      conversation: activeConversation,
                    );
                  },
                  child: Icon(
                    CupertinoIcons.slider_horizontal_3,
                    size: 17,
                    color: tokens.textSecondary,
                  ),
                ),
                const Spacer(),
                // 生成中显示红色停止按钮，空闲时显示发送按钮
                if (isStreaming)
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    minimumSize: const Size(36, 36),
                    color: tokens.danger,
                    borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                    onPressed: handleStop,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          CupertinoIcons.stop_fill,
                          size: 13,
                          color: CupertinoColors.white,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          l10n.stopGenerating,
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  CupertinoButton(
                    padding: const EdgeInsets.all(8),
                    minimumSize: const Size(36, 36),
                    color: hasText.value
                        ? tokens.accent
                        : tokens.surfaceSecondary,
                    borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                    onPressed: hasText.value ? handleSend : null,
                    child: Icon(
                      CupertinoIcons.arrow_up,
                      size: 16,
                      color: hasText.value
                          ? tokens.onAccent
                          : tokens.textTertiary,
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
