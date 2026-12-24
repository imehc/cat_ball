import 'dart:io';

import 'package:cat_ball/app/theme/app_breakpoints.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/chat/application/chat_controller.dart';
import 'package:cat_ball/features/chat/application/conversation_providers.dart';
import 'package:cat_ball/features/chat/domain/workspace.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:window_manager/window_manager.dart';

/// 在系统文件管理器中打开指定工作区目录（macOS Finder / Windows Explorer / Linux 文件管理器）
Future<void> revealFolderInFileManager(String directoryPath) async {
  final trimmed = directoryPath.trim();
  if (trimmed.isEmpty || !PlatformUtils.isDesktop) return;
  try {
    if (PlatformUtils.isMacOS) {
      await Process.run('open', [trimmed]);
    } else if (PlatformUtils.isWindows) {
      await Process.run('explorer', [trimmed.replaceAll('/', r'\')]);
    } else if (PlatformUtils.isLinux) {
      await Process.run('xdg-open', [trimmed]);
    }
  } catch (_) {}
}

/// 左侧会话与多级工作区树形导航侧边栏
///
/// - 工作区支持绑定桌面端本地文件夹，并可多级折叠/展开直接查看其下属会话；
/// - 会话右键/`...` 菜单采用多级级联「移至工作区 >」子菜单；
/// - 顶部保留 macOS 红绿灯安全区与折叠/新建图标。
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
    final expandedWorkspaces = useState<Set<String>>({});

    useEffect(() {
      if (searchController.text != searchQuery) {
        searchController.text = searchQuery;
      }
      return null;
    }, [searchQuery]);

    // 选中工作区或工作区内的会话时自动展开该工作区节点
    useEffect(() {
      String? targetWs = activeWorkspaceId;
      if (targetWs == null && activeId != null) {
        final list = conversationsAsync.value;
        if (list != null) {
          for (final c in list) {
            if (c.id == activeId &&
                c.folderName != null &&
                c.folderName!.isNotEmpty) {
              targetWs = c.folderName;
              break;
            }
          }
        }
      }
      if (targetWs != null && !expandedWorkspaces.value.contains(targetWs)) {
        expandedWorkspaces.value = {...expandedWorkspaces.value, targetWs};
      }
      return null;
    }, [activeWorkspaceId, activeId]);

    final isMacDesktop = isDesktopPane && PlatformUtils.isMacOS;
    final primaryModLabel = PlatformUtils.isApple ? '⌘' : 'Ctrl+';

    Future<void> handleCreateWorkspace() async {
      final created = await showWorkspaceEditorDialog(
        context: context,
        ref: ref,
      );
      if (created != null) {
        expandedWorkspaces.value = {...expandedWorkspaces.value, created.id};
        onSelectWorkspace(created.id);
      }
    }

    void toggleWorkspaceExpanded(String id) {
      final next = Set<String>.from(expandedWorkspaces.value);
      if (next.contains(id)) {
        next.remove(id);
      } else {
        next.add(id);
      }
      expandedWorkspaces.value = next;
    }

    return Container(
      color: tokens.sidebarBackground,
      child: Column(
        children: [
          // 桌面端顶部标题拖拽条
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
                      left: isMacDesktop
                          ? AppBreakpoints.macTrafficLightInset
                          : 10,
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
          else if (PlatformUtils.isMacOS || PlatformUtils.isWindows)
            // 桌面窄屏抽屉形态下同样预留顶栏拖拽区（macOS 红绿灯安全区 / Windows 无边框标题栏）
            SizedBox(
              height: AppBreakpoints.desktopTitleBarHeight,
              child: DragToMoveArea(
                child: const ColoredBox(color: CupertinoColors.transparent),
              ),
            )
          else
            const SizedBox(height: 8),

          // 顶部主操作：新建对话 + 搜索栏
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

          // 主滚区：多级可展开工作区树 + 未归属会话历史
          Expanded(
            child: conversationsAsync.when(
              data: (conversations) {
                final isSearching = searchQuery.trim().isNotEmpty;
                final workspaceIds = {for (final ws in workspaces) ws.id};
                final workspaceChatsMap = <String, List<ConversationEntity>>{};
                final ungroupedConversations = <ConversationEntity>[];

                for (final conv in conversations) {
                  final fid = conv.folderName;
                  if (fid != null && workspaceIds.contains(fid)) {
                    workspaceChatsMap.putIfAbsent(fid, () => []).add(conv);
                  } else {
                    ungroupedConversations.add(conv);
                  }
                }

                final pinned = ungroupedConversations
                    .where((c) => c.isPinned)
                    .toList();
                final unpinned = ungroupedConversations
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
                      // 多级工作区树板块（非搜索时展示）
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
                          for (final ws in workspaces) ...[
                            _WorkspaceTile(
                              workspace: ws,
                              chatCount: workspaceChatsMap[ws.id]?.length ?? 0,
                              isExpanded: expandedWorkspaces.value.contains(
                                ws.id,
                              ),
                              isSelected:
                                  activeWorkspaceId == ws.id &&
                                  activeId == null,
                              isDesktopPane: isDesktopPane,
                              onToggleExpand: () =>
                                  toggleWorkspaceExpanded(ws.id),
                              onTap: () {
                                if (!expandedWorkspaces.value.contains(ws.id)) {
                                  expandedWorkspaces.value = {
                                    ...expandedWorkspaces.value,
                                    ws.id,
                                  };
                                }
                                onSelectWorkspace(ws.id);
                              },
                              onNewChatInWorkspace: () {
                                expandedWorkspaces.value = {
                                  ...expandedWorkspaces.value,
                                  ws.id,
                                };
                                onSelectWorkspace(ws.id);
                              },
                            ),
                            if (expandedWorkspaces.value.contains(ws.id) &&
                                (workspaceChatsMap[ws.id]?.isNotEmpty ?? false))
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 14,
                                  bottom: 4,
                                ),
                                child: Container(
                                  decoration: BoxDecoration(
                                    border: Border(
                                      left: BorderSide(
                                        color: tokens.borderSubtle,
                                        width: 1,
                                      ),
                                    ),
                                  ),
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (final item
                                          in workspaceChatsMap[ws.id]!)
                                        _ConversationTile(
                                          conversation: item,
                                          workspaces: workspaces,
                                          isSelected: item.id == activeId,
                                          isDesktopPane: isDesktopPane,
                                          onTap: () =>
                                              onSelectConversation(item.id),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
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

          // 底部设置入口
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

/// 弹出新建/编辑工作区弹窗（桌面端支持直接选择本地文件夹作为工作区目录）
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
    final selectedDirs = useState<List<String>>(
      existing?.directoryPaths ?? const [],
    );

    Future<void> handleAddDirectory() async {
      final pickedUri = await FilePicker.pickDirectory(
        dialogTitle: l10n.workspaceFolderLabel,
        initialDirectory: selectedDirs.value.isNotEmpty
            ? selectedDirs.value.last
            : null,
      );
      if (pickedUri == null) return;
      final picked = pickedUri.scheme == 'file'
          ? pickedUri.toFilePath()
          : pickedUri.path;
      if (picked.trim().isEmpty) return;
      // 分组/工作区名称始终由用户自行输入，添加文件夹不覆盖名称
      selectedDirs.value = ChatWorkspace.normalizeDirectories([
        ...selectedDirs.value,
        picked.trim(),
      ]);
    }

    void handleRemoveDirectory(String dir) {
      selectedDirs.value = selectedDirs.value
          .where((item) => item != dir)
          .toList();
    }

    Future<void> handleSave() async {
      final name = nameCtrl.text.trim();
      if (name.isEmpty) return;
      final notifier = ref.read(workspacesProvider.notifier);
      ChatWorkspace result;
      if (isEditing) {
        result = existing!.copyWith(
          name: name,
          directoryPaths: selectedDirs.value,
          instructions: instrCtrl.text.trim(),
        );
        await notifier.update(result);
      } else {
        result = await notifier.create(
          name: name,
          directoryPaths: selectedDirs.value,
          instructions: instrCtrl.text.trim(),
        );
      }
      if (context.mounted) {
        Navigator.of(context).pop(result);
      }
    }

    return DesktopDialogShell(
      maxWidth: 480,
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

          // 分组 / 工作区名称（始终由用户自主输入）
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

          // 桌面端：可关联多个本地文件夹
          if (PlatformUtils.isDesktop) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.workspaceFolderLabel,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  minimumSize: const Size(26, 26),
                  color: tokens.surfaceSecondary,
                  borderRadius: BorderRadius.circular(6),
                  onPressed: handleAddDirectory,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.folder_badge_plus,
                        size: 13.5,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        l10n.addFolder,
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
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 168),
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: tokens.surfaceSecondary,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border: Border.all(color: tokens.borderSubtle, width: 0.8),
              ),
              child: selectedDirs.value.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 8,
                      ),
                      child: Text(
                        l10n.workspaceFolderHint,
                        style: TextStyle(
                          color: tokens.textTertiary,
                          fontSize: 12.5,
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < selectedDirs.value.length; i++)
                            Padding(
                              padding: EdgeInsets.only(
                                bottom: i == selectedDirs.value.length - 1
                                    ? 0
                                    : 4,
                              ),
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(8, 5, 4, 5),
                                decoration: BoxDecoration(
                                  color: tokens.surface,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: tokens.borderSubtle,
                                    width: 0.6,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      CupertinoIcons.folder_fill,
                                      size: 14.5,
                                      color: tokens.accent,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            ChatWorkspace.folderDisplayName(
                                              selectedDirs.value[i],
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: tokens.textPrimary,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              decoration: TextDecoration.none,
                                            ),
                                          ),
                                          Text(
                                            ChatWorkspace.formatDisplayDirectory(
                                              selectedDirs.value[i],
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: tokens.textTertiary,
                                              fontSize: 11,
                                              fontFamily: 'monospace',
                                              decoration: TextDecoration.none,
                                              fontWeight: FontWeight.w400,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    DesktopIconButton(
                                      icon: CupertinoIcons.xmark,
                                      size: 24,
                                      iconSize: 12,
                                      semanticLabel: l10n.clearFolder,
                                      onTap: () => handleRemoveDirectory(
                                        selectedDirs.value[i],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 12),
          ],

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
            semanticLabel: context.l10n.newWorkspace,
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
    required this.isExpanded,
    required this.isSelected,
    required this.isDesktopPane,
    required this.onToggleExpand,
    required this.onTap,
    required this.onNewChatInWorkspace,
  });

  final ChatWorkspace workspace;
  final int chatCount;
  final bool isExpanded;
  final bool isSelected;
  final bool isDesktopPane;
  final VoidCallback onToggleExpand;
  final VoidCallback onTap;
  final VoidCallback onNewChatInWorkspace;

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
              value: 'new_chat',
              label: l10n.workspaceNewChat,
              icon: CupertinoIcons.square_pencil,
            ),
            if (workspace.hasDirectory && PlatformUtils.isDesktop)
              if (workspace.directoryPaths.length == 1)
                DesktopMenuItem(
                  value: 'reveal:0',
                  label: l10n.revealInFileManager,
                  icon: CupertinoIcons.folder_open,
                )
              else
                DesktopMenuItem(
                  label: l10n.revealInFileManager,
                  icon: CupertinoIcons.folder_open,
                  children: [
                    for (var i = 0; i < workspace.directoryPaths.length; i++)
                      DesktopMenuItem(
                        value: 'reveal:$i',
                        label: ChatWorkspace.folderDisplayName(
                          workspace.directoryPaths[i],
                        ),
                        subtitle: ChatWorkspace.formatDisplayDirectory(
                          workspace.directoryPaths[i],
                        ),
                        icon: CupertinoIcons.folder,
                      ),
                  ],
                ),
            DesktopMenuItem(
              value: 'edit',
              label: l10n.editWorkspace,
              icon: CupertinoIcons.pencil,
              dividerBefore: true,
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
        if (action == 'new_chat') {
          onNewChatInWorkspace();
        } else if (action.startsWith('reveal:')) {
          final idx = int.tryParse(action.substring(7));
          if (idx != null && idx >= 0 && idx < workspace.directoryPaths.length) {
            await revealFolderInFileManager(workspace.directoryPaths[idx]);
          }
        } else if (action == 'edit') {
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

    return DesktopTooltip(
      message: workspace.hasDirectory
          ? workspace.displayDirectories.join(' · ')
          : null,
      child: MouseRegion(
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
            padding: const EdgeInsets.fromLTRB(4, 5, 8, 5),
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
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onToggleExpand,
                  child: SizedBox(
                    width: 20,
                    height: 22,
                    child: Icon(
                      isExpanded
                          ? CupertinoIcons.chevron_down
                          : CupertinoIcons.chevron_right,
                      size: 11,
                      color: chatCount > 0
                          ? tokens.textTertiary
                          : tokens.textTertiary.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                Icon(
                  isSelected || workspace.hasDirectory
                      ? CupertinoIcons.folder_fill
                      : CupertinoIcons.folder,
                  size: 14.5,
                  color: isSelected || workspace.hasDirectory
                      ? tokens.accent
                      : tokens.textSecondary,
                ),
                const SizedBox(width: 7),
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
                      fontWeight: isSelected
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
                if (isDesktopPane && hovered.value) ...[
                  DesktopIconButton(
                    icon: CupertinoIcons.plus,
                    size: 20,
                    iconSize: 12.5,
                    semanticLabel: l10n.workspaceNewChat,
                    onTap: onNewChatInWorkspace,
                  ),
                  DesktopIconButton(
                    key: moreBtnKey,
                    icon: CupertinoIcons.ellipsis,
                    size: 20,
                    iconSize: 13,
                    onTap: () => openMenu(anchorKey: moreBtnKey),
                  ),
                ] else if (chatCount > 0)
                  Text(
                    '$chatCount',
                    style: TextStyle(color: tokens.textTertiary, fontSize: 11.5),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final confirmed = await showAdaptiveConfirmDialog(
      context: context,
      title: l10n.deleteWorkspaceTitle,
      message: l10n.deleteWorkspaceMessage,
      confirmLabel: l10n.delete,
      isDestructive: true,
    );
    if (confirmed) {
      await ref.read(workspacesProvider.notifier).remove(workspace.id);
    }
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

/// 单条会话列表项（桌面端悬浮 `...` 与右键原生多级级联菜单 + 移动端长按 ActionSheet）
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
    final isGeneratingTitle = ref.watch(
      generatingTitleIdsProvider.select(
        (ids) => ids.contains(conversation.id),
      ),
    );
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
              if (isGeneratingTitle)
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: CupertinoActivityIndicator(radius: 6),
                )
              else if (isDesktopPane && hovered.value)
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

  /// 桌面端锚点多级级联悬浮菜单（「移至工作区 >」子菜单）
  Future<void> _showDesktopMenu(
    BuildContext context,
    WidgetRef ref, {
    Offset? position,
    GlobalKey? anchorKey,
  }) async {
    final l10n = context.l10n;
    final workspaceSubItems = <DesktopMenuItem<String>>[
      for (final ws in workspaces)
        DesktopMenuItem<String>(
          value: 'ws:${ws.id}',
          label: ws.name,
          icon: ws.hasDirectory
              ? CupertinoIcons.folder_fill
              : CupertinoIcons.folder,
          isSelected: conversation.folderName == ws.id,
        ),
      if (conversation.folderName != null &&
          conversation.folderName!.isNotEmpty)
        DesktopMenuItem<String>(
          value: 'ws:clear',
          label: l10n.removeFromWorkspace,
          icon: CupertinoIcons.folder_badge_minus,
          dividerBefore: true,
        ),
    ];

    final isGeneratingTitle = ref
        .read(generatingTitleIdsProvider)
        .contains(conversation.id);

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
      DesktopMenuItem(
        value: 'ai_title',
        label: isGeneratingTitle
            ? l10n.generatingTitle
            : l10n.regenerateTitle,
        icon: CupertinoIcons.sparkles,
        enabled: !isGeneratingTitle,
      ),
      if (workspaces.isNotEmpty)
        DesktopMenuItem<String>(
          label: l10n.moveToWorkspace,
          icon: CupertinoIcons.folder,
          dividerBefore: true,
          children: workspaceSubItems,
        ),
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
    } else if (picked == 'ai_title') {
      await _handleRegenerateTitle(context, ref);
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
            onPressed: () {
              Navigator.of(sheetContext).pop();
              _handleRegenerateTitle(context, ref);
            },
            child: Text(l10n.regenerateTitle),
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

  Future<void> _handleRegenerateTitle(
    BuildContext context,
    WidgetRef ref,
  ) async {
    if (ref
        .read(generatingTitleIdsProvider)
        .contains(conversation.id)) {
      return;
    }
    final l10n = context.l10n;
    try {
      final generated = await ref
          .read(chatControllerProvider.notifier)
          .regenerateConversationTitle(conversation.id);
      if (!context.mounted) return;
      if (generated != null && generated.isNotEmpty) {
        GomaoToast.show(
          context,
          '${l10n.titleGenerated}：$generated',
          icon: CupertinoIcons.sparkles,
        );
      } else {
        GomaoToast.show(context, l10n.titleGenerationFailed, isError: true);
      }
    } catch (err) {
      if (context.mounted) {
        GomaoToast.show(context, '$err', isError: true);
      }
    }
  }

  void _showRenameDialog(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final controller = TextEditingController(text: conversation.title);

    void submit(BuildContext dialogContext) {
      final nextTitle = controller.text.trim();
      if (nextTitle.isNotEmpty) {
        ref
            .read(conversationActionsProvider.notifier)
            .rename(conversation.id, nextTitle);
      }
      Navigator.of(dialogContext).pop();
    }

    if (!PlatformUtils.isDesktop && context.isCompactLayout) {
      showCupertinoDialog<void>(
        context: context,
        builder: (dialogContext) => CupertinoAlertDialog(
          title: Text(l10n.rename),
          content: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: CupertinoTextField(
              controller: controller,
              autofocus: true,
              onSubmitted: (_) => submit(dialogContext),
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.cancel),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => submit(dialogContext),
              child: Text(l10n.save),
            ),
          ],
        ),
      ).whenComplete(controller.dispose);
      return;
    }

    showCupertinoDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        final tokens = dialogContext.tokens;
        return DesktopDialogShell(
          maxWidth: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.rename,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 12),
              CupertinoTextField(
                controller: controller,
                autofocus: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                onSubmitted: (_) => submit(dialogContext),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    minimumSize: const Size(32, 32),
                    color: tokens.surfaceSecondary,
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: Text(
                      l10n.cancel,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    minimumSize: const Size(32, 32),
                    color: tokens.accent,
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    onPressed: () => submit(dialogContext),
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
          ),
        );
      },
    ).whenComplete(controller.dispose);
  }

  Future<void> _showDeleteConfirm(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final confirmed = await showAdaptiveConfirmDialog(
      context: context,
      title: l10n.deleteConfirmTitle,
      message: l10n.deleteConfirmMessage,
      confirmLabel: l10n.delete,
      isDestructive: true,
    );
    if (confirmed) {
      await ref
          .read(conversationActionsProvider.notifier)
          .delete(conversation.id);
    }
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
