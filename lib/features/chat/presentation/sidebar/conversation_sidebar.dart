import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../../../app/theme/app_breakpoints.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/utils/platform_utils.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../../shared/widgets/desktop_popup_menu.dart';
import '../../application/conversation_providers.dart';
import '../../domain/workspace.dart';

/// 左侧会话与工作区导航侧边栏（参考 ChatGPT 桌面端结构）
///
/// - 顶部去除冗余品牌文案，macOS 端保留红绿灯拖拽安全区并在右侧放置折叠/新建图标；
/// - 内置「工作区」分组与按时间归类的会话列表（置顶 / 今天 / 昨天 / 近 7 天 / 更早）；
/// - 桌面端全面采用原生锚点悬浮菜单（右键或点击 `...`），移动端保留长按 `CupertinoActionSheet`。
class ConversationSidebar extends HookConsumerWidget {
  const ConversationSidebar({
    super.key,
    required this.onNewChat,
    required this.onSelectConversation,
    required this.onSelectWorkspace,
    required this.onOpenSettings,
    this.onToggleSidebar,
    this.searchFocusNode,
    this.isDesktopPane = false,
  });

  /// 新建空白对话回调
  final VoidCallback onNewChat;

  /// 选中某个会话后的回调
  final ValueChanged<String> onSelectConversation;

  /// 选中某个工作区后的回调
  final ValueChanged<String> onSelectWorkspace;

  /// 打开设置中心回调
  final VoidCallback onOpenSettings;

  /// 折叠侧边栏回调（桌面端侧边栏顶栏使用）
  final VoidCallback? onToggleSidebar;

  /// 可选外部传入的搜索框焦点（用于 `Cmd/Ctrl + K` 聚焦）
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
    final workspaces = ref.watch(workspacesProvider);
    final activeWorkspaceId = ref.watch(activeWorkspaceIdProvider);
    final searchController = useTextEditingController(text: searchQuery);
    final listScrollController = useScrollController();

    useEffect(() {
      if (searchController.text != searchQuery) {
        searchController.text = searchQuery;
      }
      return null;
    }, [searchQuery]);

    final isMacDesktop = isDesktopPane && PlatformUtils.isMacOS;
    final primaryModLabel = PlatformUtils.isApple ? '⌘' : 'Ctrl+';

    Future<void> handleCreateWorkspace() async {
      final created = await showWorkspaceEditorDialog(context: context, ref: ref);
      if (created != null) {
        onSelectWorkspace(created.id);
      }
    }

    return Container(
      color: tokens.sidebarBackground,
      child: Column(
        children: [
          // 桌面端顶部标题拖拽条（macOS 左侧预留红绿灯，右侧放折叠与新建图标）
          if (isDesktopPane)
            SizedBox(
              height: AppBreakpoints.desktopTitleBarHeight,
              child: Stack(
                children: [
                  if (PlatformUtils.isMacOS || PlatformUtils.isWindows)
                    Positioned.fill(
                      child: DragToMoveArea(child: const SizedBox.expand()),
                    ),
                  Padding(
                    padding: EdgeInsets.only(
                      left: isMacDesktop ? AppBreakpoints.macTrafficLightInset : 10,
                      right: 8,
                    ),
                    child: Row(
                      children: [
                        const Spacer(),
                        if (onToggleSidebar != null)
                          DesktopIconButton(
                            icon: CupertinoIcons.sidebar_left,
                            iconSize: 16.5,
                            semanticLabel: l10n.toggleSidebar,
                            onTap: onToggleSidebar,
                          ),
                        const SizedBox(width: 2),
                        DesktopIconButton(
                          icon: CupertinoIcons.square_pencil,
                          iconSize: 16.5,
                          semanticLabel: l10n.newChat,
                          onTap: onNewChat,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else
            const SizedBox(height: 8),

          // 顶部主操作：新建对话（扁平桌面行）+ 搜索栏
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
            child: _SidebarActionRow(
              icon: CupertinoIcons.square_pencil,
              label: l10n.newChat,
              shortcutHint: isDesktopPane ? '${primaryModLabel}N' : null,
              minHeight: isDesktopPane ? 34 : 44,
              onTap: onNewChat,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: CupertinoSearchTextField(
              controller: searchController,
              focusNode: searchFocusNode,
              placeholder: l10n.searchConversations,
              backgroundColor: tokens.surfaceSecondary,
              style: TextStyle(color: tokens.textPrimary, fontSize: 13),
              placeholderStyle: TextStyle(
                color: tokens.textTertiary,
                fontSize: 13,
              ),
              itemColor: tokens.textTertiary,
              onChanged: (value) {
                ref
                    .read(conversationSearchQueryProvider.notifier)
                    .update(value);
              },
            ),
          ),

          // 主滚区：工作区 + 会话历史
          Expanded(
            child: conversationsAsync.when(
              data: (conversations) {
                final isSearching = searchQuery.trim().isNotEmpty;
                // 计算各工作区下会话数
                final workspaceCounts = <String, int>{};
                for (final conv in conversations) {
                  final fid = conv.folderName;
                  if (fid != null && fid.isNotEmpty) {
                    workspaceCounts[fid] = (workspaceCounts[fid] ?? 0) + 1;
                  }
                }

                // 过滤出不在搜索态时的全局会话与时间分组
                final pinned = conversations.where((c) => c.isPinned).toList();
                final unpinned = conversations
                    .where((c) => !c.isPinned)
                    .toList();
                final timeGroups = _groupByTime(context, unpinned);

                return CupertinoScrollbar(
                  controller: listScrollController,
                  child: ListView(
                    controller: listScrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    children: [
                      // 工作区板块（非搜索时展示）
                      if (!isSearching) ...[
                        _WorkspacesHeader(
                          label: l10n.workspacesTitle,
                          onAdd: handleCreateWorkspace,
                        ),
                        if (workspaces.isEmpty)
                          _SidebarActionRow(
                            icon: CupertinoIcons.folder_badge_plus,
                            label: l10n.newWorkspace,
                            minHeight: isDesktopPane ? 34 : 42,
                            muted: true,
                            onTap: handleCreateWorkspace,
                          )
                        else
                          for (final ws in workspaces)
                            _WorkspaceTile(
                              workspace: ws,
                              chatCount: workspaceCounts[ws.id] ?? 0,
                              isSelected:
                                  activeWorkspaceId == ws.id &&
                                  activeId == null,
                              isDesktopPane: isDesktopPane,
                              onTap: () => onSelectWorkspace(ws.id),
                            ),
                        const SizedBox(height: 10),
                      ],

                      if (conversations.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 32),
                          child: _EmptyConversationHint(
                            isSearching: isSearching,
                          ),
                        )
                      else if (isSearching) ...[
                        for (final item in conversations)
                          _ConversationTile(
                            conversation: item,
                            workspaces: workspaces,
                            isSelected: item.id == activeId,
                            isDesktopPane: isDesktopPane,
                            onTap: () => onSelectConversation(item.id),
                          ),
                      ] else ...[
                        if (pinned.isNotEmpty) ...[
                          _SectionHeader(label: l10n.pinnedChats),
                          for (final item in pinned)
                            _ConversationTile(
                              conversation: item,
                              workspaces: workspaces,
                              isSelected: item.id == activeId,
                              isDesktopPane: isDesktopPane,
                              onTap: () => onSelectConversation(item.id),
                            ),
                          const SizedBox(height: 6),
                        ],
                        for (final group in timeGroups) ...[
                          _SectionHeader(label: group.label),
                          for (final item in group.items)
                            _ConversationTile(
                              conversation: item,
                              workspaces: workspaces,
                              isSelected: item.id == activeId,
                              isDesktopPane: isDesktopPane,
                              onTap: () => onSelectConversation(item.id),
                            ),
                          const SizedBox(height: 6),
                        ],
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

          // 底部设置入口（桌面端展示快捷键提示而非移动端右箭头）
          Container(height: 0.6, color: tokens.borderSubtle),
          Padding(
            padding: const EdgeInsets.all(8),
            child: _SidebarActionRow(
              icon: CupertinoIcons.settings,
              label: l10n.settingsTitle,
              shortcutHint: isDesktopPane ? '$primaryModLabel,' : null,
              minHeight: isDesktopPane ? 36 : 44,
              onTap: onOpenSettings,
            ),
          ),
        ],
      ),
    );
  }

  List<({String label, List<ConversationEntity> items})> _groupByTime(
    BuildContext context,
    List<ConversationEntity> items,
  ) {
    if (items.isEmpty) return const [];
    final l10n = context.l10n;
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final yesterdayStart = todayStart.subtract(const Duration(days: 1));
    final weekStart = todayStart.subtract(const Duration(days: 7));

    final today = <ConversationEntity>[];
    final yesterday = <ConversationEntity>[];
    final last7Days = <ConversationEntity>[];
    final earlier = <ConversationEntity>[];

    for (final c in items) {
      final dt = c.updatedAt;
      if (!dt.isBefore(todayStart)) {
        today.add(c);
      } else if (!dt.isBefore(yesterdayStart)) {
        yesterday.add(c);
      } else if (!dt.isBefore(weekStart)) {
        last7Days.add(c);
      } else {
        earlier.add(c);
      }
    }

    return [
      if (today.isNotEmpty) (label: l10n.groupToday, items: today),
      if (yesterday.isNotEmpty) (label: l10n.groupYesterday, items: yesterday),
      if (last7Days.isNotEmpty) (label: l10n.groupLast7Days, items: last7Days),
      if (earlier.isNotEmpty) (label: l10n.groupEarlier, items: earlier),
    ];
  }
}

/// 弹出新建/编辑工作区弹窗
Future<ChatWorkspace?> showWorkspaceEditorDialog({
  required BuildContext context,
  required WidgetRef ref,
  ChatWorkspace? existing,
}) {
  return showCupertinoDialog<ChatWorkspace>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _WorkspaceEditorDialog(existing: existing),
  );
}

class _WorkspaceEditorDialog extends HookConsumerWidget {
  const _WorkspaceEditorDialog({this.existing});

  final ChatWorkspace? existing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final isEditing = existing != null;
    final nameCtrl = useTextEditingController(text: existing?.name ?? '');
    final instrCtrl = useTextEditingController(
      text: existing?.instructions ?? '',
    );

    Future<void> handleSave() async {
      final name = nameCtrl.text.trim();
      if (name.isEmpty) return;
      final notifier = ref.read(workspacesProvider.notifier);
      ChatWorkspace result;
      if (isEditing) {
        result = existing!.copyWith(
          name: name,
          instructions: instrCtrl.text.trim(),
        );
        await notifier.update(result);
      } else {
        result = await notifier.create(
          name: name,
          instructions: instrCtrl.text.trim(),
        );
      }
      if (context.mounted) {
        Navigator.of(context).pop(result);
      }
    }

    return DesktopDialogShell(
      maxWidth: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isEditing ? l10n.editWorkspace : l10n.newWorkspace,
            style: TextStyle(
              color: tokens.textPrimary,
              fontSize: 16.5,
              fontWeight: FontWeight.w700,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            l10n.workspaceNameLabel,
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 6),
          CupertinoTextField(
            controller: nameCtrl,
            autofocus: true,
            placeholder: l10n.workspaceNameHint,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            onSubmitted: (_) => handleSave(),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.workspaceInstructionsLabel,
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 6),
          CupertinoTextField(
            controller: instrCtrl,
            placeholder: l10n.workspaceInstructionsHint,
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
    );
  }
}

class _WorkspacesHeader extends StatelessWidget {
  const _WorkspacesHeader({required this.label, required this.onAdd});

  final String label;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: tokens.textTertiary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
              ),
            ),
          ),
          DesktopIconButton(
            icon: CupertinoIcons.plus,
            size: 24,
            iconSize: 13.5,
            onTap: onAdd,
          ),
        ],
      ),
    );
  }
}

class _WorkspaceTile extends HookConsumerWidget {
  const _WorkspaceTile({
    required this.workspace,
    required this.chatCount,
    required this.isSelected,
    required this.isDesktopPane,
    required this.onTap,
  });

  final ChatWorkspace workspace;
  final int chatCount;
  final bool isSelected;
  final bool isDesktopPane;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hovered = useState(false);
    final moreBtnKey = useMemoized(GlobalKey.new);
    final tokens = context.tokens;
    final l10n = context.l10n;

    Future<void> openMenu({Offset? position, GlobalKey? anchorKey}) async {
      if (isDesktopPane || PlatformUtils.isDesktop) {
        final action = await showDesktopPopupMenu<String>(
          context: context,
          globalPosition: position,
          anchorKey: anchorKey,
          items: [
            DesktopMenuItem(
              value: 'edit',
              label: l10n.editWorkspace,
              icon: CupertinoIcons.pencil,
            ),
            DesktopMenuItem(
              value: 'delete',
              label: l10n.delete,
              icon: CupertinoIcons.trash,
              isDestructive: true,
              dividerBefore: true,
            ),
          ],
        );
        if (!context.mounted || action == null) return;
        if (action == 'edit') {
          await showWorkspaceEditorDialog(
            context: context,
            ref: ref,
            existing: workspace,
          );
        } else if (action == 'delete') {
          await _confirmDelete(context, ref);
        }
        return;
      }

      await showCupertinoModalPopup<void>(
        context: context,
        builder: (sheetCtx) => CupertinoActionSheet(
          title: Text(workspace.name),
          actions: [
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                showWorkspaceEditorDialog(
                  context: context,
                  ref: ref,
                  existing: workspace,
                );
              },
              child: Text(l10n.editWorkspace),
            ),
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                _confirmDelete(context, ref);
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
      cursor: SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: PlatformUtils.isMobile
            ? () {
                HapticFeedback.mediumImpact();
                openMenu();
              }
            : null,
        onSecondaryTapDown: (details) =>
            openMenu(position: details.globalPosition),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          constraints: BoxConstraints(minHeight: isDesktopPane ? 34 : 42),
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: isSelected
                ? tokens.surfaceSelected
                : hovered.value
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            children: [
              Icon(
                isSelected ? CupertinoIcons.folder_fill : CupertinoIcons.folder,
                size: 14.5,
                color: isSelected ? tokens.accent : tokens.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  workspace.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected
                        ? tokens.textPrimary
                        : tokens.textSecondary,
                    fontSize: isDesktopPane ? 13 : 14,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (isDesktopPane && hovered.value)
                DesktopIconButton(
                  key: moreBtnKey,
                  icon: CupertinoIcons.ellipsis,
                  size: 22,
                  iconSize: 13.5,
                  onTap: () => openMenu(anchorKey: moreBtnKey),
                )
              else if (chatCount > 0)
                Text(
                  '$chatCount',
                  style: TextStyle(color: tokens.textTertiary, fontSize: 11.5),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return showCupertinoDialog<void>(
      context: context,
      builder: (dialogCtx) => CupertinoAlertDialog(
        title: Text(l10n.deleteWorkspaceTitle),
        content: Text(l10n.deleteWorkspaceMessage),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: Text(l10n.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              ref.read(workspacesProvider.notifier).remove(workspace.id);
            },
            child: Text(l10n.delete),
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
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 3),
      child: Text(
        label,
        style: TextStyle(
          color: tokens.textTertiary,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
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
        child: Text(
          isSearching ? l10n.noSearchResults : l10n.noConversations,
          textAlign: TextAlign.center,
          style: TextStyle(color: tokens.textTertiary, fontSize: 13),
        ),
      ),
    );
  }
}

/// 单条会话列表项（桌面端悬浮 `...` 与右键原生悬浮菜单 + 移动端长按 ActionSheet）
class _ConversationTile extends HookConsumerWidget {
  const _ConversationTile({
    required this.conversation,
    required this.workspaces,
    required this.isSelected,
    required this.isDesktopPane,
    required this.onTap,
  });

  final ConversationEntity conversation;
  final List<ChatWorkspace> workspaces;
  final bool isSelected;
  final bool isDesktopPane;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hovered = useState(false);
    final moreBtnKey = useMemoized(GlobalKey.new);
    final tokens = context.tokens;

    final backgroundColor = isSelected
        ? tokens.surfaceSelected
        : hovered.value
        ? tokens.surfaceHover
        : CupertinoColors.transparent;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: PlatformUtils.isMobile
            ? () {
                HapticFeedback.mediumImpact();
                _showMobileActionSheet(context, ref);
              }
            : null,
        onSecondaryTapDown: (details) {
          if (isDesktopPane || PlatformUtils.isDesktop) {
            _showDesktopMenu(
              context,
              ref,
              position: details.globalPosition,
            );
          } else {
            _showMobileActionSheet(context, ref);
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          constraints: BoxConstraints(minHeight: isDesktopPane ? 34 : 44),
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            children: [
              if (conversation.isPinned) ...[
                Icon(
                  CupertinoIcons.pin_fill,
                  size: 12.5,
                  color: tokens.accent.withValues(alpha: 0.85),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  conversation.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected
                        ? tokens.textPrimary
                        : tokens.textSecondary,
                    fontSize: isDesktopPane ? 13 : 14,
                    fontWeight: isSelected ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
              ),
              if (isDesktopPane && hovered.value)
                DesktopIconButton(
                  key: moreBtnKey,
                  icon: CupertinoIcons.ellipsis,
                  size: 22,
                  iconSize: 13.5,
                  onTap: () =>
                      _showDesktopMenu(context, ref, anchorKey: moreBtnKey),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 桌面端锚点悬浮菜单
  Future<void> _showDesktopMenu(
    BuildContext context,
    WidgetRef ref, {
    Offset? position,
    GlobalKey? anchorKey,
  }) async {
    final l10n = context.l10n;
    final items = <DesktopMenuItem<String>>[
      DesktopMenuItem(
        value: 'pin',
        label: conversation.isPinned ? l10n.unpin : l10n.pin,
        icon: conversation.isPinned
            ? CupertinoIcons.pin_slash
            : CupertinoIcons.pin,
      ),
      DesktopMenuItem(
        value: 'rename',
        label: l10n.rename,
        icon: CupertinoIcons.pencil,
      ),
      if (workspaces.isNotEmpty) ...[
        for (var i = 0; i < workspaces.length; i++)
          DesktopMenuItem(
            value: 'ws:${workspaces[i].id}',
            label: workspaces[i].name,
            icon: CupertinoIcons.folder,
            isSelected: conversation.folderName == workspaces[i].id,
            dividerBefore: i == 0,
          ),
        if (conversation.folderName != null &&
            conversation.folderName!.isNotEmpty)
          DesktopMenuItem(
            value: 'ws:clear',
            label: l10n.removeFromWorkspace,
            icon: CupertinoIcons.folder_badge_minus,
          ),
      ],
      DesktopMenuItem(
        value: 'delete',
        label: l10n.delete,
        icon: CupertinoIcons.trash,
        isDestructive: true,
        dividerBefore: true,
      ),
    ];

    final picked = await showDesktopPopupMenu<String>(
      context: context,
      globalPosition: position,
      anchorKey: anchorKey,
      items: items,
    );
    if (!context.mounted || picked == null) return;

    if (picked == 'pin') {
      await ref
          .read(conversationActionsProvider.notifier)
          .togglePin(conversation.id, currentlyPinned: conversation.isPinned);
    } else if (picked == 'rename') {
      _showRenameDialog(context, ref);
    } else if (picked == 'delete') {
      _showDeleteConfirm(context, ref);
    } else if (picked == 'ws:clear') {
      await ref
          .read(conversationActionsProvider.notifier)
          .moveToWorkspace(conversation.id, null);
    } else if (picked.startsWith('ws:')) {
      final wsId = picked.substring(3);
      await ref
          .read(conversationActionsProvider.notifier)
          .moveToWorkspace(conversation.id, wsId);
    }
  }

  /// 移动端底部操作菜单
  void _showMobileActionSheet(BuildContext context, WidgetRef ref) {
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

class _SidebarActionRow extends HookWidget {
  const _SidebarActionRow({
    required this.icon,
    required this.label,
    required this.minHeight,
    required this.onTap,
    this.shortcutHint,
    this.muted = false,
  });

  final IconData icon;
  final String label;
  final double minHeight;
  final VoidCallback onTap;
  final String? shortcutHint;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final tokens = context.tokens;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          constraints: BoxConstraints(minHeight: minHeight),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: hovered.value
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: muted ? tokens.textTertiary : tokens.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: muted ? tokens.textSecondary : tokens.textPrimary,
                    fontSize: 13.5,
                    fontWeight: muted ? FontWeight.w400 : FontWeight.w500,
                  ),
                ),
              ),
              if (shortcutHint != null)
                Text(
                  shortcutHint!,
                  style: TextStyle(color: tokens.textTertiary, fontSize: 11.5),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
