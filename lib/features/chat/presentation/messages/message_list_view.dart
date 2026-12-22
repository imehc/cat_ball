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
import '../../../../shared/widgets/desktop_popup_menu.dart';
import '../../../../shared/widgets/gomao_toast.dart';
import '../../../attachments/presentation/attachment_widgets.dart';
import '../../../providers/application/provider_service.dart';
import '../../../settings/domain/app_settings.dart';
import '../../application/chat_controller.dart';
import '../../domain/conversation_branch.dart';
import '../../domain/message_block.dart';
import '../composer/model_picker_sheet.dart';
import '../markdown/gomao_markdown.dart';
import 'thinking_card.dart';

/// 现代对话消息阅读流组件
///
/// 整合分支树版本切换（`< 2 / 2 >`）、右侧提问大纲快捷跳转导轨、智能滚底、
/// 桌面端悬浮提示与操作条（右侧元信息精准右对齐）以及移动端触控交互。
class MessageListView extends HookConsumerWidget {
  const MessageListView({
    super.key,
    required this.conversationId,
    required this.messages,
    this.branchState = const ConversationBranchState(),
    this.streamingMessage,
  });

  final String conversationId;
  final List<MessageEntity> messages;
  final ConversationBranchState branchState;
  final StreamingMessageState? streamingMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scrollController = useScrollController();
    final viewportKey = useMemoized(GlobalKey.new);
    final itemKeysRef = useRef<Map<String, GlobalKey>>({});
    final autoScrollEnabled = useState(true);
    final showScrollToBottom = useState(false);
    final activeUserMsgId = useState<String?>(null);
    final tokens = context.tokens;
    final l10n = context.l10n;

    final activePath = useMemoized(
      () => ConversationBranchTree.resolveActivePath(
        allMessages: messages,
        branchState: branchState,
        stopAfterMessageId: streamingMessage?.parentMessageId,
      ),
      [messages, branchState, streamingMessage?.parentMessageId],
    );

    final userNodes = useMemoized(
      () => activePath.where((n) => n.message.role == 'user').toList(),
      [activePath],
    );

    GlobalKey keyForMessage(String id) {
      return itemKeysRef.value.putIfAbsent(id, GlobalKey.new);
    }

    // 根据视口位置计算当前正在阅读哪一条用户提问，用于高亮右侧大纲横线
    void updateActiveOutlineItem() {
      if (userNodes.isEmpty) return;
      final vpBox =
          viewportKey.currentContext?.findRenderObject() as RenderBox?;
      if (vpBox == null || !vpBox.attached) return;
      final vpTop = vpBox.localToGlobal(Offset.zero).dy;

      String? bestId;
      var bestDistance = double.infinity;
      for (final node in userNodes) {
        final ctx = itemKeysRef.value[node.message.id]?.currentContext;
        if (ctx == null) continue;
        final box = ctx.findRenderObject() as RenderBox?;
        if (box == null || !box.attached) continue;
        final relativeY = box.localToGlobal(Offset.zero).dy - vpTop;
        // 优先选择位于视口顶部附近（允许略微滚过顶部）的提问
        final distance = (relativeY - 40).abs();
        if (distance < bestDistance) {
          bestDistance = distance;
          bestId = node.message.id;
        }
      }
      bestId ??= userNodes.last.message.id;
      if (activeUserMsgId.value != bestId) {
        activeUserMsgId.value = bestId;
      }
    }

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
        updateActiveOutlineItem();
      }

      scrollController.addListener(onScroll);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        updateActiveOutlineItem();
      });
      return () => scrollController.removeListener(onScroll);
    }, [scrollController, userNodes]);

    final streamLengthKey =
        (streamingMessage?.thinkingText.length ?? 0) +
        (streamingMessage?.contentText.length ?? 0);
    useEffect(() {
      if (!autoScrollEnabled.value) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!scrollController.hasClients) return;
        scrollController.jumpTo(scrollController.position.maxScrollExtent);
        updateActiveOutlineItem();
      });
      return null;
    }, [activePath.length, streamLengthKey, conversationId]);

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

    Future<void> jumpToMessage(String messageId) async {
      autoScrollEnabled.value = false;
      activeUserMsgId.value = messageId;

      final existingCtx = itemKeysRef.value[messageId]?.currentContext;
      if (existingCtx != null) {
        await Scrollable.ensureVisible(
          existingCtx,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          alignment: 0.08,
        );
        return;
      }

      // 目标消息尚未在当前可视窗口构建时，先按序号比例快速跳转后再精确对齐
      if (!scrollController.hasClients || activePath.isEmpty) return;
      final idx = activePath.indexWhere((n) => n.message.id == messageId);
      if (idx == -1) return;
      final ratio = idx / activePath.length.clamp(1, 999999);
      final targetOffset = (scrollController.position.maxScrollExtent * ratio)
          .clamp(0.0, scrollController.position.maxScrollExtent);
      scrollController.jumpTo(targetOffset);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = itemKeysRef.value[messageId]?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: 0.08,
          );
        }
      });
    }

    final totalCount = activePath.length + (streamingMessage != null ? 1 : 0);
    final showOutlineRail =
        userNodes.isNotEmpty && MediaQuery.sizeOf(context).width >= 600;

    final listView = CupertinoScrollbar(
      controller: scrollController,
      child: ListView.builder(
        key: viewportKey,
        controller: scrollController,
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          showOutlineRail ? 40 : 16,
          24,
        ),
        itemCount: totalCount,
        itemBuilder: (context, index) {
          Widget item;
          Key? itemKey;
          if (index < activePath.length) {
            final node = activePath[index];
            itemKey = keyForMessage(node.message.id);
            item = node.message.role == 'user'
                ? _UserMessageTile(node: node)
                : _AssistantMessageTile(node: node);
          } else {
            item = _StreamingAssistantTile(streaming: streamingMessage!);
          }

          return Center(
            key: itemKey,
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
        if (PlatformUtils.isDesktop)
          SelectableRegion(
            selectionControls: cupertinoDesktopTextSelectionControls,
            child: listView,
          )
        else
          listView,

        // 右侧极简提问大纲导轨（默认收起为细短横线，鼠标悬浮展开全部提问并支持点击快速定位）
        if (showOutlineRail)
          Positioned(
            right: 10,
            top: 24,
            bottom: 64,
            child: Align(
              alignment: Alignment.centerRight,
              child: _ConversationPromptOutline(
                userNodes: userNodes,
                activeMessageId:
                    activeUserMsgId.value ?? userNodes.last.message.id,
                onSelectMessage: jumpToMessage,
              ),
            ),
          ),

        // 悬浮“回到底部”圆角按钮
        Positioned(
          right: showOutlineRail ? 42 : 20,
          bottom: 14,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: showScrollToBottom.value ? 1.0 : 0.0,
            child: IgnorePointer(
              ignoring: !showScrollToBottom.value,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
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
        ),
      ],
    );
  }
}

/// 右侧用户提问快捷导航导轨（常态为极简短横线列表，悬停展开浮层卡片支持一键定位）
class _ConversationPromptOutline extends HookWidget {
  const _ConversationPromptOutline({
    required this.userNodes,
    required this.activeMessageId,
    required this.onSelectMessage,
  });

  final List<BranchMessageNode> userNodes;
  final String activeMessageId;
  final ValueChanged<String> onSelectMessage;

  @override
  Widget build(BuildContext context) {
    final expanded = useState(false);
    final hoveredId = useState<String?>(null);
    final outlineScrollController = useScrollController();
    final tokens = context.tokens;

    return MouseRegion(
      onEnter: (_) => expanded.value = true,
      onExit: (_) {
        expanded.value = false;
        hoveredId.value = null;
      },
      child: AnimatedCrossFade(
        duration: const Duration(milliseconds: 140),
        crossFadeState: expanded.value
            ? CrossFadeState.showSecond
            : CrossFadeState.showFirst,
        firstChild: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          color: CupertinoColors.transparent,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final node in userNodes)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: node.message.id == activeMessageId ? 16 : 10,
                      height: 2.5,
                      decoration: BoxDecoration(
                        color: node.message.id == activeMessageId
                            ? tokens.accent
                            : tokens.textTertiary.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        secondChild: Container(
          constraints: const BoxConstraints(maxWidth: 286, maxHeight: 400),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(AppTokens.radiusLg),
            border: Border.all(color: tokens.borderSubtle, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: CupertinoColors.black.withValues(
                  alpha: context.isDark ? 0.36 : 0.1,
                ),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: CupertinoScrollbar(
            controller: outlineScrollController,
            child: SingleChildScrollView(
              controller: outlineScrollController,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final node in userNodes)
                    _OutlinePromptRow(
                      node: node,
                      isActive: node.message.id == activeMessageId,
                      isHovered: hoveredId.value == node.message.id,
                      onHoverChanged: (h) {
                        hoveredId.value = h ? node.message.id : null;
                      },
                      onTap: () => onSelectMessage(node.message.id),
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

class _OutlinePromptRow extends StatelessWidget {
  const _OutlinePromptRow({
    required this.node,
    required this.isActive,
    required this.isHovered,
    required this.onHoverChanged,
    required this.onTap,
  });

  final BranchMessageNode node;
  final bool isActive;
  final bool isHovered;
  final ValueChanged<bool> onHoverChanged;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final preview = _extractPromptPreview(node.message);

    final textColor = isActive
        ? tokens.accent
        : isHovered
        ? tokens.textPrimary
        : tokens.textSecondary;
    final dashColor = isActive
        ? tokens.accent
        : isHovered
        ? tokens.textPrimary
        : tokens.textTertiary.withValues(alpha: 0.45);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHoverChanged(true),
      onExit: (_) => onHoverChanged(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            color: isHovered
                ? tokens.surfaceHover.withValues(alpha: 0.6)
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (node.hasBranches) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5.5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                  ),
                  child: Text(
                    '${node.siblingIndex + 1}/${node.siblingCount}',
                    style: TextStyle(
                      color: tokens.accent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  preview,
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: textColor,
                    fontSize: 13,
                    fontWeight: isActive || isHovered
                        ? FontWeight.w500
                        : FontWeight.w400,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: isActive ? 14 : 9,
                height: 2.5,
                decoration: BoxDecoration(
                  color: dashColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _extractPromptPreview(MessageEntity msg) {
    final clean = msg.plainText.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isNotEmpty) return clean;
    final blocks = decodeMessageBlocks(msg.blocksJson);
    final att = blocks.whereType<AttachmentBlock>().firstOrNull;
    if (att != null) return att.fileName;
    return '…';
  }
}

/// 分支版本切换条（`< 2 / 2 >`）
class _BranchPager extends ConsumerWidget {
  const _BranchPager({required this.node});

  final BranchMessageNode node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!node.hasBranches) return const SizedBox.shrink();
    final tokens = context.tokens;

    void switchTo(String? targetId) {
      if (targetId == null) return;
      ref
          .read(chatControllerProvider.notifier)
          .switchBranch(
            conversationId: node.message.conversationId,
            parentKey: node.parentKey,
            targetMessageId: targetId,
          );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 4),
        _PagerArrowButton(
          icon: CupertinoIcons.chevron_left,
          enabled: node.canGoPrevious,
          onTap: () => switchTo(node.previousSiblingId),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            '${node.siblingIndex + 1} / ${node.siblingCount}',
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
              decoration: TextDecoration.none,
            ),
          ),
        ),
        _PagerArrowButton(
          icon: CupertinoIcons.chevron_right,
          enabled: node.canGoNext,
          onTap: () => switchTo(node.nextSiblingId),
        ),
      ],
    );
  }
}

class _PagerArrowButton extends StatefulWidget {
  const _PagerArrowButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_PagerArrowButton> createState() => _PagerArrowButtonState();
}

class _PagerArrowButtonState extends State<_PagerArrowButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: _hovered && widget.enabled
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(5),
          ),
          alignment: Alignment.center,
          child: Icon(
            widget.icon,
            size: 12.5,
            color: widget.enabled
                ? tokens.textSecondary
                : tokens.textTertiary.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }
}

/// 用户消息气泡（支持无损编辑创建新分支，原问题与原回答均保留并通过 `< 2 / 2 >` 切换）
class _UserMessageTile extends HookConsumerWidget {
  const _UserMessageTile({required this.node});

  final BranchMessageNode node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final message = node.message;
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
    }, [editing.value, message.id]);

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

    final showDesktopBar =
        !editing.value && (hovered.value || node.hasBranches);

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
                    onLongPress: editing.value || !PlatformUtils.isMobile
                        ? null
                        : openMobileMenu,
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
          // 桌面端悬浮操作栏（复制 / 编辑 / 删除 + 分支版本切换 `< 2 / 2 >`）；移动端有分支时也展示切换条
          if (!editing.value && (PlatformUtils.isDesktop || node.hasBranches))
            AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: PlatformUtils.isDesktop
                  ? (showDesktopBar ? 1.0 : 0.0)
                  : 1.0,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (PlatformUtils.isDesktop) ...[
                      _InlineIconAction(
                        icon: CupertinoIcons.doc_on_doc,
                        tooltip: l10n.copy,
                        onTap: handleCopy,
                      ),
                      _InlineIconAction(
                        icon: CupertinoIcons.pencil,
                        tooltip: l10n.edit,
                        onTap: () => editing.value = true,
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
                    _BranchPager(node: node),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 已落库的 AI 回复消息（左侧通栏文档流 + 思考折叠卡片 + 操作栏/分支切换 + 右对齐 Token/耗时）
class _AssistantMessageTile extends HookConsumerWidget {
  const _AssistantMessageTile({required this.node});

  final BranchMessageNode node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final message = node.message;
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

    final showActionBar =
        !PlatformUtils.isDesktop || hovered.value || node.hasBranches;

    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: Column(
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
                child: Icon(
                  CupertinoIcons.sparkles,
                  size: 13,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  message.modelId ?? l10n.assistantFallbackName,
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

          for (final tb in thinkingBlocks)
            ThinkingCard(
              thinkingText: tb.text,
              isThinkingActive: false,
              autoCollapse: autoCollapse,
              durationMs: tb.durationMs ?? message.thinkingDurationMs,
            ),

          for (final tc in toolCalls)
            _ToolCallCard(call: tc, result: toolResults[tc.callId]),

          if (textContent.isNotEmpty) GomaoMarkdownBody(data: textContent),

          if (citations.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final c in citations) _CitationChip(citation: c)],
            ),
          ],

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

          // 底部操作条（左：操作按钮 + 分支版本切换；右：严格右对齐的 Token/耗时统计）
          const SizedBox(height: 6),
          Row(
            children: [
              AnimatedOpacity(
                duration: const Duration(milliseconds: 120),
                opacity: showActionBar ? 1.0 : 0.45,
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
                    _BranchPager(node: node),
                  ],
                ),
              ),
              if (metaParts.isNotEmpty) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    metaParts.join(' · '),
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textTertiary,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 正在流式输出的 AI 回复气泡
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
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => expanded.value = !expanded.value,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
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
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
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
      ),
    );
  }
}

class _InlineIconAction extends StatefulWidget {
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
  State<_InlineIconAction> createState() => _InlineIconActionState();
}

class _InlineIconActionState extends State<_InlineIconAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final minTap = PlatformUtils.isDesktop ? 28.0 : 36.0;
    return DesktopTooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: minTap,
            height: minTap,
            decoration: BoxDecoration(
              color: _hovered
                  ? (widget.isDanger ? tokens.dangerSoft : tokens.surfaceHover)
                  : CupertinoColors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: Alignment.center,
            child: Icon(
              widget.icon,
              size: 14.5,
              color: widget.isDanger
                  ? tokens.danger
                  : (_hovered ? tokens.textPrimary : tokens.textTertiary),
              semanticLabel: widget.tooltip,
            ),
          ),
        ),
      ),
    );
  }
}
