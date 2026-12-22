import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/network/llm_exception.dart';
import '../../../../core/utils/platform_utils.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../../shared/widgets/desktop_popup_menu.dart';
import '../../../../shared/widgets/gomao_toast.dart';
import '../../../attachments/application/attachment_picker_service.dart';
import '../../../attachments/presentation/attachment_widgets.dart';
import '../../../settings/domain/app_settings.dart';
import '../../../tools/domain/tool_configs.dart';
import '../../application/chat_controller.dart';
import '../../application/voice_and_export_service.dart';
import '../../domain/conversation_parameters.dart';
import 'conversation_settings_dialog.dart';

/// 现代多行复合对话输入面板（参考 WorkBuddy 操作栏布局）
///
/// - **仅输入框区域接收桌面拖拽文件**，拖拽时仅高亮输入卡片本身，不遮挡侧边栏与聊天流；
/// - **输入卡片内状态标签**：选择「仅回答 / 计划模式」或显式勾选 Skill 时，在输入区顶部以不同视觉状态呈现；
/// - **底部操作栏**：左侧 `+` 悬浮菜单（添加文件 / 模式 / 技能 / MCP）、权限模式选择器（请求批准 / 帮我批准 / 完全访问权限）、
///   MCP 状态指示、原生联网开关；右侧上下文用量圆环、模型快捷选择、语音与发送/停止按钮。
class ChatComposer extends HookConsumerWidget {
  const ChatComposer({
    super.key,
    required this.activeConversation,
    required this.activeModel,
    required this.isStreaming,
    this.enableFileDrop = true,
    this.onPickModel,
    this.onOpenProviderSettings,
    this.onOpenMcpSettings,
    this.autofocus = false,
  });

  final ConversationEntity? activeConversation;
  final ModelConfigEntity? activeModel;
  final bool isStreaming;
  final bool enableFileDrop;
  final VoidCallback? onPickModel;
  final VoidCallback? onOpenProviderSettings;
  final VoidCallback? onOpenMcpSettings;
  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController();
    final focusNode = useFocusNode();
    final plusButtonKey = useMemoized(GlobalKey.new);
    final permButtonKey = useMemoized(GlobalKey.new);
    final mcpButtonKey = useMemoized(GlobalKey.new);

    final hasText = useState(false);
    final isRecording = useState(false);
    final isTranscribing = useState(false);
    final isDraggingOverComposer = useState(false);
    final isPlusMenuOpen = useState(false);

    final settings = ref.watch(appSettingsProvider);
    final draft = ref.watch(chatDraftProvider);
    final pendingAttachments = ref.watch(pendingAttachmentsProvider);
    final mcpServers = ref.watch(mcpServersProvider);
    final allSkills = ref.watch(skillsProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;

    final convId = activeConversation?.id;
    final messages = convId == null
        ? const <MessageEntity>[]
        : (ref.watch(conversationMessagesProvider(convId)).value ??
              const <MessageEntity>[]);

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

    final selectedSkills = [
      for (final s in allSkills)
        if (s.enabled && currentParams.activeSkillIds.contains(s.id)) s,
    ];

    final effectiveContextLimit = currentParams.effectiveContextLimit(
      activeModel?.contextWindow,
    );
    final usedContextTokens = estimateConversationContextTokens(
      allMessages: messages,
      parameters: currentParams,
      systemPrompt:
          activeConversation?.systemPromptOverride ??
          draft.systemPromptOverride,
    );
    final contextRatio = effectiveContextLimit > 0
        ? (usedContextTokens / effectiveContextLimit).clamp(0.0, 1.0)
        : 0.0;

    final canSend = hasText.value || pendingAttachments.isNotEmpty;

    Future<void> saveParams(ConversationParameters next) {
      return ref
          .read(chatControllerProvider.notifier)
          .updateConversationSettings(
            conversationId: activeConversation?.id,
            parameters: next,
          );
    }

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

    Future<void> handlePickFilesDirect() async {
      final picker = ref.read(attachmentPickerServiceProvider);
      if (PlatformUtils.isDesktop) {
        applyPickResult(await picker.pickFiles());
        return;
      }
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

    Future<void> handleOpenModePicker() async {
      final picked = await showDesktopPopupMenu<ChatResponseMode>(
        context: context,
        anchorKey: plusButtonKey,
        minWidth: 210,
        items: [
          DesktopMenuItem(
            value: ChatResponseMode.normal,
            label: l10n.modeNormalTitle,
            icon: CupertinoIcons.chat_bubble_2,
            isSelected: currentParams.responseMode == ChatResponseMode.normal,
          ),
          DesktopMenuItem(
            value: ChatResponseMode.answerOnly,
            label: l10n.modeAnswerOnlyTitle,
            icon: CupertinoIcons.bolt,
            isSelected:
                currentParams.responseMode == ChatResponseMode.answerOnly,
          ),
          DesktopMenuItem(
            value: ChatResponseMode.plan,
            label: l10n.modePlanTitle,
            icon: CupertinoIcons.list_bullet_below_rectangle,
            isSelected: currentParams.responseMode == ChatResponseMode.plan,
          ),
        ],
      );
      if (picked != null) {
        await saveParams(currentParams.copyWith(responseMode: picked));
      }
    }

    Future<void> handleOpenSkillsPicker() async {
      final enabledSkills = allSkills.where((s) => s.enabled).toList();
      if (enabledSkills.isEmpty) {
        onOpenMcpSettings?.call();
        return;
      }
      final picked = await showDesktopPopupMenu<String>(
        context: context,
        anchorKey: plusButtonKey,
        minWidth: 220,
        items: [
          for (final s in enabledSkills)
            DesktopMenuItem<String>(
              value: 'skill:${s.id}',
              label: s.name,
              icon: CupertinoIcons.sparkles,
              isSelected: currentParams.activeSkillIds.contains(s.id),
            ),
          if (onOpenMcpSettings != null)
            DesktopMenuItem<String>(
              value: 'manage',
              label: l10n.skillsTitle,
              icon: CupertinoIcons.settings,
              dividerBefore: true,
            ),
        ],
      );
      if (picked == null) return;
      if (picked == 'manage') {
        onOpenMcpSettings?.call();
      } else if (picked.startsWith('skill:')) {
        final id = picked.substring(6);
        final nextIds = List<String>.from(currentParams.activeSkillIds);
        if (nextIds.contains(id)) {
          nextIds.remove(id);
        } else {
          nextIds.add(id);
        }
        await saveParams(currentParams.copyWith(activeSkillIds: nextIds));
      }
    }

    Future<void> handleOpenMcpMenu({GlobalKey? anchor}) async {
      if (mcpServers.isEmpty) {
        onOpenMcpSettings?.call();
        return;
      }
      final picked = await showDesktopPopupMenu<String>(
        context: context,
        anchorKey: anchor ?? mcpButtonKey,
        minWidth: 210,
        items: [
          for (final s in mcpServers)
            DesktopMenuItem<String>(
              value: 'toggle:${s.id}',
              label: s.name,
              icon: CupertinoIcons.link,
              isSelected: s.enabled,
            ),
          if (onOpenMcpSettings != null)
            DesktopMenuItem<String>(
              value: 'manage',
              label: l10n.mcpServersTitle,
              icon: CupertinoIcons.settings,
              dividerBefore: true,
            ),
        ],
      );
      if (picked == null) return;
      if (picked == 'manage') {
        onOpenMcpSettings?.call();
      } else if (picked.startsWith('toggle:')) {
        final id = picked.substring(7);
        final target = mcpServers.where((s) => s.id == id).firstOrNull;
        if (target != null) {
          await ref
              .read(mcpServersProvider.notifier)
              .toggleEnabled(target.id, !target.enabled);
        }
      }
    }

    Future<void> handleOpenPlusMenu() async {
      if (!PlatformUtils.isDesktop && context.isCompactLayout) {
        await handlePickFilesDirect();
        return;
      }
      isPlusMenuOpen.value = true;
      String? picked;
      try {
        picked = await showDesktopPopupMenu<String>(
          context: context,
          anchorKey: plusButtonKey,
          minWidth: 196,
          items: [
            DesktopMenuItem(
              value: 'files',
              label: l10n.attachFile,
              icon: CupertinoIcons.paperclip,
            ),
            DesktopMenuItem(
              value: 'paste',
              label: l10n.pasteImage,
              icon: CupertinoIcons.photo,
            ),
            DesktopMenuItem(
              value: 'mode',
              label: l10n.modeMenuLabel,
              icon: CupertinoIcons.compass,
              dividerBefore: true,
            ),
            DesktopMenuItem(
              value: 'skills',
              label: l10n.skillsMenuLabel,
              icon: CupertinoIcons.sparkles,
            ),
            DesktopMenuItem(
              value: 'mcp',
              label: l10n.connectorsMenuLabel,
              icon: CupertinoIcons.link,
            ),
          ],
        );
      } finally {
        if (context.mounted) isPlusMenuOpen.value = false;
      }
      if (!context.mounted || picked == null) return;
      switch (picked) {
        case 'files':
          await handlePickFilesDirect();
        case 'paste':
          await handlePasteImage(showEmptyToast: true);
        case 'mode':
          await handleOpenModePicker();
        case 'skills':
          await handleOpenSkillsPicker();
        case 'mcp':
          await handleOpenMcpMenu(anchor: plusButtonKey);
      }
    }

    Future<void> handleOpenPermissionPopover() async {
      final picked = await _showPermissionPopoverMenu(
        context: context,
        anchorKey: permButtonKey,
        current: currentParams.permissionMode,
      );
      if (picked != null) {
        await saveParams(currentParams.copyWith(permissionMode: picked));
      }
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
      final id = activeConversation?.id;
      if (id != null) {
        ref.read(chatControllerProvider.notifier).stopGeneration(id);
      }
    }

    Future<void> handleToggleWebSearch() async {
      await saveParams(
        currentParams.copyWith(enableWebSearch: !currentParams.enableWebSearch),
      );
    }

    KeyEventResult handleKeyEvent(FocusNode node, KeyEvent event) {
      if (!PlatformUtils.isDesktop) return KeyEventResult.ignored;
      if (event is! KeyDownEvent) return KeyEventResult.ignored;

      final hardware = HardwareKeyboard.instance;
      final hasPrimaryMod = PlatformUtils.isApple
          ? hardware.isMetaPressed
          : hardware.isControlPressed;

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

    final showWebSearchToggle =
        (activeModel?.supportsWebSearch ?? false) &&
        currentParams.responseMode != ChatResponseMode.answerOnly;
    final enabledMcps = mcpServers.where((s) => s.enabled).toList();

    // 不同模式对应输入框边框色彩与状态徽标变化
    final planColor = context.isDark
        ? const Color(0xFFA78BFA)
        : const Color(0xFF7C3AED);
    final answerOnlyColor = context.isDark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);
    final warningColor = context.isDark
        ? const Color(0xFFF59E0B)
        : const Color(0xFF9A3412);

    final modeBorderColor = isDraggingOverComposer.value
        ? tokens.accent
        : switch (currentParams.responseMode) {
            ChatResponseMode.plan => planColor.withValues(alpha: 0.65),
            ChatResponseMode.answerOnly =>
              answerOnlyColor.withValues(alpha: 0.65),
            ChatResponseMode.normal => tokens.border,
          };

    final permissionChipLabel = switch (currentParams.permissionMode) {
      AgentPermissionMode.askApproval => l10n.permissionDefaultChip,
      AgentPermissionMode.autoSafe => l10n.permissionSmartTitle,
      AgentPermissionMode.fullAccess => l10n.permissionFullTitle,
    };

    final hasStatusChips =
        currentParams.responseMode != ChatResponseMode.normal ||
        selectedSkills.isNotEmpty;

    final composerCard = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
      decoration: BoxDecoration(
        color: isDraggingOverComposer.value
            ? Color.alphaBlend(tokens.accentSoft, tokens.surface)
            : tokens.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: modeBorderColor,
          width:
              isDraggingOverComposer.value ||
                  currentParams.responseMode != ChatResponseMode.normal
              ? 1.4
              : 0.9,
        ),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(
              alpha: context.isDark ? 0.24 : 0.05,
            ),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 待发送附件条
              DraftAttachmentStrip(
                attachments: pendingAttachments,
                onRemove: (id) {
                  ref.read(pendingAttachmentsProvider.notifier).removeById(id);
                },
              ),

              // 响应模式（仅回答 / 计划模式）与已选技能状态芯片
              if (hasStatusChips) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (currentParams.responseMode ==
                        ChatResponseMode.answerOnly)
                      _ActiveStateChip(
                        icon: CupertinoIcons.bolt_fill,
                        label: l10n.modeAnswerOnlyTitle,
                        color: answerOnlyColor,
                        onRemove: () => saveParams(
                          currentParams.copyWith(
                            responseMode: ChatResponseMode.normal,
                          ),
                        ),
                      ),
                    if (currentParams.responseMode == ChatResponseMode.plan)
                      _ActiveStateChip(
                        icon: CupertinoIcons.list_bullet_below_rectangle,
                        label: l10n.modePlanTitle,
                        color: planColor,
                        onRemove: () => saveParams(
                          currentParams.copyWith(
                            responseMode: ChatResponseMode.normal,
                          ),
                        ),
                      ),
                    for (final skill in selectedSkills)
                      _ActiveStateChip(
                        icon: CupertinoIcons.sparkles,
                        label: '/${skill.name}',
                        color: tokens.accent,
                        onRemove: () {
                          final next = currentParams.activeSkillIds
                              .where((id) => id != skill.id)
                              .toList();
                          saveParams(
                            currentParams.copyWith(activeSkillIds: next),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 6),
              ],

              // 文本输入区
              Focus(
                onKeyEvent: handleKeyEvent,
                child: CupertinoTextField(
                  controller: controller,
                  focusNode: focusNode,
                  autofocus: autofocus,
                  placeholder: isTranscribing.value
                      ? l10n.voiceTranscribing
                      : isRecording.value
                      ? l10n.voiceRecording
                      : l10n.inputPlaceholder,
                  minLines: 1,
                  maxLines: 6,
                  textInputAction: TextInputAction.newline,
                  decoration: null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 4,
                  ),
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

              // 底部操作栏（参考 WorkBuddy：左 + / 权限 / MCP / 联网；右 上下文圆环 / 模型 / 语音 / 发送）
              Row(
                children: [
                  DesktopIconButton(
                    key: plusButtonKey,
                    icon: isPlusMenuOpen.value
                        ? CupertinoIcons.xmark
                        : CupertinoIcons.plus,
                    size: 30,
                    iconSize: 16.5,
                    semanticLabel:
                        '${l10n.attachFile} / ${l10n.modeMenuLabel} / ${l10n.skillsMenuLabel}',
                    onTap: handleOpenPlusMenu,
                  ),
                  const SizedBox(width: 4),

                  // 权限模式下拉选择器
                  _CompactDropdownButton(
                    key: permButtonKey,
                    icon: CupertinoIcons.checkmark_shield,
                    label: permissionChipLabel,
                    tintColor:
                        currentParams.permissionMode ==
                            AgentPermissionMode.fullAccess
                        ? warningColor
                        : null,
                    tooltip: l10n.permissionModeLabel,
                    onTap: handleOpenPermissionPopover,
                  ),

                  // MCP 指示与快捷启停（直接体现在输入框下方）
                  if (mcpServers.isNotEmpty || onOpenMcpSettings != null) ...[
                    const SizedBox(width: 4),
                    _ComposerPill(
                      key: mcpButtonKey,
                      icon: CupertinoIcons.link,
                      label: enabledMcps.isNotEmpty
                          ? 'MCP (${enabledMcps.length})'
                          : 'MCP',
                      active: enabledMcps.isNotEmpty,
                      tooltip: enabledMcps.isNotEmpty
                          ? enabledMcps.map((s) => s.name).join(', ')
                          : l10n.mcpServersTitle,
                      onTap: handleOpenMcpMenu,
                    ),
                  ],

                  if (showWebSearchToggle) ...[
                    const SizedBox(width: 4),
                    _ComposerPill(
                      icon: CupertinoIcons.globe,
                      label: l10n.webSearchToggleLabel,
                      active: currentParams.enableWebSearch,
                      tooltip: l10n.webSearchToggleLabel,
                      onTap: handleToggleWebSearch,
                    ),
                  ],

                  const Spacer(),

                  // 上下文用量环形指示器（悬停显示精确用量，点击打开上下文与自动压缩设置）
                  DesktopTooltip(
                    message:
                        '${l10n.contextUsageLabel} ${formatCompactTokens(usedContextTokens)} / ${formatCompactTokens(effectiveContextLimit)} (${(contextRatio * 100).round()}%)',
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          showConversationSettingsDialog(
                            context: context,
                            conversation: activeConversation,
                            activeModel: activeModel,
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: _ContextUsageRing(
                            ratio: contextRatio,
                            trackColor: tokens.border,
                            progressColor: contextRatio >= 0.85
                                ? tokens.danger
                                : contextRatio >= 0.65
                                ? tokens.warning
                                : tokens.accent,
                          ),
                        ),
                      ),
                    ),
                  ),

                  // 右侧内联模型选择器（参考 WorkBuddy）
                  if (onPickModel != null) ...[
                    const SizedBox(width: 2),
                    _CompactDropdownButton(
                      icon: CupertinoIcons.sparkles,
                      label: activeModel?.displayName ?? l10n.noModelSelected,
                      maxWidth: 168,
                      tooltip: l10n.selectModel,
                      onTap: onPickModel!,
                    ),
                  ],

                  const SizedBox(width: 2),
                  if (isTranscribing.value)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: CupertinoActivityIndicator(radius: 7),
                    )
                  else
                    DesktopIconButton(
                      icon: isRecording.value
                          ? CupertinoIcons.stop_circle_fill
                          : CupertinoIcons.mic,
                      size: 30,
                      iconSize: 16.5,
                      color: isRecording.value ? tokens.danger : null,
                      semanticLabel: l10n.voiceRecordStart,
                      onTap: handleVoiceToggle,
                    ),
                  const SizedBox(width: 4),
                  if (isStreaming)
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        minimumSize: const Size(32, 32),
                        color: tokens.danger,
                        borderRadius: BorderRadius.circular(
                          AppTokens.radiusPill,
                        ),
                        onPressed: handleStop,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              CupertinoIcons.stop_fill,
                              size: 11.5,
                              color: CupertinoColors.white,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              l10n.stopGenerating,
                              style: const TextStyle(
                                color: CupertinoColors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    MouseRegion(
                      cursor: canSend
                          ? SystemMouseCursors.click
                          : SystemMouseCursors.basic,
                      child: CupertinoButton(
                        padding: const EdgeInsets.all(7),
                        minimumSize: const Size(32, 32),
                        color: canSend
                            ? tokens.accent
                            : tokens.surfaceSecondary,
                        borderRadius: BorderRadius.circular(
                          AppTokens.radiusPill,
                        ),
                        onPressed: canSend ? handleSend : null,
                        child: Icon(
                          CupertinoIcons.arrow_up,
                          size: 15.5,
                          color: canSend
                              ? tokens.onAccent
                              : tokens.textTertiary,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),

          // 仅覆盖输入卡片内部的轻量文件拖拽反馈
          if (isDraggingOverComposer.value)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: tokens.surface.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.cloud_upload,
                        size: 20,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        l10n.dropFilesHint,
                        style: TextStyle(
                          color: tokens.accent,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (!PlatformUtils.isDesktop) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
        child: composerCard,
      );
    }

    final routeIsCurrent = ModalRoute.of(context)?.isCurrent ?? true;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
      child: DropTarget(
        enable: enableFileDrop && routeIsCurrent,
        onDragEntered: (_) => isDraggingOverComposer.value = true,
        onDragUpdated: (_) {
          if (!isDraggingOverComposer.value) {
            isDraggingOverComposer.value = true;
          }
        },
        onDragExited: (_) => isDraggingOverComposer.value = false,
        onDragDone: (details) async {
          isDraggingOverComposer.value = false;
          if (details.files.isEmpty) return;
          final result = await ref
              .read(attachmentPickerServiceProvider)
              .processDroppedItems(details.files);
          if (result.attachments.isNotEmpty) {
            ref
                .read(pendingAttachmentsProvider.notifier)
                .addAll(result.attachments);
          }
          if (result.skippedTooLarge > 0 && context.mounted) {
            GomaoToast.show(context, l10n.attachmentTooLarge, isError: true);
          } else if (result.failedCount > 0 &&
              result.attachments.isEmpty &&
              context.mounted) {
            GomaoToast.show(context, l10n.dropFilesFailed, isError: true);
          }
        },
        child: composerCard,
      ),
    );
  }
}

/// 权限模式悬浮选择卡片（请求批准 / 帮我批准 / 完全访问权限，含副标题与警示色）
Future<AgentPermissionMode?> _showPermissionPopoverMenu({
  required BuildContext context,
  required GlobalKey anchorKey,
  required AgentPermissionMode current,
}) {
  final renderBox = anchorKey.currentContext?.findRenderObject() as RenderBox?;
  final screenSize = MediaQuery.sizeOf(context);
  const menuWidth = 310.0;
  const estHeight = 205.0;

  var left = 24.0;
  var top = screenSize.height - estHeight - 72;
  if (renderBox != null && renderBox.attached) {
    final pos = renderBox.localToGlobal(Offset.zero);
    left = pos.dx.clamp(12.0, (screenSize.width - menuWidth - 12).clamp(12.0, screenSize.width));
    top = (pos.dy - estHeight - 8).clamp(12.0, screenSize.height - estHeight - 12);
  }

  return showGeneralDialog<AgentPermissionMode>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss permission menu',
    barrierColor: CupertinoColors.transparent,
    transitionDuration: const Duration(milliseconds: 110),
    pageBuilder: (dialogCtx, _, _) {
      final tokens = dialogCtx.tokens;
      final l10n = dialogCtx.l10n;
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
                ),
              ),
              Positioned(
                left: left,
                top: top,
                child: Container(
                  width: menuWidth,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                    border: Border.all(color: tokens.border, width: 0.8),
                    boxShadow: [
                      BoxShadow(
                        color: CupertinoColors.black.withValues(
                          alpha: dialogCtx.isDark ? 0.45 : 0.14,
                        ),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _PermissionPopoverItem(
                        title: l10n.permissionAskTitle,
                        subtitle: l10n.permissionAskSubtitle,
                        selected: current == AgentPermissionMode.askApproval,
                        onTap: () => Navigator.of(
                          dialogCtx,
                        ).pop(AgentPermissionMode.askApproval),
                      ),
                      _PermissionPopoverItem(
                        title: l10n.permissionSmartTitle,
                        subtitle: l10n.permissionSmartSubtitle,
                        selected: current == AgentPermissionMode.autoSafe,
                        onTap: () => Navigator.of(
                          dialogCtx,
                        ).pop(AgentPermissionMode.autoSafe),
                      ),
                      _PermissionPopoverItem(
                        title: l10n.permissionFullTitle,
                        subtitle: l10n.permissionFullSubtitle,
                        selected: current == AgentPermissionMode.fullAccess,
                        isWarning: true,
                        onTap: () => Navigator.of(
                          dialogCtx,
                        ).pop(AgentPermissionMode.fullAccess),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _PermissionPopoverItem extends StatefulWidget {
  const _PermissionPopoverItem({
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
  State<_PermissionPopoverItem> createState() => _PermissionPopoverItemState();
}

class _PermissionPopoverItemState extends State<_PermissionPopoverItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final warningColor = context.isDark
        ? const Color(0xFFF59E0B)
        : const Color(0xFF9A3412);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: _hovered
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: TextStyle(
                        color: widget.isWarning
                            ? warningColor
                            : tokens.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: TextStyle(
                        color: widget.isWarning
                            ? warningColor.withValues(alpha: 0.85)
                            : tokens.textSecondary,
                        fontSize: 12,
                        height: 1.35,
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.selected) ...[
                const SizedBox(width: 8),
                Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 16,
                  color: widget.isWarning ? warningColor : tokens.textPrimary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 输入框顶部已选状态芯片（模式 / 技能）
class _ActiveStateChip extends StatelessWidget {
  const _ActiveStateChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.onRemove,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 3.5, 6, 3.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTokens.radiusPill),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(width: 4),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onRemove,
              child: Icon(
                CupertinoIcons.xmark,
                size: 11,
                color: color.withValues(alpha: 0.85),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 上下文用量圆环指示器（WorkBuddy 风格极简圆环）
class _ContextUsageRing extends StatelessWidget {
  const _ContextUsageRing({
    required this.ratio,
    required this.trackColor,
    required this.progressColor,
  });

  final double ratio;
  final Color trackColor;
  final Color progressColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 16,
      height: 16,
      child: CustomPaint(
        painter: _RingPainter(
          ratio: ratio,
          trackColor: trackColor,
          progressColor: progressColor,
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.ratio,
    required this.trackColor,
    required this.progressColor,
  });

  final double ratio;
  final Color trackColor;
  final Color progressColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - 2.4) / 2;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawCircle(center, radius, trackPaint);

    if (ratio > 0.005) {
      final arcPaint = Paint()
        ..color = progressColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round;
      final sweep = 2 * math.pi * ratio.clamp(0.03, 1.0);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        sweep,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.ratio != ratio ||
      old.trackColor != trackColor ||
      old.progressColor != progressColor;
}

class _CompactDropdownButton extends StatefulWidget {
  const _CompactDropdownButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.tintColor,
    this.maxWidth = 140,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? tintColor;
  final double maxWidth;
  final String? tooltip;

  @override
  State<_CompactDropdownButton> createState() => _CompactDropdownButtonState();
}

class _CompactDropdownButtonState extends State<_CompactDropdownButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final fg = widget.tintColor ?? tokens.textSecondary;

    return DesktopTooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            constraints: BoxConstraints(maxWidth: widget.maxWidth),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: _hovered
                  ? tokens.surfaceHover
                  : CupertinoColors.transparent,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 13.5, color: fg),
                const SizedBox(width: 4.5),
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: widget.tintColor ?? tokens.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  CupertinoIcons.chevron_down,
                  size: 10.5,
                  color: tokens.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ComposerPill extends StatefulWidget {
  const _ComposerPill({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  State<_ComposerPill> createState() => _ComposerPillState();
}

class _ComposerPillState extends State<_ComposerPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final bg = widget.active
        ? tokens.accentSoft
        : _hovered
        ? tokens.surfaceHover
        : CupertinoColors.transparent;
    final fg = widget.active ? tokens.accent : tokens.textSecondary;

    return DesktopTooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(AppTokens.radiusPill),
              border: Border.all(
                color: widget.active
                    ? tokens.accent.withValues(alpha: 0.4)
                    : tokens.borderSubtle,
                width: 0.7,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 13, color: fg),
                const SizedBox(width: 4),
                Text(
                  widget.label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
