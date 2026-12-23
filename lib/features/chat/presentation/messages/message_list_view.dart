import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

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
import '../../../../shared/widgets/file_diff_preview.dart';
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

    final lastPixels = useRef<double>(0.0);
    final isProgrammaticScroll = useRef(false);
    final outlineThrottleTimer = useRef<Timer?>(null);
    final measuredHeights = useRef<Map<String, double>>({});

    useEffect(() {
      return () {
        outlineThrottleTimer.value?.cancel();
        outlineThrottleTimer.value = null;
      };
    }, const []);

    void recordMountedItemHeights() {
      for (final node in activePath) {
        final ctx = itemKeysRef.value[node.message.id]?.currentContext;
        final box = ctx?.findRenderObject() as RenderBox?;
        if (box != null && box.hasSize && box.size.height > 0) {
          measuredHeights.value[node.message.id] = box.size.height;
        }
      }
    }

    void scheduleOutlineSync() {
      if (isProgrammaticScroll.value) return;
      if (outlineThrottleTimer.value != null) return;
      outlineThrottleTimer.value = Timer(
        const Duration(milliseconds: 80),
        () {
          outlineThrottleTimer.value = null;
          recordMountedItemHeights();
          updateActiveOutlineItem();
        },
      );
    }

    void scrollToBottomIfPinned() {
      if (!autoScrollEnabled.value || !scrollController.hasClients) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!autoScrollEnabled.value || !scrollController.hasClients) return;
        final maxExtent = scrollController.position.maxScrollExtent;
        if (scrollController.position.pixels < maxExtent) {
          scrollController.jumpTo(maxExtent);
          lastPixels.value = maxExtent;
        }
      });
    }

    useEffect(() {
      void onScroll() {
        if (!scrollController.hasClients) return;
        final pos = scrollController.position;
        final distanceFromBottom = pos.maxScrollExtent - pos.pixels;
        final nearBottom = distanceFromBottom <= 96;
        // 仅当用户主动向上滚离底部时才关闭自动滚底；内容自然增高导致 maxScrollExtent 变大时保持锁底
        if (!isProgrammaticScroll.value) {
          if (nearBottom) {
            if (!autoScrollEnabled.value) autoScrollEnabled.value = true;
          } else if (pos.pixels < lastPixels.value - 2) {
            if (autoScrollEnabled.value) autoScrollEnabled.value = false;
          }
        }
        lastPixels.value = pos.pixels;

        final shouldShow = !autoScrollEnabled.value && distanceFromBottom > 180;
        if (showScrollToBottom.value != shouldShow) {
          showScrollToBottom.value = shouldShow;
        }
        scheduleOutlineSync();
      }

      scrollController.addListener(onScroll);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        recordMountedItemHeights();
        updateActiveOutlineItem();
      });
      return () => scrollController.removeListener(onScroll);
    }, [scrollController, userNodes]);

    final streamLengthKey =
        (streamingMessage?.thinkingText.length ?? 0) +
        (streamingMessage?.contentText.length ?? 0) +
        (streamingMessage?.toolCalls.length ?? 0) * 1000 +
        (streamingMessage?.toolResults.length ?? 0) * 1000 +
        (streamingMessage?.orderedBlocks.length ?? 0) * 500;
    useEffect(() {
      scrollToBottomIfPinned();
      return null;
    }, [activePath.length, streamLengthKey, conversationId]);

    void jumpToBottom() {
      autoScrollEnabled.value = true;
      showScrollToBottom.value = false;
      if (!scrollController.hasClients) return;
      scrollController.animateTo(
        scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }

    /// 计算已挂载目标项相对于视口顶部的精确目标滚动偏移量
    double? resolveExactOffset(String messageId) {
      if (!scrollController.hasClients) return null;
      final viewportBox =
          viewportKey.currentContext?.findRenderObject() as RenderBox?;
      final itemBox =
          itemKeysRef.value[messageId]?.currentContext?.findRenderObject()
              as RenderBox?;
      if (viewportBox == null ||
          !viewportBox.attached ||
          itemBox == null ||
          !itemBox.attached) {
        return null;
      }
      final viewportTop = viewportBox.localToGlobal(Offset.zero).dy;
      final itemTop = itemBox.localToGlobal(Offset.zero).dy;
      final desiredTopMargin = 20.0;
      final rawTarget =
          scrollController.offset + (itemTop - viewportTop) - desiredTopMargin;
      return rawTarget.clamp(0.0, scrollController.position.maxScrollExtent);
    }

    /// 基于实测历史项高度估算未挂载项的目标偏移量，避免按条数比例严重过冲导致先滚到底再弹回
    double estimateTargetOffset(int targetIndex) {
      final maxExtent = scrollController.position.maxScrollExtent;
      if (activePath.isEmpty || targetIndex <= 0) return 0.0;
      if (targetIndex >= activePath.length - 1) return maxExtent;

      recordMountedItemHeights();
      final heights = measuredHeights.value;
      final avgHeight = heights.isEmpty
          ? (maxExtent / activePath.length.clamp(1, 999999)).clamp(90.0, 420.0)
          : (heights.values.reduce((a, b) => a + b) / heights.length).clamp(
              80.0,
              460.0,
            );

      var sumBefore = 0.0;
      for (var i = 0; i < targetIndex; i++) {
        sumBefore += heights[activePath[i].message.id] ?? avgHeight;
      }
      var sumTotal = sumBefore;
      for (var i = targetIndex; i < activePath.length; i++) {
        sumTotal += heights[activePath[i].message.id] ?? avgHeight;
      }
      if (sumTotal <= 0) return 0.0;
      return ((sumBefore / sumTotal) * maxExtent).clamp(0.0, maxExtent);
    }

    Future<void> jumpToMessage(String messageId) async {
      if (!scrollController.hasClients || activePath.isEmpty) return;
      autoScrollEnabled.value = false;
      activeUserMsgId.value = messageId;
      isProgrammaticScroll.value = true;

      try {
        // 1. 目标已在可视区/缓存区内：一次直接平滑滚动到精确位置，绝不跳变也不回弹
        final directOffset = resolveExactOffset(messageId);
        if (directOffset != null) {
          await scrollController.animateTo(
            directOffset,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
          );
          return;
        }

        // 2. 目标暂未构建：基于实测高度平滑滚动至估算位置，构建完成后再按需轻柔微调
        final idx = activePath.indexWhere((n) => n.message.id == messageId);
        if (idx == -1) return;
        final estimated = estimateTargetOffset(idx);
        await scrollController.animateTo(
          estimated,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );

        // 等待新视口内的目标卡片挂载完成后检查是否需要小幅精准对齐
        await WidgetsBinding.instance.endOfFrame;
        if (!scrollController.hasClients) return;
        final refined = resolveExactOffset(messageId);
        if (refined != null && (refined - scrollController.offset).abs() > 16) {
          await scrollController.animateTo(
            refined,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
          );
        }
      } finally {
        isProgrammaticScroll.value = false;
        if (scrollController.hasClients) {
          lastPixels.value = scrollController.offset;
        }
      }
    }

    final totalCount = activePath.length + (streamingMessage != null ? 1 : 0);
    final showOutlineRail =
        userNodes.isNotEmpty && MediaQuery.sizeOf(context).width >= 600;
    final listPadding = EdgeInsets.fromLTRB(
      16,
      16,
      showOutlineRail ? 40 : 16,
      24,
    );

    Widget buildMessageRow(int index) {
      Widget item;
      Key? itemKey;
      if (index < activePath.length) {
        final node = activePath[index];
        itemKey = keyForMessage(node.message.id);
        item = node.message.role == 'user'
            ? _UserMessageTile(node: node)
            : _AssistantMessageTile(node: node);
      } else {
        item = _StreamingAssistantTile(
          streaming: streamingMessage!,
          onContentGrow: scrollToBottomIfPinned,
        );
      }

      return RepaintBoundary(
        child: Center(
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
        ),
      );
    }

    // 常规长度对话（<= 80 条消息）使用 SingleChildScrollView + Column + RepaintBoundary：
    // 1. maxScrollExtent 始终 100% 精确，向后滚动与大纲跳转彻底杜绝 Sliver 估算过冲导致的短暂白屏与回弹；
    // 2. GomaoMarkdownBody 已内置 AST 缓存且每条消息隔离 RepaintBoundary，滚动全程 GPU 图层合成丝滑流畅。
    // 超长对话（> 80 条）自动切回懒加载 ListView.builder 兼顾内存占用。
    final listView = CupertinoScrollbar(
      controller: scrollController,
      child: totalCount <= 80
          ? SingleChildScrollView(
              key: viewportKey,
              controller: scrollController,
              padding: listPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < totalCount; i++) buildMessageRow(i),
                ],
              ),
            )
          : ListView.builder(
              key: viewportKey,
              controller: scrollController,
              scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
              padding: listPadding,
              itemCount: totalCount,
              itemBuilder: (context, index) => buildMessageRow(index),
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
    final skillBlocks = blocks.whereType<SkillBlock>().toList();
    final text = blocks.whereType<TextBlock>().map((b) => b.text).join('\n');
    final editController = useTextEditingController(text: text);
    final keptAttachmentIds = useState<List<String>>(
      attachments.map((a) => a.attachmentId).toList(),
    );
    final keptSkillIds = useState<List<String>>(
      skillBlocks.map((s) => s.skillId).toList(),
    );

    useEffect(() {
      if (editing.value) {
        editController.text = text;
        editController.selection = TextSelection.collapsed(offset: text.length);
        keptAttachmentIds.value = attachments
            .map((a) => a.attachmentId)
            .toList();
        keptSkillIds.value = skillBlocks.map((s) => s.skillId).toList();
      }
      return null;
    }, [editing.value, message.id]);

    final editingAttachments = [
      for (final a in attachments)
        if (keptAttachmentIds.value.contains(a.attachmentId)) a,
    ];
    final editingSkills = [
      for (final s in skillBlocks)
        if (keptSkillIds.value.contains(s.skillId)) s,
    ];

    Future<void> handleSaveEdit() async {
      final next = editController.text.trim();
      if (next.isEmpty &&
          editingAttachments.isEmpty &&
          editingSkills.isEmpty) {
        return;
      }
      editing.value = false;
      try {
        await ref
            .read(chatControllerProvider.notifier)
            .editAndResendUserMessage(
              message,
              next,
              keptAttachmentIds: keptAttachmentIds.value,
              keptSkillIds: keptSkillIds.value,
            );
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
                  constraints: BoxConstraints(
                    maxWidth: 640,
                    minWidth: editing.value ? 360 : 0,
                  ),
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
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (editingAttachments.length > 2) ...[
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      for (final att in editingAttachments)
                                        _EditAttachmentChip(
                                          attachment: att,
                                          onRemove: () {
                                            keptAttachmentIds.value =
                                                keptAttachmentIds.value
                                                    .where(
                                                      (id) =>
                                                          id !=
                                                          att.attachmentId,
                                                    )
                                                    .toList();
                                          },
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                ],
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    if (editingAttachments.isNotEmpty &&
                                        editingAttachments.length <= 2) ...[
                                      for (var i = 0;
                                          i < editingAttachments.length;
                                          i++) ...[
                                        if (i > 0) const SizedBox(width: 5),
                                        _EditAttachmentChip(
                                          attachment: editingAttachments[i],
                                          onRemove: () {
                                            final removeId =
                                                editingAttachments[i]
                                                    .attachmentId;
                                            keptAttachmentIds.value =
                                                keptAttachmentIds.value
                                                    .where(
                                                      (id) => id != removeId,
                                                    )
                                                    .toList();
                                          },
                                        ),
                                      ],
                                      const SizedBox(width: 6),
                                    ],
                                    Expanded(
                                      child: CupertinoTextField(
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
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Row(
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
                                  if (skillBlocks.isNotEmpty || text.isNotEmpty)
                                    const SizedBox(height: 8),
                                ],
                                if (skillBlocks.isNotEmpty) ...[
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 5,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      for (final sb in skillBlocks)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: tokens.accent.withValues(
                                              alpha: 0.14,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              AppTokens.radiusPill,
                                            ),
                                            border: Border.all(
                                              color: tokens.accent.withValues(
                                                alpha: 0.34,
                                              ),
                                              width: 0.7,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                CupertinoIcons.sparkles,
                                                size: 11.5,
                                                color: tokens.accent,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                '/${sb.skillName}',
                                                style: TextStyle(
                                                  color: tokens.accent,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                  if (text.isNotEmpty)
                                    const SizedBox(height: 6),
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

/// 编辑历史用户消息时的紧凑附件胶囊（与输入框保持同行展示）
class _EditAttachmentChip extends StatelessWidget {
  const _EditAttachmentChip({
    required this.attachment,
    required this.onRemove,
  });

  final AttachmentBlock attachment;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      constraints: const BoxConstraints(maxWidth: 180),
      padding: const EdgeInsets.fromLTRB(8, 3.5, 5, 3.5),
      decoration: BoxDecoration(
        color: tokens.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(AppTokens.radiusPill),
        border: Border.all(color: tokens.borderSubtle, width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            attachment.isImage
                ? CupertinoIcons.photo
                : CupertinoIcons.doc_text,
            size: 13,
            color: tokens.accent,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              attachment.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: tokens.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 4),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onRemove,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(
                  CupertinoIcons.xmark,
                  size: 11,
                  color: tokens.textTertiary,
                ),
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

    final estimatedOutputTokens = () {
      if ((message.completionTokens ?? 0) > 0) {
        return message.completionTokens!;
      }
      final thinkingJoined = blocks
          .whereType<ThinkingBlock>()
          .map((b) => b.text)
          .join('\n');
      return TextUtils.estimateTokens('$thinkingJoined\n$textContent');
    }();
    final tokensPerSec =
        (message.latencyMs != null && message.latencyMs! > 0)
        ? TextUtils.formatTokensPerSecond(
            outputTokens: estimatedOutputTokens,
            durationMs: message.latencyMs!,
          )
        : null;

    final metaParts = <String>[
      if (message.promptTokens != null || message.completionTokens != null)
        l10n.tokensUsage(
          TextUtils.formatCompactTokens(message.promptTokens ?? 0),
          TextUtils.formatCompactTokens(message.completionTokens ?? 0),
        ),
      ?tokensPerSec,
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

          ..._buildChronologicalBlockWidgets(
            blocks: blocks,
            toolResults: toolResults,
            toolStartedAt: const {},
            autoCollapseThinking: autoCollapse,
            fallbackThinkingDurationMs: message.thinkingDurationMs,
          ),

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
  const _StreamingAssistantTile({
    required this.streaming,
    this.onContentGrow,
  });

  final StreamingMessageState streaming;
  final VoidCallback? onContentGrow;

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
        ...() {
          final liveBlocks = streaming.orderedBlocks.isNotEmpty
              ? streaming.orderedBlocks
              : <MessageBlock>[
                  if (streaming.thinkingText.isNotEmpty)
                    ThinkingBlock(
                      text: streaming.thinkingText,
                      durationMs: streaming.thinkingDurationMs,
                      signature: streaming.thinkingSignature,
                    ),
                  ...streaming.toolCalls,
                  if (streaming.contentText.isNotEmpty)
                    TextBlock(text: streaming.contentText),
                ];
          final toolResultsMap = {
            for (final tr in streaming.toolResults) tr.callId: tr,
          };
          final rendered = _buildChronologicalBlockWidgets(
            blocks: liveBlocks,
            toolResults: toolResultsMap,
            toolStartedAt: streaming.toolCallStartedAt,
            autoCollapseThinking: autoCollapse,
            fallbackThinkingDurationMs: streaming.thinkingDurationMs,
            isStreaming: true,
            isLastThinkingActive: streaming.isThinkingActive,
            activeThinkingStartedAt: streaming.thinkingStartedAt,
            onStreamingContentGrow: onContentGrow,
          );
          if (rendered.isNotEmpty) return rendered;
          return <Widget>[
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
          ];
        }(),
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

/// 按时间先后将消息块列表组装为可视化控件序列（保证思考、正文与工具调用严格按发生顺序交错呈现）
List<Widget> _buildChronologicalBlockWidgets({
  required List<MessageBlock> blocks,
  required Map<String, ToolResultBlock> toolResults,
  required Map<String, DateTime> toolStartedAt,
  required bool autoCollapseThinking,
  int? fallbackThinkingDurationMs,
  bool isStreaming = false,
  bool isLastThinkingActive = false,
  DateTime? activeThinkingStartedAt,
  VoidCallback? onStreamingContentGrow,
}) {
  final widgets = <Widget>[];
  final lastThinkingIdx = blocks.lastIndexWhere((b) => b is ThinkingBlock);

  var i = 0;
  while (i < blocks.length) {
    final block = blocks[i];
    switch (block) {
      case ThinkingBlock():
        final isActive =
            isStreaming && isLastThinkingActive && i == lastThinkingIdx;
        widgets.add(
          ThinkingCard(
            thinkingText: block.text,
            isThinkingActive: isActive,
            autoCollapse: autoCollapseThinking,
            durationMs: block.durationMs ?? fallbackThinkingDurationMs,
            thinkingStartedAt: isActive ? activeThinkingStartedAt : null,
          ),
        );
        i++;

      case TextBlock(:final text):
        if (text.isNotEmpty) {
          final hasMoreVisible = blocks.skip(i + 1).any(
            (b) =>
                b is ToolCallBlock ||
                b is ThinkingBlock ||
                (b is TextBlock && b.text.isNotEmpty),
          );
          final isActiveStreamingTail = isStreaming && !hasMoreVisible;
          widgets.add(
            Padding(
              padding: EdgeInsets.only(bottom: hasMoreVisible ? 10 : 0),
              child: isActiveStreamingTail
                  ? _SmoothStreamingMarkdown(
                      key: ValueKey('smooth_text_$i'),
                      text: text,
                      onContentGrow: onStreamingContentGrow,
                    )
                  : GomaoMarkdownBody(data: text),
            ),
          );
        }
        i++;

      case ToolCallBlock():
        // 将同一阶段连续发生的工具调用归并为一个时间线执行组（忽略穿插其间的 ToolResultBlock）
        final group = <ToolCallBlock>[];
        while (i < blocks.length &&
            (blocks[i] is ToolCallBlock || blocks[i] is ToolResultBlock)) {
          if (blocks[i] is ToolCallBlock) {
            group.add(blocks[i] as ToolCallBlock);
          }
          i++;
        }
        if (group.length == 1) {
          final tc = group.first;
          widgets.add(
            _ToolCallCard(
              key: ValueKey('tool_${tc.callId}'),
              call: tc,
              result: toolResults[tc.callId],
              startedAt: toolStartedAt[tc.callId],
            ),
          );
        } else if (group.length > 1) {
          widgets.add(
            _ToolExecutionGroupCard(
              key: ValueKey('tool_group_${group.first.callId}'),
              calls: group,
              toolResults: toolResults,
              toolStartedAt: toolStartedAt,
              isStreaming: isStreaming,
            ),
          );
        }

      case ToolResultBlock() ||
          AttachmentBlock() ||
          SkillBlock() ||
          CitationBlock() ||
          ErrorBlock():
        i++;
    }
  }
  return widgets;
}

/// 60fps 逐字流光 Markdown 渲染器（vsync 逐字平滑吐出 + 底部柔光呼吸流光条与光晕核心，兼顾酷炫动效与高帧率性能）
class _SmoothStreamingMarkdown extends StatefulWidget {
  const _SmoothStreamingMarkdown({
    super.key,
    required this.text,
    this.onContentGrow,
  });

  final String text;
  final VoidCallback? onContentGrow;

  @override
  State<_SmoothStreamingMarkdown> createState() =>
      _SmoothStreamingMarkdownState();
}

class _SmoothStreamingMarkdownState extends State<_SmoothStreamingMarkdown>
    with TickerProviderStateMixin {
  late final AnimationController _auraCtrl;
  Timer? _revealTimer;
  double _cursorPos = 0;
  int _visibleLength = 0;

  @override
  void initState() {
    super.initState();
    _auraCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();

    if (widget.text.isNotEmpty) {
      _visibleLength = _safeAdvance(widget.text, 0, 1);
      _cursorPos = _visibleLength.toDouble();
      _ensureRevealTimer();
    }
  }

  @override
  void didUpdateWidget(covariant _SmoothStreamingMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text.length < _visibleLength) {
      _visibleLength = widget.text.length;
      _cursorPos = _visibleLength.toDouble();
    }
    _ensureRevealTimer();
  }

  /// 按 UTF-16 安全步进，避免截断 Emoji 或生僻汉字代理对
  static int _safeAdvance(String source, int current, int step) {
    var next = (current + step).clamp(0, source.length);
    if (next > 0 && next < source.length) {
      final prevUnit = source.codeUnitAt(next - 1);
      if (prevUnit >= 0xD800 && prevUnit <= 0xDBFF) {
        next++;
      }
    }
    return next;
  }

  void _ensureRevealTimer() {
    if (_visibleLength >= widget.text.length) {
      _revealTimer?.cancel();
      _revealTimer = null;
      return;
    }
    if (_revealTimer != null) return;

    // 16ms (~60fps) 逐字平滑步进：常规每帧 1 字，极大积压时平滑小幅提速，彻底杜绝大段突跳
    _revealTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted) {
        _revealTimer?.cancel();
        _revealTimer = null;
        return;
      }
      final targetLen = widget.text.length;
      final backlog = targetLen - _visibleLength;
      if (backlog <= 0) {
        _revealTimer?.cancel();
        _revealTimer = null;
        return;
      }

      final double deltaPerFrame;
      if (backlog <= 24) {
        deltaPerFrame = 0.85; // ~53 字/秒，清晰可见的逐字流出感
      } else if (backlog <= 90) {
        deltaPerFrame = 1.25; // ~78 字/秒，丝滑流畅
      } else if (backlog <= 220) {
        deltaPerFrame = 2.0; // ~125 字/秒，大段平稳追赶
      } else {
        deltaPerFrame = (backlog / 60).clamp(2.5, 8.0);
      }

      _cursorPos = math.min(targetLen.toDouble(), _cursorPos + deltaPerFrame);
      final targetInt = _cursorPos.floor();
      if (targetInt > _visibleLength) {
        final nextLen = _safeAdvance(
          widget.text,
          _visibleLength,
          targetInt - _visibleLength,
        );
        setState(() {
          _visibleLength = nextLen;
        });
        widget.onContentGrow?.call();
      }
    });
  }

  @override
  void dispose() {
    _revealTimer?.cancel();
    _auraCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final slice = _visibleLength >= widget.text.length
        ? widget.text
        : widget.text.substring(0, _visibleLength);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GomaoMarkdownBody(data: slice),
        const SizedBox(height: 6),
        // 底部极光流光呼吸指示器（比普通光标更现代、丝滑且不打断 Markdown 排版）
        AnimatedBuilder(
          animation: _auraCtrl,
          builder: (_, _) {
            final t = _auraCtrl.value;
            final pulse = (math.sin(t * 2 * math.pi) + 1) / 2;
            final shimmerX = -1.2 + t * 2.4;
            final orbColor = tokens.accent;
            final auroraSecondary = context.isDark
                ? const Color(0xFF38BDF8)
                : const Color(0xFF0EA5E9);

            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [auroraSecondary, orbColor],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: orbColor.withValues(alpha: 0.35 + pulse * 0.35),
                        blurRadius: 6 + pulse * 6,
                        spreadRadius: 0.5 + pulse * 1.5,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 7),
                Container(
                  width: 56,
                  height: 3.5,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    gradient: LinearGradient(
                      begin: Alignment(shimmerX - 0.8, 0),
                      end: Alignment(shimmerX + 0.8, 0),
                      colors: [
                        orbColor.withValues(alpha: 0.12),
                        auroraSecondary.withValues(alpha: 0.75),
                        orbColor.withValues(alpha: 0.9),
                        orbColor.withValues(alpha: 0.12),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// 将底层工具名和 JSON 参数解析为面向用户的 ChatGPT / WorkBuddy 风格可读动作描述（含清晰的读/写/新建文件彩色标签）
class _ToolActionPresentation {
  const _ToolActionPresentation({
    required this.icon,
    required this.runningLabel,
    required this.doneLabel,
    this.targetPreview,
    this.badgeLabel,
    this.badgeColor,
    this.metaHint,
  });

  final IconData icon;
  final String runningLabel;
  final String doneLabel;
  final String? targetPreview;
  final String? badgeLabel;
  final Color? badgeColor;
  final String? metaHint;
}

/// 醒目的文件读写操作彩色胶囊标签（清晰区分 读文件 / 修改文件 / 新建文件 / 目录 / 搜索）
class _ToolOperationBadge extends StatelessWidget {
  const _ToolOperationBadge({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: context.isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: color.withValues(alpha: context.isDark ? 0.36 : 0.28),
          width: 0.7,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.1,
        ),
      ),
    );
  }
}

_ToolActionPresentation _describeToolCall(
  BuildContext context,
  ToolCallBlock call, {
  ToolResultBlock? result,
}) {
  final l10n = context.l10n;
  final isDark = context.isDark;
  final readColor = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
  final editColor = isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
  final createColor = isDark
      ? const Color(0xFF4ADE80)
      : const Color(0xFF15803D);
  final searchColor = isDark
      ? const Color(0xFFA78BFA)
      : const Color(0xFF7C3AED);

  Map<String, dynamic> args = const {};
  try {
    final decoded = jsonDecode(call.argumentsJson);
    if (decoded is Map<String, dynamic>) args = decoded;
  } catch (_) {}

  Map<String, dynamic>? parsedResult;
  if (result != null && !result.isError && result.content.trim().startsWith('{')) {
    try {
      final decoded = jsonDecode(result.content);
      if (decoded is Map<String, dynamic>) parsedResult = decoded;
    } catch (_) {}
  }

  String? pickString(List<String> keys) {
    for (final k in keys) {
      final v = args[k];
      if (v is String && v.trim().isNotEmpty) {
        return v.trim();
      }
    }
    return null;
  }

  String? firstShortArg() {
    for (final entry in args.entries) {
      final v = entry.value;
      if (v is String && v.trim().isNotEmpty) {
        return TextUtils.truncate(v.trim(), 42);
      }
    }
    return null;
  }

  String? hostOrUrl(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.host.isNotEmpty) {
      return uri.host;
    }
    return TextUtils.truncate(raw, 42);
  }

  String? readFileMeta() {
    final start = (parsedResult?['start_line'] as num?)?.toInt() ??
        (args['start_line'] as num?)?.toInt();
    final end = (parsedResult?['end_line'] as num?)?.toInt();
    final total = (parsedResult?['total_lines'] as num?)?.toInt();
    if (start != null && end != null && (start > 1 || (total != null && end < total))) {
      return 'L$start–$end';
    }
    if (total != null && total > 0) {
      return l10n.toolReadLinesCount(total);
    }
    return null;
  }

  final writeExistedBefore = parsedResult?['existed_before'] as bool?;

  return switch (call.toolName) {
    'workspace_list_files' => _ToolActionPresentation(
      icon: CupertinoIcons.folder,
      runningLabel: l10n.toolListFilesRunning,
      doneLabel: l10n.toolListFilesDone,
      targetPreview: pickString(['relative_path', 'workspace_root']) ?? '.',
      badgeLabel: l10n.toolBadgeList,
      badgeColor: readColor,
    ),
    'workspace_read_file' => _ToolActionPresentation(
      icon: CupertinoIcons.doc_text,
      runningLabel: l10n.toolReadFileRunning,
      doneLabel: l10n.toolReadFileDone,
      targetPreview: pickString(['relative_path']),
      badgeLabel: l10n.toolBadgeRead,
      badgeColor: readColor,
      metaHint: readFileMeta(),
    ),
    'workspace_search_files' => _ToolActionPresentation(
      icon: CupertinoIcons.search,
      runningLabel: l10n.toolSearchFilesRunning,
      doneLabel: l10n.toolSearchFilesDone,
      targetPreview: pickString(['query']),
      badgeLabel: l10n.toolBadgeSearch,
      badgeColor: searchColor,
    ),
    'workspace_write_file' => _ToolActionPresentation(
      icon: writeExistedBefore == false
          ? CupertinoIcons.doc_append
          : CupertinoIcons.pencil_ellipsis_rectangle,
      runningLabel: l10n.toolWriteFileRunning,
      doneLabel: l10n.toolWriteFileDone,
      targetPreview: pickString(['relative_path']),
      badgeLabel: writeExistedBefore == null
          ? l10n.toolBadgeWrite
          : writeExistedBefore
          ? l10n.toolBadgeEdit
          : l10n.toolBadgeCreate,
      badgeColor: writeExistedBefore == false ? createColor : editColor,
    ),
    'web_search' => _ToolActionPresentation(
      icon: CupertinoIcons.globe,
      runningLabel: l10n.toolWebSearchRunning,
      doneLabel: l10n.toolWebSearchDone,
      targetPreview: pickString(['query']),
    ),
    'fetch_webpage' => _ToolActionPresentation(
      icon: CupertinoIcons.link,
      runningLabel: l10n.toolFetchWebpageRunning,
      doneLabel: l10n.toolFetchWebpageDone,
      targetPreview: hostOrUrl(pickString(['url'])),
    ),
    'use_skill' => _ToolActionPresentation(
      icon: CupertinoIcons.sparkles,
      runningLabel: l10n.toolUseSkillRunning,
      doneLabel: l10n.toolUseSkillDone,
      targetPreview: pickString(['name']),
    ),
    'list_skills' => _ToolActionPresentation(
      icon: CupertinoIcons.sparkles,
      runningLabel: l10n.toolListSkillsRunning,
      doneLabel: l10n.toolListSkillsDone,
    ),
    'create_skill' => _ToolActionPresentation(
      icon: CupertinoIcons.sparkles,
      runningLabel: l10n.toolCreateSkillRunning,
      doneLabel: l10n.toolCreateSkillDone,
      targetPreview: pickString(['name']),
    ),
    'delete_skill' => _ToolActionPresentation(
      icon: CupertinoIcons.sparkles,
      runningLabel: l10n.toolDeleteSkillRunning,
      doneLabel: l10n.toolDeleteSkillDone,
      targetPreview: pickString(['name']),
    ),
    'search_skills_sh' => _ToolActionPresentation(
      icon: CupertinoIcons.search,
      runningLabel: l10n.toolSearchSkillsRunning,
      doneLabel: l10n.toolSearchSkillsDone,
      targetPreview: pickString(['query']),
    ),
    'install_skill_sh' => _ToolActionPresentation(
      icon: CupertinoIcons.cloud_download,
      runningLabel: l10n.toolInstallSkillRunning,
      doneLabel: l10n.toolInstallSkillDone,
      targetPreview: pickString(['skillId', 'source']),
    ),
    'list_mcp_servers' => _ToolActionPresentation(
      icon: CupertinoIcons.link,
      runningLabel: l10n.toolListMcpRunning,
      doneLabel: l10n.toolListMcpDone,
    ),
    'add_mcp_server' || 'connect_mcp_server' => _ToolActionPresentation(
      icon: CupertinoIcons.link,
      runningLabel: l10n.toolConnectMcpRunning,
      doneLabel: l10n.toolConnectMcpDone,
      targetPreview: pickString(['name', 'url']),
    ),
    _ => _ToolActionPresentation(
      icon: CupertinoIcons.wrench_fill,
      runningLabel: l10n.toolGenericRunning(call.toolName),
      doneLabel: call.toolName,
      targetPreview: firstShortArg(),
    ),
  };
}

String _prettyJsonOrRaw(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  try {
    final decoded = jsonDecode(trimmed);
    return const JsonEncoder.withIndent('  ').convert(decoded);
  } catch (_) {
    return trimmed;
  }
}

/// 实时/已完成耗时徽标（等宽数字防抖动）
class _LiveDurationLabel extends HookWidget {
  const _LiveDurationLabel({
    required this.isRunning,
    this.startedAt,
    this.finalDurationMs,
    this.baseElapsedMs = 0,
  });

  final bool isRunning;
  final DateTime? startedAt;
  final int? finalDurationMs;
  final int baseElapsedMs;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final liveMs = useState<int>(
      startedAt != null
          ? DateTime.now().difference(startedAt!).inMilliseconds
          : 0,
    );

    useEffect(() {
      if (!isRunning || startedAt == null) return null;
      liveMs.value = DateTime.now().difference(startedAt!).inMilliseconds;
      final timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        liveMs.value = DateTime.now().difference(startedAt!).inMilliseconds;
      });
      return timer.cancel;
    }, [isRunning, startedAt]);

    int? displayMs;
    if (isRunning) {
      if (startedAt != null) {
        displayMs = baseElapsedMs + liveMs.value;
      } else if (baseElapsedMs > 0) {
        displayMs = baseElapsedMs;
      }
    } else {
      displayMs = finalDurationMs;
    }

    if (displayMs == null) return const SizedBox.shrink();

    return Text(
      TextUtils.formatDurationMs(displayMs < 0 ? 0 : displayMs),
      style: TextStyle(
        color: isRunning ? tokens.accent : tokens.textTertiary,
        fontSize: 11.5,
        fontWeight: isRunning ? FontWeight.w600 : FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// ChatGPT / WorkBuddy 风格多步骤工具执行时间线卡片
class _ToolExecutionGroupCard extends HookWidget {
  const _ToolExecutionGroupCard({
    super.key,
    required this.calls,
    required this.toolResults,
    required this.toolStartedAt,
    required this.isStreaming,
  });

  final List<ToolCallBlock> calls;
  final Map<String, ToolResultBlock> toolResults;
  final Map<String, DateTime> toolStartedAt;
  final bool isStreaming;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;

    final completedCount = calls
        .where((c) => toolResults.containsKey(c.callId))
        .length;
    final anyRunning = completedCount < calls.length;
    final anyError = calls.any((c) => toolResults[c.callId]?.isError == true);

    final expanded = useState(anyRunning);
    final userToggled = useRef(false);

    useEffect(() {
      if (anyRunning && !userToggled.value && !expanded.value) {
        expanded.value = true;
      }
      return null;
    }, [anyRunning]);

    // 汇总已完成工具耗时，并找出当前正在执行工具的起始时间用于实时跳动总耗时
    var completedDurationMs = 0;
    var hasAnyFinalDuration = false;
    DateTime? activeRunningStart;
    ToolCallBlock? activeRunningCall;

    for (final c in calls) {
      final res = toolResults[c.callId];
      if (res != null) {
        if (res.durationMs != null) {
          completedDurationMs += res.durationMs!;
          hasAnyFinalDuration = true;
        }
      } else if (activeRunningCall == null) {
        activeRunningCall = c;
        activeRunningStart = toolStartedAt[c.callId];
      }
    }

    String headerTitle;
    if (anyRunning && activeRunningCall != null) {
      final activeDesc = _describeToolCall(context, activeRunningCall);
      final target = activeDesc.targetPreview;
      final suffix = target != null && target.isNotEmpty ? ' · $target' : '';
      headerTitle =
          '${activeDesc.runningLabel} (${completedCount + 1}/${calls.length})$suffix';
    } else if (anyError) {
      headerTitle = l10n.toolStepsWithErrors(calls.length);
    } else {
      headerTitle = l10n.toolStepsCompleted(calls.length);
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: tokens.surfaceSecondary.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: anyRunning
              ? tokens.accent.withValues(alpha: 0.35)
              : anyError
              ? tokens.danger.withValues(alpha: 0.38)
              : tokens.borderSubtle,
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                userToggled.value = true;
                expanded.value = !expanded.value;
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8.5,
                ),
                child: Row(
                  children: [
                    if (anyRunning)
                      const CupertinoActivityIndicator(radius: 6.5)
                    else
                      Icon(
                        anyError
                            ? CupertinoIcons.exclamationmark_circle_fill
                            : CupertinoIcons.checkmark_circle_fill,
                        size: 14.5,
                        color: anyError ? tokens.danger : tokens.accent,
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        headerTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _LiveDurationLabel(
                      isRunning: anyRunning,
                      startedAt: activeRunningStart,
                      baseElapsedMs: completedDurationMs,
                      finalDurationMs: hasAnyFinalDuration
                          ? completedDurationMs
                          : null,
                    ),
                    const SizedBox(width: 6),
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
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: tokens.borderSubtle, width: 0.6),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var idx = 0; idx < calls.length; idx++)
                    _ToolStepTimelineRow(
                      key: ValueKey('step_${calls[idx].callId}'),
                      call: calls[idx],
                      result: toolResults[calls[idx].callId],
                      startedAt: toolStartedAt[calls[idx].callId],
                      isLast: idx == calls.length - 1,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 时间线内的单个工具调用步骤行（带左侧竖轨、动作摘要、实时/最终耗时与可展开入参结果）
class _ToolStepTimelineRow extends HookWidget {
  const _ToolStepTimelineRow({
    super.key,
    required this.call,
    this.result,
    this.startedAt,
    required this.isLast,
  });

  final ToolCallBlock call;
  final ToolResultBlock? result;
  final DateTime? startedAt;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final expanded = useState(false);
    final hovered = useState(false);
    final tokens = context.tokens;
    final isRunning = result == null;
    final isError = result?.isError ?? false;
    final desc = _describeToolCall(context, call, result: result);
    final diffSnap = useMemoized(
      () => result == null || isError
          ? null
          : WorkspaceFileChangeSnapshot.tryParse(result!.content),
      [result?.content, isError],
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 左侧状态圆点与时间线连接轨
          SizedBox(
            width: 18,
            child: Column(
              children: [
                const SizedBox(height: 6),
                if (isRunning && startedAt != null)
                  const CupertinoActivityIndicator(radius: 5.5)
                else if (isRunning)
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: tokens.textTertiary.withValues(alpha: 0.45),
                      shape: BoxShape.circle,
                    ),
                  )
                else
                  Icon(
                    isError
                        ? CupertinoIcons.xmark_circle_fill
                        : CupertinoIcons.checkmark_circle_fill,
                    size: 12.5,
                    color: isError ? tokens.danger : tokens.accent,
                  ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 1.2,
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      color: tokens.border,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    onEnter: (_) => hovered.value = true,
                    onExit: (_) => hovered.value = false,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => expanded.value = !expanded.value,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4.5,
                        ),
                        decoration: BoxDecoration(
                          color: hovered.value
                              ? tokens.surfaceHover.withValues(alpha: 0.8)
                              : CupertinoColors.transparent,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          children: [
                            if (desc.badgeLabel != null &&
                                desc.badgeColor != null) ...[
                              _ToolOperationBadge(
                                label: desc.badgeLabel!,
                                color: isError
                                    ? tokens.danger
                                    : desc.badgeColor!,
                              ),
                              const SizedBox(width: 6),
                            ] else ...[
                              Icon(
                                desc.icon,
                                size: 12.5,
                                color: isError
                                    ? tokens.danger
                                    : isRunning && startedAt != null
                                    ? tokens.accent
                                    : tokens.textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isRunning && startedAt != null
                                    ? desc.runningLabel
                                    : desc.doneLabel,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                            if (desc.targetPreview != null &&
                                desc.targetPreview!.isNotEmpty) ...[
                              if (desc.badgeLabel == null)
                                const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  desc.targetPreview!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: desc.badgeLabel != null
                                        ? tokens.textPrimary
                                        : tokens.textTertiary,
                                    fontSize: 11.5,
                                    fontFamily: 'monospace',
                                    fontWeight: desc.badgeLabel != null
                                        ? FontWeight.w500
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                            ] else
                              const Spacer(),
                            if (desc.metaHint != null) ...[
                              const SizedBox(width: 6),
                              Text(
                                desc.metaHint!,
                                style: TextStyle(
                                  color: tokens.textTertiary,
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ],
                            if (diffSnap != null) ...[
                              const SizedBox(width: 6),
                              DiffStatsBadge(
                                added: diffSnap.addedLines,
                                removed: diffSnap.removedLines,
                              ),
                            ],
                            const SizedBox(width: 6),
                            _LiveDurationLabel(
                              isRunning: isRunning,
                              startedAt: startedAt,
                              finalDurationMs: result?.durationMs,
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              expanded.value
                                  ? CupertinoIcons.chevron_up
                                  : CupertinoIcons.chevron_down,
                              size: 10.5,
                              color: tokens.textTertiary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (expanded.value)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(7, 4, 4, 4),
                      child: _ToolCallDetailBox(call: call, result: result),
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

/// 单个工具调用（Function Calling / MCP）ChatGPT / WorkBuddy 风格可折叠卡片（含实时与完成耗时）
class _ToolCallCard extends HookWidget {
  const _ToolCallCard({
    super.key,
    required this.call,
    this.result,
    this.startedAt,
  });

  final ToolCallBlock call;
  final ToolResultBlock? result;
  final DateTime? startedAt;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final isRunning = result == null;
    final isError = result?.isError ?? false;
    final desc = _describeToolCall(context, call, result: result);
    final diffSnap = useMemoized(
      () => result == null || isError
          ? null
          : WorkspaceFileChangeSnapshot.tryParse(result!.content),
      [result?.content, isError],
    );
    final expanded = useState(diffSnap != null);
    final userToggled = useRef(false);

    useEffect(() {
      if (diffSnap != null && !userToggled.value && !expanded.value) {
        expanded.value = true;
      }
      return null;
    }, [diffSnap != null]);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: tokens.surfaceSecondary.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: isRunning
              ? tokens.accent.withValues(alpha: 0.35)
              : isError
              ? tokens.danger.withValues(alpha: 0.4)
              : tokens.borderSubtle,
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                userToggled.value = true;
                expanded.value = !expanded.value;
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8.5,
                ),
                child: Row(
                  children: [
                    if (isRunning)
                      const CupertinoActivityIndicator(radius: 6.5)
                    else
                      Icon(
                        isError
                            ? CupertinoIcons.exclamationmark_circle_fill
                            : CupertinoIcons.checkmark_circle_fill,
                        size: 14.5,
                        color: isError ? tokens.danger : tokens.accent,
                      ),
                    const SizedBox(width: 8),
                    if (desc.badgeLabel != null && desc.badgeColor != null) ...[
                      _ToolOperationBadge(
                        label: desc.badgeLabel!,
                        color: isError ? tokens.danger : desc.badgeColor!,
                      ),
                    ] else ...[
                      Icon(
                        desc.icon,
                        size: 13.5,
                        color: isError ? tokens.danger : tokens.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isRunning ? desc.runningLabel : desc.doneLabel,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (desc.targetPreview != null &&
                        desc.targetPreview!.isNotEmpty) ...[
                      const SizedBox(width: 7),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.surface.withValues(alpha: 0.75),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            desc.targetPreview!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: tokens.textPrimary,
                              fontSize: 11.5,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ] else
                      const Spacer(),
                    if (desc.metaHint != null) ...[
                      const SizedBox(width: 7),
                      Text(
                        desc.metaHint!,
                        style: TextStyle(
                          color: tokens.textTertiary,
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                    if (diffSnap != null) ...[
                      const SizedBox(width: 8),
                      DiffStatsBadge(
                        added: diffSnap.addedLines,
                        removed: diffSnap.removedLines,
                      ),
                    ],
                    const SizedBox(width: 8),
                    _LiveDurationLabel(
                      isRunning: isRunning,
                      startedAt: startedAt,
                      finalDurationMs: result?.durationMs,
                    ),
                    const SizedBox(width: 6),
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
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: tokens.borderSubtle, width: 0.6),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(11, 8, 11, 10),
              child: _ToolCallDetailBox(call: call, result: result),
            ),
        ],
      ),
    );
  }
}

/// 工具入参与执行结果的展开详情区
class _ToolCallDetailBox extends StatelessWidget {
  const _ToolCallDetailBox({required this.call, this.result});

  final ToolCallBlock call;
  final ToolResultBlock? result;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final isError = result?.isError ?? false;
    final diffSnap = result == null || isError
        ? null
        : WorkspaceFileChangeSnapshot.tryParse(result!.content);

    if (diffSnap != null) {
      return FileDiffPreviewCard(
        filePath: diffSnap.displayPath,
        absolutePath: diffSnap.absolutePath,
        beforeContent: diffSnap.beforeContent,
        afterContent: diffSnap.afterContent,
        existedBefore: diffSnap.existedBefore,
        allowRevert: true,
      );
    }

    final formattedArgs = _prettyJsonOrRaw(call.argumentsJson);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${l10n.toolDetailLabel}: ${call.toolName}',
          style: TextStyle(
            color: tokens.textTertiary,
            fontSize: 11,
            fontFamily: 'monospace',
            fontWeight: FontWeight.w500,
          ),
        ),
        if (formattedArgs.isNotEmpty && formattedArgs != '{}') ...[
          const SizedBox(height: 5),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: tokens.borderSubtle, width: 0.6),
            ),
            child: Text(
              TextUtils.truncate(formattedArgs, 600),
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 11.5,
                fontFamily: 'monospace',
                height: 1.38,
              ),
            ),
          ),
        ],
        if (result != null && result!.content.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isError
                  ? tokens.dangerSoft.withValues(alpha: 0.5)
                  : tokens.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: isError
                    ? tokens.danger.withValues(alpha: 0.35)
                    : tokens.borderSubtle,
                width: 0.6,
              ),
            ),
            child: Text(
              TextUtils.truncate(result!.content, 900),
              style: TextStyle(
                color: isError ? tokens.danger : tokens.textSecondary,
                fontSize: 11.5,
                fontFamily: 'monospace',
                height: 1.38,
              ),
            ),
          ),
        ],
      ],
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
