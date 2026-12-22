import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../app/theme/app_breakpoints.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/utils/platform_utils.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../application/conversation_providers.dart';

/// 左侧会话导航侧边栏
///
/// 同时服务于桌面端常驻侧边栏与移动端侧滑抽屉，并自动适配两端交互差异：
/// - **桌面端**：列表项支持鼠标悬浮高亮及右侧悬浮操作按钮（置顶/重命名/删除）；顶部为 macOS 红绿灯留白；
/// - **移动端**：增大触控热区（`>= 44pt`），支持长按弹出 `CupertinoActionSheet` 配合轻触震动反馈。
class ConversationSidebar extends HookConsumerWidget {
  const ConversationSidebar({
    super.key,
    required this.onNewChat,
    required this.onSelectConversation,
    required this.onOpenSettings,
    this.searchFocusNode,
    this.isDesktopPane = false,
  });

  /// 新建空白对话回调
  final VoidCallback onNewChat;

  /// 选中某个会话后的回调（移动端通常在此顺便收起抽屉）
  final ValueChanged<String> onSelectConversation;

  /// 打开设置中心回调
  final VoidCallback onOpenSettings;

  /// 可选外部传入的搜索框焦点（用于桌面端 `Cmd/Ctrl + K` 快捷键聚焦）
  final FocusNode? searchFocusNode;

  /// 当前是否以桌面端常驻侧边栏形态渲染
  final bool isDesktopPane;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final searchQuery = ref.watch(conversationSearchQueryProvider);
    final conversationsAsync = ref.watch(conversationListProvider);
    final activeId = ref.watch(activeConversationIdProvider);
    final searchController = useTextEditingController(text: searchQuery);

    // 同步外部清空搜索词到输入控制器
    useEffect(() {
      if (searchController.text != searchQuery) {
        searchController.text = searchQuery;
      }
      return null;
    }, [searchQuery]);

    final showMacTopSpacing = isDesktopPane && PlatformUtils.isMacOS;

    return Container(
      color: tokens.sidebarBackground,
      child: Column(
        children: [
          // macOS 桌面端常驻侧边栏顶部预留红绿灯窗口按钮高度
          if (showMacTopSpacing)
            const SizedBox(height: AppBreakpoints.desktopTitleBarHeight - 8),
          // 品牌标识与新建对话主按钮
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '戈',
                    style: TextStyle(
                      color: tokens.accent,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.appName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  minimumSize: Size(
                    isDesktopPane ? 32 : 44,
                    isDesktopPane ? 32 : 44,
                  ),
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                  onPressed: onNewChat,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.plus,
                        size: 15,
                        color: tokens.onAccent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        l10n.newChat,
                        style: TextStyle(
                          color: tokens.onAccent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // 会话与消息全文搜索框
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: CupertinoSearchTextField(
              controller: searchController,
              focusNode: searchFocusNode,
              placeholder: l10n.searchConversations,
              backgroundColor: tokens.surfaceSecondary,
              style: TextStyle(color: tokens.textPrimary, fontSize: 13.5),
              placeholderStyle: TextStyle(
                color: tokens.textTertiary,
                fontSize: 13.5,
              ),
              itemColor: tokens.textTertiary,
              onChanged: (value) {
                ref
                    .read(conversationSearchQueryProvider.notifier)
                    .update(value);
              },
            ),
          ),
          // 会话列表主体
          Expanded(
            child: conversationsAsync.when(
              data: (conversations) {
                if (conversations.isEmpty) {
                  return _EmptyConversationHint(
                    isSearching: searchQuery.trim().isNotEmpty,
                  );
                }

                final pinned = conversations
                    .where((item) => item.isPinned)
                    .toList();
                final recent = conversations
                    .where((item) => !item.isPinned)
                    .toList();

                return CupertinoScrollbar(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    children: [
                      if (pinned.isNotEmpty) ...[
                        _SectionHeader(label: l10n.pinnedChats),
                        for (final item in pinned)
                          _ConversationTile(
                            conversation: item,
                            isSelected: item.id == activeId,
                            isDesktopPane: isDesktopPane,
                            onTap: () => onSelectConversation(item.id),
                          ),
                        const SizedBox(height: 8),
                      ],
                      if (recent.isNotEmpty) ...[
                        if (pinned.isNotEmpty)
                          _SectionHeader(label: l10n.recentChats),
                        for (final item in recent)
                          _ConversationTile(
                            conversation: item,
                            isSelected: item.id == activeId,
                            isDesktopPane: isDesktopPane,
                            onTap: () => onSelectConversation(item.id),
                          ),
                      ],
                    ],
                  ),
                );
              },
              loading: () => const Center(child: CupertinoActivityIndicator()),
              error: (error, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '$error',
                    style: TextStyle(color: tokens.danger, fontSize: 13),
                  ),
                ),
              ),
            ),
          ),
          // 底部设置入口
          Container(height: 0.6, color: tokens.border),
          Padding(
            padding: const EdgeInsets.all(8),
            child: _SidebarFooterButton(
              icon: CupertinoIcons.settings,
              label: l10n.settingsTitle,
              minHeight: isDesktopPane ? 38 : 46,
              onTap: onOpenSettings,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
      child: Text(
        label,
        style: TextStyle(
          color: tokens.textTertiary,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

class _EmptyConversationHint extends StatelessWidget {
  const _EmptyConversationHint({required this.isSearching});

  final bool isSearching;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isSearching
                  ? CupertinoIcons.search
                  : CupertinoIcons.chat_bubble_2,
              size: 28,
              color: tokens.textTertiary,
            ),
            const SizedBox(height: 10),
            Text(
              isSearching ? l10n.noSearchResults : l10n.noConversations,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (!isSearching) ...[
              const SizedBox(height: 4),
              Text(
                l10n.noConversationsHint,
                textAlign: TextAlign.center,
                style: TextStyle(color: tokens.textTertiary, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 单条会话列表项（桌面端悬浮按钮 + 移动端长按操作菜单）
class _ConversationTile extends HookConsumerWidget {
  const _ConversationTile({
    required this.conversation,
    required this.isSelected,
    required this.isDesktopPane,
    required this.onTap,
  });

  final ConversationEntity conversation;
  final bool isSelected;
  final bool isDesktopPane;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hovered = useState(false);
    final tokens = context.tokens;

    final backgroundColor = isSelected
        ? tokens.surfaceSelected
        : hovered.value
        ? tokens.surfaceHover
        : CupertinoColors.transparent;

    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: () {
          if (PlatformUtils.isMobile) {
            HapticFeedback.mediumImpact();
          }
          _showConversationActionSheet(context, ref);
        },
        onSecondaryTap: () => _showConversationActionSheet(context, ref),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          constraints: BoxConstraints(minHeight: isDesktopPane ? 36 : 46),
          margin: const EdgeInsets.symmetric(vertical: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            children: [
              Icon(
                conversation.isPinned
                    ? CupertinoIcons.pin_fill
                    : CupertinoIcons.chat_bubble_text,
                size: 14,
                color: isSelected
                    ? tokens.accent
                    : conversation.isPinned
                    ? tokens.accent.withValues(alpha: 0.8)
                    : tokens.textTertiary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  conversation.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected
                        ? tokens.textPrimary
                        : tokens.textSecondary,
                    fontSize: isDesktopPane ? 13.5 : 14.5,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              // 桌面端鼠标悬浮时显示轻量快捷操作按钮，减少静态列表视觉噪音
              if (isDesktopPane && hovered.value) ...[
                _TinyActionIcon(
                  icon: conversation.isPinned
                      ? CupertinoIcons.pin_slash
                      : CupertinoIcons.pin,
                  color: tokens.textSecondary,
                  onTap: () => ref
                      .read(conversationActionsProvider.notifier)
                      .togglePin(
                        conversation.id,
                        currentlyPinned: conversation.isPinned,
                      ),
                ),
                _TinyActionIcon(
                  icon: CupertinoIcons.ellipsis,
                  color: tokens.textSecondary,
                  onTap: () => _showConversationActionSheet(context, ref),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 弹出置顶 / 重命名 / 删除操作菜单
  void _showConversationActionSheet(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(
          conversation.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              ref
                  .read(conversationActionsProvider.notifier)
                  .togglePin(
                    conversation.id,
                    currentlyPinned: conversation.isPinned,
                  );
            },
            child: Text(conversation.isPinned ? l10n.unpin : l10n.pin),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              _showRenameDialog(context, ref);
            },
            child: Text(l10n.rename),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(sheetContext).pop();
              _showDeleteConfirm(context, ref);
            },
            child: Text(l10n.delete),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(sheetContext).pop(),
          child: Text(l10n.cancel),
        ),
      ),
    );
  }

  /// 弹出重命名对话框
  void _showRenameDialog(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final controller = TextEditingController(text: conversation.title);

    showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text(l10n.rename),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(
            controller: controller,
            autofocus: true,
            onSubmitted: (value) {
              if (value.trim().isNotEmpty) {
                ref
                    .read(conversationActionsProvider.notifier)
                    .rename(conversation.id, value);
              }
              Navigator.of(dialogContext).pop();
            },
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.cancel),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              final nextTitle = controller.text.trim();
              if (nextTitle.isNotEmpty) {
                ref
                    .read(conversationActionsProvider.notifier)
                    .rename(conversation.id, nextTitle);
              }
              Navigator.of(dialogContext).pop();
            },
            child: Text(l10n.save),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  /// 弹出删除二次确认对话框
  void _showDeleteConfirm(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text(l10n.deleteConfirmTitle),
        content: Text(l10n.deleteConfirmMessage),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(dialogContext).pop();
              ref
                  .read(conversationActionsProvider.notifier)
                  .delete(conversation.id);
            },
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
  }
}

class _TinyActionIcon extends StatelessWidget {
  const _TinyActionIcon({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      minimumSize: const Size(24, 24),
      onPressed: onTap,
      child: Icon(icon, size: 14, color: color),
    );
  }
}

class _SidebarFooterButton extends HookWidget {
  const _SidebarFooterButton({
    required this.icon,
    required this.label,
    required this.minHeight,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final double minHeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final tokens = context.tokens;

    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: minHeight),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: hovered.value
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: tokens.textSecondary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: tokens.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(
                CupertinoIcons.chevron_right,
                size: 14,
                color: tokens.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
