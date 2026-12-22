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
import '../../../attachments/application/attachment_picker_service.dart';
import '../../../attachments/presentation/attachment_widgets.dart';
import '../../../settings/domain/app_settings.dart';
import '../../application/chat_controller.dart';
import '../../application/voice_and_export_service.dart';
import '../../domain/conversation_parameters.dart';
import 'conversation_settings_dialog.dart';

/// 现代多行复合对话输入面板
///
/// 针对桌面端与移动端差异化打磨输入与多模态体验：
/// - **多行自适应**：随内容从 1 行平滑增长至 6 行后内部滚动；
/// - **多模态附件**：支持相册/拍照/多文件拾取、桌面端 `Cmd/Ctrl + V` 直接粘贴剪贴板图片及窗口拖拽上传；
/// - **语音转写**：点击麦克风一键开始/结束录音并转写填入输入框；
/// - **桌面端键盘行为**：读取 `appSettings.sendWithEnter`，支持 `Enter` 发送 / `Shift+Enter` 换行；
/// - **快捷工具条**：一键切换深度思考强度（关闭 / 轻度 / 均衡 / 深度）与打开会话参数弹窗。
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
    final isRecording = useState(false);
    final isTranscribing = useState(false);

    final settings = ref.watch(appSettingsProvider);
    final draft = ref.watch(chatDraftProvider);
    final pendingAttachments = ref.watch(pendingAttachmentsProvider);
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

    final canSend = hasText.value || pendingAttachments.isNotEmpty;

    void applyPickResult(PickAttachmentsResult result) {
      if (result.attachments.isNotEmpty) {
        ref
            .read(pendingAttachmentsProvider.notifier)
            .addAll(result.attachments);
      }
      if (result.skippedTooLarge > 0 && context.mounted) {
        GomaoToast.show(context, l10n.attachmentTooLarge, isError: true);
      }
    }

    Future<void> handlePasteImage({bool showEmptyToast = false}) async {
      final image = await ref
          .read(attachmentPickerServiceProvider)
          .readClipboardImage();
      if (image != null) {
        ref.read(pendingAttachmentsProvider.notifier).addAll([image]);
      } else if (showEmptyToast && context.mounted) {
        GomaoToast.show(context, l10n.clipboardNoImage);
      }
    }

    Future<void> handlePickAttachments() async {
      final picker = ref.read(attachmentPickerServiceProvider);
      if (PlatformUtils.isDesktop) {
        await showCupertinoModalPopup<void>(
          context: context,
          builder: (sheetCtx) => CupertinoActionSheet(
            title: Text(l10n.attachFile),
            actions: [
              CupertinoActionSheetAction(
                onPressed: () async {
                  Navigator.of(sheetCtx).pop();
                  applyPickResult(await picker.pickFiles());
                },
                child: Text(l10n.chooseFiles),
              ),
              CupertinoActionSheetAction(
                onPressed: () async {
                  Navigator.of(sheetCtx).pop();
                  await handlePasteImage(showEmptyToast: true);
                },
                child: Text(l10n.pasteImage),
              ),
            ],
            cancelButton: CupertinoActionSheetAction(
              onPressed: () => Navigator.of(sheetCtx).pop(),
              child: Text(l10n.cancel),
            ),
          ),
        );
        return;
      }

      // 移动端提供相册、拍照与系统文件三种选择
      await showCupertinoModalPopup<void>(
        context: context,
        builder: (sheetCtx) => CupertinoActionSheet(
          title: Text(l10n.attachFile),
          actions: [
            CupertinoActionSheetAction(
              onPressed: () async {
                Navigator.of(sheetCtx).pop();
                applyPickResult(await picker.pickImagesFromGallery());
              },
              child: Text(l10n.pickImageGallery),
            ),
            CupertinoActionSheetAction(
              onPressed: () async {
                Navigator.of(sheetCtx).pop();
                applyPickResult(await picker.takePhoto());
              },
              child: Text(l10n.takePhoto),
            ),
            CupertinoActionSheetAction(
              onPressed: () async {
                Navigator.of(sheetCtx).pop();
                applyPickResult(await picker.pickFiles());
              },
              child: Text(l10n.chooseFiles),
            ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.of(sheetCtx).pop(),
            child: Text(l10n.cancel),
          ),
        ),
      );
    }

    Future<void> handleVoiceToggle() async {
      if (isTranscribing.value) return;
      final voice = ref.read(voiceTranscriptionServiceProvider);

      if (!isRecording.value) {
        final started = await voice.startRecording();
        if (started) {
          isRecording.value = true;
          if (context.mounted) {
            GomaoToast.show(
              context,
              l10n.voiceRecording,
              icon: CupertinoIcons.mic_fill,
            );
          }
        }
        return;
      }

      // 停止录音并调用转写
      isRecording.value = false;
      final audioPath = await voice.stopRecording();
      if (audioPath == null) return;

      isTranscribing.value = true;
      try {
        final text = await voice.transcribeFile(audioPath);
        if (text.isNotEmpty) {
          final prefix = controller.text.isEmpty ? '' : '${controller.text} ';
          controller.text = '$prefix$text';
          controller.selection = TextSelection.collapsed(
            offset: controller.text.length,
          );
        }
      } on LlmException catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, err.message, isError: true);
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      } finally {
        isTranscribing.value = false;
      }
    }

    Future<void> handleSend() async {
      final text = controller.text.trim();
      if ((text.isEmpty && pendingAttachments.isEmpty) || isStreaming) return;
      final attachments = ref
          .read(pendingAttachmentsProvider.notifier)
          .takeAll();
      controller.clear();
      try {
        await ref
            .read(chatControllerProvider.notifier)
            .sendMessage(text: text, attachments: attachments);
      } on LlmException catch (err) {
        // 发送前校验失败（如未配模型）恢复草稿与附件，避免用户重新输入
        if (controller.text.isEmpty && text.isNotEmpty) {
          controller.text = text;
        }
        if (attachments.isNotEmpty) {
          ref.read(pendingAttachmentsProvider.notifier).addAll(attachments);
        }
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

    Future<void> handleToggleWebSearch() async {
      await ref
          .read(chatControllerProvider.notifier)
          .updateConversationSettings(
            conversationId: activeConversation?.id,
            parameters: currentParams.copyWith(
              enableWebSearch: !currentParams.enableWebSearch,
            ),
          );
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

    /// 桌面端键盘拦截：支持 Cmd/Ctrl + V 直接粘贴图片，以及 Enter / Shift+Enter 发送策略
    KeyEventResult handleKeyEvent(FocusNode node, KeyEvent event) {
      if (!PlatformUtils.isDesktop) return KeyEventResult.ignored;
      if (event is! KeyDownEvent) return KeyEventResult.ignored;

      final hardware = HardwareKeyboard.instance;
      final hasPrimaryMod = PlatformUtils.isApple
          ? hardware.isMetaPressed
          : hardware.isControlPressed;

      // Cmd/Ctrl + V：尝试检查剪贴板图片，若有图片则自动转为附件（纯文本仍交由输入框原生粘贴）
      if (hasPrimaryMod && event.logicalKey == LogicalKeyboardKey.keyV) {
        handlePasteImage(showEmptyToast: false);
        return KeyEventResult.ignored;
      }

      final isEnter =
          event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter;
      if (!isEnter) return KeyEventResult.ignored;

      final hasShift = hardware.isShiftPressed;

      if (settings.sendWithEnter) {
        if (!hasShift && !hardware.isAltPressed) {
          handleSend();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      } else {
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
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 待发送图片与文档附件预览条
            DraftAttachmentStrip(
              attachments: pendingAttachments,
              onRemove: (id) {
                ref.read(pendingAttachmentsProvider.notifier).removeById(id);
              },
            ),
            Focus(
              onKeyEvent: handleKeyEvent,
              child: CupertinoTextField(
                controller: controller,
                focusNode: focusNode,
                placeholder: isTranscribing.value
                    ? l10n.voiceTranscribing
                    : isRecording.value
                    ? l10n.voiceRecording
                    : l10n.inputPlaceholder,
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
                  color: isRecording.value
                      ? tokens.danger
                      : tokens.textTertiary,
                  fontSize: 15,
                ),
              ),
            ),
            const SizedBox(height: 8),
            // 底部快捷工具栏（附件 + 语音 + 思考模式档位 + 会话参数 + 发送/停止按钮）
            Row(
              children: [
                CupertinoButton(
                  padding: const EdgeInsets.all(6),
                  minimumSize: const Size(32, 32),
                  onPressed: handlePickAttachments,
                  child: Icon(
                    CupertinoIcons.paperclip,
                    size: 18,
                    color: tokens.textSecondary,
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.all(6),
                  minimumSize: const Size(32, 32),
                  onPressed: handleVoiceToggle,
                  child: isTranscribing.value
                      ? const CupertinoActivityIndicator(radius: 7)
                      : Icon(
                          isRecording.value
                              ? CupertinoIcons.stop_circle_fill
                              : CupertinoIcons.mic,
                          size: 18,
                          color: isRecording.value
                              ? tokens.danger
                              : tokens.textSecondary,
                        ),
                ),
                const SizedBox(width: 4),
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
                  const SizedBox(width: 4),
                ],
                // 联网搜索开关胶囊（原生联网或外置 Tavily / SearXNG 通用生效）
                GestureDetector(
                  onTap: handleToggleWebSearch,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: currentParams.enableWebSearch
                          ? tokens.accentSoft
                          : tokens.surfaceSecondary,
                      borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                      border: Border.all(
                        color: currentParams.enableWebSearch
                            ? tokens.accent.withValues(alpha: 0.5)
                            : tokens.borderSubtle,
                        width: 0.7,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.globe,
                          size: 13.5,
                          color: currentParams.enableWebSearch
                              ? tokens.accent
                              : tokens.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          l10n.webSearchToggleLabel,
                          style: TextStyle(
                            color: currentParams.enableWebSearch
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
                const SizedBox(width: 4),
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
                    color: canSend ? tokens.accent : tokens.surfaceSecondary,
                    borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                    onPressed: canSend ? handleSend : null,
                    child: Icon(
                      CupertinoIcons.arrow_up,
                      size: 16,
                      color: canSend ? tokens.onAccent : tokens.textTertiary,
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
