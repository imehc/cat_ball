import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/theme/app_breakpoints.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/utils/platform_utils.dart';
import '../../../../core/utils/text_utils.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../../shared/widgets/gomao_toast.dart';
import '../../../attachments/presentation/attachment_widgets.dart';
import '../../../providers/application/provider_service.dart';
import '../../../settings/domain/app_settings.dart';
import '../../application/chat_controller.dart';
import '../../domain/message_block.dart';
import '../composer/model_picker_sheet.dart';
import '../markdown/gomao_markdown.dart';
import 'thinking_card.dart';

/// 现代对话消息阅读流组件
///
/// 融合已落库消息列表与当前内存态流式消息，并内置：
/// - **智能跟随滚动**：仅当视口贴近底部时自动随流滚动；用户上滑翻阅历史时立即暂停并浮现“回到底部”按钮；
/// - **桌面/移动端差异交互**：桌面端默认开启 `SelectionArea` 自由划词 + 鼠标悬浮操作条；
///   移动端提供单手易点操作条 + 长按 `CupertinoActionSheet` 与触觉震动反馈；
/// - **完整消息操作**：用户消息内联编辑重发、复制、删除；AI 消息复制、重新生成、换模型重试、删除与元信息展示。
class MessageListView extends HookConsumerWidget {
  const MessageListView({
    super.key,
    required this.conversationId,
    required this.messages,
    this.streamingMessage,
  });

  final String conversationId;
  final List<MessageEntity> messages;
  final StreamingMessageState? streamingMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scrollController = useScrollController();
    final autoScrollEnabled = useState(true);
    final showScrollToBottom = useState(false);
    final tokens = context.tokens;
    final l10n = context.l10n;

    // 监听滚动位置以判定是否位于底部阈值（<= 96px）内
    useEffect(() {
      void onScroll() {
        if (!scrollController.hasClients) return;
        final pos = scrollController.position;
        final distanceFromBottom = pos.maxScrollExtent - pos.pixels;
        final nearBottom = distanceFromBottom <= 96;
        if (autoScrollEnabled.value != nearBottom) {
          autoScrollEnabled.value = nearBottom;
        }
        final shouldShow = distanceFromBottom > 180;
        if (showScrollToBottom.value != shouldShow) {
          showScrollToBottom.value = shouldShow;
        }
      }

      scrollController.addListener(onScroll);
      return () => scrollController.removeListener(onScroll);
    }, [scrollController]);

    // 当消息数或流式内容推进且用户停留在底部附近时平滑跟随滚底
    final streamLengthKey =
        (streamingMessage?.thinkingText.length ?? 0) +
        (streamingMessage?.contentText.length ?? 0);
    useEffect(() {
      if (!autoScrollEnabled.value) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!scrollController.hasClients) return;
        scrollController.jumpTo(scrollController.position.maxScrollExtent);
      });
      return null;
    }, [messages.length, streamLengthKey, conversationId]);

    void jumpToBottom() {
      autoScrollEnabled.value = true;
      showScrollToBottom.value = false;
      if (!scrollController.hasClients) return;
      scrollController.animateTo(
        scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }

    final totalCount = messages.length + (streamingMessage != null ? 1 : 0);

    final listView = CupertinoScrollbar(
      controller: scrollController,
      child: ListView.builder(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        itemCount: totalCount,
        itemBuilder: (context, index) {
          Widget item;
          if (index < messages.length) {
            final msg = messages[index];
            item = msg.role == 'user'
                ? _UserMessageTile(message: msg)
                : _AssistantMessageTile(message: msg);
          } else {
            item = _StreamingAssistantTile(streaming: streamingMessage!);
          }

          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppBreakpoints.maxReadingWidth,
              ),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: item,
              ),
            ),
          );
        },
      ),
    );

    return Stack(
      children: [
        // 桌面端外层套 SelectableRegion（纯 Cupertino 选区控制）方便鼠标自由划词复制，移动端避免与长按冲突
        if (PlatformUtils.isDesktop)
          SelectableRegion(
            selectionControls: cupertinoDesktopTextSelectionControls,
            child: listView,
          )
        else
          listView,

        // 悬浮“回到底部”圆角按钮
        Positioned(
          right: 20,
          bottom: 14,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: showScrollToBottom.value ? 1.0 : 0.0,
            child: IgnorePointer(
              ignoring: !showScrollToBottom.value,
              child: GestureDetector(
                onTap: jumpToBottom,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                    border: Border.all(color: tokens.border, width: 0.9),
                    boxShadow: [
                      BoxShadow(
                        color: CupertinoColors.black.withValues(alpha: 0.12),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.arrow_down,
                        size: 14,
                        color: tokens.textPrimary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        l10n.scrollToBottom,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 用户消息气泡（右对齐克制圆角胶囊，支持内联编辑并截断分支重发）
class _UserMessageTile extends HookConsumerWidget {
  const _UserMessageTile({required this.message});

  final MessageEntity message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hovered = useState(false);
    final editing = useState(false);
    final tokens = context.tokens;
    final l10n = context.l10n;
    final blocks = decodeMessageBlocks(message.blocksJson);
    final attachments = blocks.whereType<AttachmentBlock>().toList();
    final text = blocks.whereType<TextBlock>().map((b) => b.text).join('\n');
    final editController = useTextEditingController(text: text);

    useEffect(() {
      if (editing.value) {
        editController.text = text;
        editController.selection = TextSelection.collapsed(offset: text.length);
      }
      return null;
    }, [editing.value]);

    Future<void> handleSaveEdit() async {
      final next = editController.text.trim();
      if (next.isEmpty) return;
      editing.value = false;
      try {
        await ref
            .read(chatControllerProvider.notifier)
            .editAndResendUserMessage(message, next);
      } catch (e) {
        if (context.mounted) {
          GomaoToast.show(context, '$e', isError: true);
        }
      }
    }

    Future<void> handleCopy() async {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        GomaoToast.show(
          context,
          l10n.copied,
          icon: CupertinoIcons.checkmark_alt,
        );
      }
    }

    void openMobileMenu() {
      if (PlatformUtils.isMobile) HapticFeedback.mediumImpact();
      showCupertinoModalPopup<void>(
        context: context,
        builder: (sheetCtx) => CupertinoActionSheet(
          actions: [
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                editing.value = true;
              },
              child: Text(l10n.edit),
            ),
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                handleCopy();
              },
              child: Text(l10n.copy),
            ),
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                ref
                    .read(chatControllerProvider.notifier)
                    .deleteMessage(message.id);
              },
              child: Text(l10n.delete),
            ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.of(sheetCtx).pop(),
            child: Text(l10n.cancel),
          ),
        ),
      );
    }

    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: GestureDetector(
                    onLongPress: editing.value ? null : openMobileMenu,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.userBubbleBackground,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(AppTokens.radiusLg),
                          topRight: Radius.circular(AppTokens.radiusSm),
                          bottomLeft: Radius.circular(AppTokens.radiusLg),
                          bottomRight: Radius.circular(AppTokens.radiusLg),
                        ),
                      ),
                      child: editing.value
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                CupertinoTextField(
                                  controller: editController,
                                  autofocus: true,
                                  minLines: 1,
                                  maxLines: 6,
                                  decoration: null,
                                  style: TextStyle(
                                    color: tokens.userBubbleText,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CupertinoButton(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      minimumSize: const Size(28, 28),
                                      onPressed: () => editing.value = false,
                                      child: Text(
                                        l10n.cancel,
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    CupertinoButton(
                                      color: tokens.accent,
                                      borderRadius: BorderRadius.circular(
                                        AppTokens.radiusSm,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 4,
                                      ),
                                      minimumSize: const Size(28, 28),
                                      onPressed: handleSaveEdit,
                                      child: Text(
                                        l10n.save,
                                        style: TextStyle(
                                          color: tokens.onAccent,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (attachments.isNotEmpty) ...[
                                  MessageAttachmentGrid(
                                    messageId: message.id,
                                    blocks: attachments,
                                  ),
                                  if (text.isNotEmpty)
                                    const SizedBox(height: 8),
                                ],
                                if (text.isNotEmpty)
                                  Text(
                                    text,
                                    style: TextStyle(
                                      color: tokens.userBubbleText,
                                      fontSize: 15,
                                      height: 1.5,
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          // 桌面端悬浮显示轻量操作按钮（编辑 / 复制 / 删除）
          if (!editing.value && PlatformUtils.isDesktop)
            AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: hovered.value ? 1.0 : 0.0,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _InlineIconAction(
                      icon: CupertinoIcons.pencil,
                      tooltip: l10n.edit,
                      onTap: () => editing.value = true,
                    ),
                    _InlineIconAction(
                      icon: CupertinoIcons.doc_on_doc,
                      tooltip: l10n.copy,
                      onTap: handleCopy,
                    ),
                    _InlineIconAction(
                      icon: CupertinoIcons.trash,
                      tooltip: l10n.delete,
                      isDanger: true,
                      onTap: () => ref
                          .read(chatControllerProvider.notifier)
                          .deleteMessage(message.id),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 已落库的 AI 回复消息（左侧通栏文档流 + 思考折叠卡片 + 引用 + 操作栏 + Token/耗时元信息）
class _AssistantMessageTile extends HookConsumerWidget {
  const _AssistantMessageTile({required this.message});

  final MessageEntity message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hovered = useState(false);
    final tokens = context.tokens;
    final l10n = context.l10n;
    final autoCollapse = ref.watch(appSettingsProvider).autoCollapseThinking;
    final blocks = decodeMessageBlocks(message.blocksJson);

    final thinkingBlocks = blocks.whereType<ThinkingBlock>().toList();
    final toolCalls = blocks.whereType<ToolCallBlock>().toList();
    final toolResults = {
      for (final tr in blocks.whereType<ToolResultBlock>()) tr.callId: tr,
    };
    final textContent = blocks
        .whereType<TextBlock>()
        .map((b) => b.text)
        .join('\n\n');
    final citations = blocks.whereType<CitationBlock>().toList();
    final errors = blocks.whereType<ErrorBlock>().toList();

    Future<void> handleCopy() async {
      final copyText = textContent.isNotEmpty ? textContent : message.plainText;
      await Clipboard.setData(ClipboardData(text: copyText));
      if (context.mounted) {
        GomaoToast.show(
          context,
          l10n.copied,
          icon: CupertinoIcons.checkmark_alt,
        );
      }
    }

    Future<void> handleRegenerate({ModelConfigEntity? overrideModel}) async {
      try {
        await ref
            .read(chatControllerProvider.notifier)
            .regenerateMessage(message, overrideModel: overrideModel);
      } catch (e) {
        if (context.mounted) {
          GomaoToast.show(context, '$e', isError: true);
        }
      }
    }

    Future<void> handleSwitchModelRetry() async {
      final enabledModels = ref.read(enabledModelsProvider).value ?? const [];
      if (enabledModels.isEmpty) return;
      final picked = await showModelPickerSheet(
        context: context,
        ref: ref,
        currentModelId: message.modelId,
      );
      if (picked != null) {
        await handleRegenerate(overrideModel: picked);
      }
    }

    // 拼装弱提示元信息（Token 统计 · 耗时 · 已中止状态）
    final metaParts = <String>[
      if (message.promptTokens != null || message.completionTokens != null)
        l10n.tokensUsage(
          message.promptTokens ?? 0,
          message.completionTokens ?? 0,
        ),
      if (message.latencyMs != null && message.latencyMs! > 0)
        TextUtils.formatDurationMs(message.latencyMs!),
      if (message.status == 'cancelled') l10n.generationStopped,
    ];

    final showActionBar = !PlatformUtils.isDesktop || hovered.value;

    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 头部模型名称与标志
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(7),
                ),
                alignment: Alignment.center,
                child: Icon(
                  CupertinoIcons.sparkles,
                  size: 13,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  message.modelId ?? l10n.appName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // 思考过程折叠卡片
          for (final tb in thinkingBlocks)
            ThinkingCard(
              thinkingText: tb.text,
              isThinkingActive: false,
              autoCollapse: autoCollapse,
              durationMs: tb.durationMs ?? message.thinkingDurationMs,
            ),

          // 工具调用与 MCP 返回结果可折叠卡片
          for (final tc in toolCalls)
            _ToolCallCard(call: tc, result: toolResults[tc.callId]),

          // Markdown 正文（含 LaTeX 与代码块一键复制）
          if (textContent.isNotEmpty) GomaoMarkdownBody(data: textContent),

          // 联网参考来源芯片列表
          if (citations.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final c in citations) _CitationChip(citation: c)],
            ),
          ],

          // 错误提示条
          for (final err in errors) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: tokens.dangerSoft,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border: Border.all(
                  color: tokens.danger.withValues(alpha: 0.35),
                  width: 0.8,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    CupertinoIcons.exclamationmark_triangle_fill,
                    size: 15,
                    color: tokens.danger,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      err.message,
                      style: TextStyle(
                        color: tokens.danger,
                        fontSize: 13.5,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // 底部操作条 + Token/耗时弱提示
          const SizedBox(height: 6),
          Row(
            children: [
              AnimatedOpacity(
                duration: const Duration(milliseconds: 120),
                opacity: showActionBar ? 1.0 : 0.35,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _InlineIconAction(
                      icon: CupertinoIcons.doc_on_doc,
                      tooltip: l10n.copy,
                      onTap: handleCopy,
                    ),
                    _InlineIconAction(
                      icon: CupertinoIcons.refresh,
                      tooltip: l10n.regenerate,
                      onTap: () => handleRegenerate(),
                    ),
                    _InlineIconAction(
                      icon: CupertinoIcons.arrow_2_circlepath,
                      tooltip: l10n.switchModelRetry,
                      onTap: handleSwitchModelRetry,
                    ),
                    _InlineIconAction(
                      icon: CupertinoIcons.trash,
                      tooltip: l10n.delete,
                      isDanger: true,
                      onTap: () => ref
                          .read(chatControllerProvider.notifier)
                          .deleteMessage(message.id),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (metaParts.isNotEmpty)
                Flexible(
                  child: Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textTertiary,
                      fontSize: 11.5,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 正在流式输出的 AI 回复气泡（实时渲染思维链计时 + 增量正文 + 光标指示）
class _StreamingAssistantTile extends ConsumerWidget {
  const _StreamingAssistantTile({required this.streaming});

  final StreamingMessageState streaming;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final autoCollapse = ref.watch(appSettingsProvider).autoCollapseThinking;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: tokens.accentSoft,
                borderRadius: BorderRadius.circular(7),
              ),
              alignment: Alignment.center,
              child: const CupertinoActivityIndicator(radius: 6),
            ),
            const SizedBox(width: 8),
            Text(
              streaming.modelId,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (streaming.thinkingText.isNotEmpty)
          ThinkingCard(
            thinkingText: streaming.thinkingText,
            isThinkingActive: streaming.isThinkingActive,
            autoCollapse: autoCollapse,
            durationMs: streaming.thinkingDurationMs,
            thinkingStartedAt: streaming.thinkingStartedAt,
          ),
        for (final tc in streaming.toolCalls)
          _ToolCallCard(
            call: tc,
            result: streaming.toolResults
                .where((r) => r.callId == tc.callId)
                .firstOrNull,
          ),
        if (streaming.contentText.isNotEmpty)
          GomaoMarkdownBody(data: streaming.contentText)
        else if (streaming.thinkingText.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CupertinoActivityIndicator(radius: 7),
                const SizedBox(width: 8),
                Text(
                  '...',
                  style: TextStyle(color: tokens.textTertiary, fontSize: 14),
                ),
              ],
            ),
          ),
        if (streaming.citations.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final c in streaming.citations) _CitationChip(citation: c),
            ],
          ),
        ],
      ],
    );
  }
}

/// 工具调用（Function Calling / MCP）入参与返回结果可折叠卡片
class _ToolCallCard extends HookWidget {
  const _ToolCallCard({required this.call, this.result});

  final ToolCallBlock call;
  final ToolResultBlock? result;

  @override
  Widget build(BuildContext context) {
    final expanded = useState(false);
    final tokens = context.tokens;
    final l10n = context.l10n;
    final isError = result?.isError ?? false;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: tokens.surfaceSecondary.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(
          color: isError
              ? tokens.danger.withValues(alpha: 0.4)
              : tokens.borderSubtle,
          width: 0.7,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => expanded.value = !expanded.value,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  if (result == null)
                    const CupertinoActivityIndicator(radius: 6)
                  else
                    Icon(
                      isError
                          ? CupertinoIcons.exclamationmark_circle_fill
                          : CupertinoIcons.wrench_fill,
                      size: 13.5,
                      color: isError ? tokens.danger : tokens.accent,
                    ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      l10n.toolCallLabel(call.toolName),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    expanded.value
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 12,
                    color: tokens.textTertiary,
                  ),
                ],
              ),
            ),
          ),
          if (expanded.value)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    call.argumentsJson,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                  if (result != null && result!.content.isNotEmpty) ...[
                    Container(
                      height: 0.5,
                      margin: const EdgeInsets.symmetric(vertical: 6),
                      color: tokens.border,
                    ),
                    Text(
                      TextUtils.truncate(result!.content, 800),
                      style: TextStyle(
                        color: isError ? tokens.danger : tokens.textSecondary,
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CitationChip extends StatelessWidget {
  const _CitationChip({required this.citation});

  final CitationBlock citation;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return GestureDetector(
      onTap: () async {
        final uri = Uri.tryParse(citation.url);
        if (uri != null) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      },
      child: Container(
        constraints: const BoxConstraints(maxWidth: 260),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: tokens.surfaceSecondary,
          borderRadius: BorderRadius.circular(AppTokens.radiusPill),
          border: Border.all(color: tokens.borderSubtle, width: 0.7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(CupertinoIcons.link, size: 12, color: tokens.accent),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                citation.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: tokens.textSecondary, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineIconAction extends StatelessWidget {
  const _InlineIconAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isDanger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isDanger;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final minTap = PlatformUtils.isDesktop ? 28.0 : 36.0;
    return CupertinoButton(
      padding: const EdgeInsets.all(5),
      minimumSize: Size(minTap, minTap),
      onPressed: onTap,
      child: Icon(
        icon,
        size: 14.5,
        color: isDanger ? tokens.danger : tokens.textTertiary,
        semanticLabel: tooltip,
      ),
    );
  }
}
