import 'package:collection/collection.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../app/theme/app_breakpoints.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/database/app_database.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/desktop_popup_menu.dart';
import '../../../shared/widgets/desktop_title_bar.dart';
import '../../../shared/widgets/gomao_toast.dart';
import '../../assistants/application/assistant_service.dart';
import '../../providers/application/provider_service.dart';
import '../../settings/domain/app_settings.dart';
import '../../settings/presentation/settings_page.dart';
import '../application/chat_controller.dart';
import '../application/conversation_providers.dart';
import '../application/voice_and_export_service.dart';
import '../domain/conversation_branch.dart';
import '../domain/conversation_parameters.dart';
import '../domain/workspace.dart';
import 'composer/chat_composer.dart';
import 'composer/conversation_settings_dialog.dart';
import 'composer/model_picker_sheet.dart';
import 'messages/message_list_view.dart';
import 'sidebar/conversation_sidebar.dart';

/// 主对话工作区页面（参考 ChatGPT 桌面端体验，支持多工作区与全窗口文件拖拽）
class ChatWorkspacePage extends HookConsumerWidget {
  const ChatWorkspacePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final activeConversation = ref.watch(activeConversationProvider).value;
    final enabledModels = ref.watch(enabledModelsProvider).value ?? const [];
    final draft = ref.watch(chatDraftProvider);
    final streamingMap = ref.watch(chatControllerProvider);
    final workspaces = ref.watch(workspacesProvider);
    final activeWorkspaceId = ref.watch(activeWorkspaceIdProvider);

    final drawerOpen = useState(false);
    final isSettingsDialogOpen = useState(false);
    final searchFocusNode = useFocusNode();
    final isExpanded = context.isExpandedLayout;
    final tokens = context.tokens;

    useEffect(() {
      if (isExpanded && drawerOpen.value) {
        drawerOpen.value = false;
      }
      return null;
    }, [isExpanded]);

    // 注册工具权限审批处理器（当会话权限模式为「请求批准」或「帮我批准」时弹出原生确认框）
    useEffect(() {
      Future<bool> approveTool({
        required String toolName,
        required String argumentsJson,
      }) async {
        if (!context.mounted) return false;
        final l10n = context.l10n;
        final result = await showCupertinoDialog<bool>(
          context: context,
          builder: (dialogCtx) => CupertinoAlertDialog(
            title: Text(l10n.toolApprovalTitle),
            content: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '${l10n.toolApprovalMessage(toolName)}\n\n$argumentsJson',
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.of(dialogCtx).pop(false),
                child: Text(l10n.toolApprovalDeny),
              ),
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () => Navigator.of(dialogCtx).pop(true),
                child: Text(l10n.toolApprovalAllow),
              ),
            ],
          ),
        );
        return result ?? false;
      }

      final approvalNotifier = ref.read(toolApprovalHandlerProvider.notifier);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          approvalNotifier.setHandler(approveTool);
        }
      });
      return () {
        approvalNotifier.setHandler(null);
      };
    }, const []);

    final activeModel = _resolveCurrentModel(
      enabledModels: enabledModels,
      conversationModelId: activeConversation?.modelConfigId,
      draftModelId: draft.modelConfigId,
    );

    final activeWorkspace = activeWorkspaceId == null
        ? null
        : workspaces.firstWhereOrNull((w) => w.id == activeWorkspaceId);

    final conversationWorkspace =
        activeConversation?.folderName == null ||
            activeConversation!.folderName!.isEmpty
        ? null
        : workspaces.firstWhereOrNull(
            (w) => w.id == activeConversation.folderName,
          );

    final activeConvId = activeConversation?.id;
    final streamingMessage = activeConvId == null
        ? null
        : streamingMap[activeConvId];

    void handleNewChat() {
      ref.read(activeWorkspaceIdProvider.notifier).select(null);
      ref.read(activeConversationIdProvider.notifier).select(null);
      ref.read(chatDraftProvider.notifier).resetForNewChat();
      if (!isExpanded) {
        drawerOpen.value = false;
      }
    }

    void handleSelectConversation(String id) {
      ref.read(activeConversationIdProvider.notifier).select(id);
      if (!isExpanded) {
        drawerOpen.value = false;
      }
    }

    void handleSelectWorkspace(String workspaceId) {
      ref.read(activeWorkspaceIdProvider.notifier).select(workspaceId);
      ref.read(activeConversationIdProvider.notifier).select(null);
      ref.read(chatDraftProvider.notifier).resetForNewChat();
      if (!isExpanded) {
        drawerOpen.value = false;
      }
    }

    Future<void> handleOpenSettings([
      SettingsSection section = SettingsSection.general,
    ]) async {
      if (!isExpanded) {
        drawerOpen.value = false;
      }
      // 桌面/宽屏直接以居中模态窗打开设置（无移动端返回按钮）
      if (MediaQuery.sizeOf(context).width >= 820) {
        if (isSettingsDialogOpen.value) return;
        isSettingsDialogOpen.value = true;
        try {
          await showDesktopSettingsDialog(context, initialSection: section);
        } finally {
          if (context.mounted) {
            isSettingsDialogOpen.value = false;
          }
        }
        return;
      }
      context.push('/settings?section=${section.name}');
    }

    void handleToggleSidebar() {
      if (isExpanded) {
        ref.read(appSettingsProvider.notifier).toggleSidebarCollapsed();
      } else {
        drawerOpen.value = !drawerOpen.value;
      }
    }

    void handleFocusSearch() {
      if (isExpanded && settings.sidebarCollapsed) {
        ref.read(appSettingsProvider.notifier).toggleSidebarCollapsed();
      } else if (!isExpanded) {
        drawerOpen.value = true;
      }
      searchFocusNode.requestFocus();
    }

    Future<void> handlePickModel() async {
      final picked = await showModelPickerSheet(
        context: context,
        ref: ref,
        currentModelConfigId: activeModel?.id,
        onOpenProviderSettings: () =>
            handleOpenSettings(SettingsSection.providers),
      );
      if (picked != null) {
        await ref.read(chatControllerProvider.notifier).selectModel(picked.id);
      }
    }

    final sidebar = ConversationSidebar(
      onNewChat: handleNewChat,
      onSelectConversation: handleSelectConversation,
      onSelectWorkspace: handleSelectWorkspace,
      onOpenSettings: () => handleOpenSettings(),
      onToggleSidebar: handleToggleSidebar,
      searchFocusNode: searchFocusNode,
      isDesktopPane: isExpanded,
    );

    return CupertinoPageScaffold(
      backgroundColor: tokens.canvas,
      child: AppShell(
        sidebar: sidebar,
        sidebarWidth: settings.sidebarWidth,
        sidebarCollapsed: settings.sidebarCollapsed,
        drawerOpen: drawerOpen.value,
        onDrawerChanged: (open) => drawerOpen.value = open,
        onSidebarWidthChanged: (width) {
          ref.read(appSettingsProvider.notifier).setSidebarWidth(width);
        },
        onToggleSidebar: handleToggleSidebar,
        onNewChat: handleNewChat,
        onOpenSettings: () => handleOpenSettings(),
        onFocusSearch: handleFocusSearch,
        body: _WorkspaceMainArea(
          activeConversation: activeConversation,
          activeWorkspace: activeWorkspace,
          conversationWorkspace: conversationWorkspace,
          activeModel: activeModel,
          streamingMessage: streamingMessage,
          sidebarCollapsed: settings.sidebarCollapsed,
          isExpanded: isExpanded,
          enableFileDrop: !isSettingsDialogOpen.value,
          onToggleSidebar: handleToggleSidebar,
          onNewChat: handleNewChat,
          onPickModel: handlePickModel,
          onSelectConversation: handleSelectConversation,
          onSelectWorkspace: handleSelectWorkspace,
          onOpenProviderSettings: () =>
              handleOpenSettings(SettingsSection.providers),
          onOpenMcpSettings: () => handleOpenSettings(SettingsSection.tools),
        ),
      ),
    );
  }

  ModelConfigEntity? _resolveCurrentModel({
    required List<ModelConfigEntity> enabledModels,
    String? conversationModelId,
    String? draftModelId,
  }) {
    if (enabledModels.isEmpty) return null;
    if (conversationModelId != null) {
      final hit = enabledModels.firstWhereOrNull(
        (m) => m.id == conversationModelId,
      );
      if (hit != null) return hit;
    }
    if (draftModelId != null) {
      final hit = enabledModels.firstWhereOrNull((m) => m.id == draftModelId);
      if (hit != null) return hit;
    }
    return enabledModels.firstWhereOrNull((m) => m.isDefault) ??
        enabledModels.first;
  }
}

/// 工作区右侧主内容区（支持对话流、工作区主页、居中新对话三种形态）
class _WorkspaceMainArea extends HookConsumerWidget {
  const _WorkspaceMainArea({
    required this.activeConversation,
    required this.activeWorkspace,
    required this.conversationWorkspace,
    required this.activeModel,
    required this.streamingMessage,
    required this.sidebarCollapsed,
    required this.isExpanded,
    required this.enableFileDrop,
    required this.onToggleSidebar,
    required this.onNewChat,
    required this.onPickModel,
    required this.onSelectConversation,
    required this.onSelectWorkspace,
    required this.onOpenProviderSettings,
    required this.onOpenMcpSettings,
  });

  final ConversationEntity? activeConversation;
  final ChatWorkspace? activeWorkspace;
  final ChatWorkspace? conversationWorkspace;
  final ModelConfigEntity? activeModel;
  final StreamingMessageState? streamingMessage;
  final bool sidebarCollapsed;
  final bool isExpanded;
  final bool enableFileDrop;
  final VoidCallback onToggleSidebar;
  final VoidCallback onNewChat;
  final VoidCallback onPickModel;
  final ValueChanged<String> onSelectConversation;
  final ValueChanged<String> onSelectWorkspace;
  final VoidCallback onOpenProviderSettings;
  final VoidCallback onOpenMcpSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final convId = activeConversation?.id;
    final messages = convId == null
        ? const <MessageEntity>[]
        : (ref.watch(conversationMessagesProvider(convId)).value ??
              const <MessageEntity>[]);

    Future<void> handleExportMarkdown() async {
      final conv = activeConversation;
      if (conv == null) return;
      final exported = await ref
          .read(conversationExportServiceProvider)
          .exportMarkdownFile(conv);
      if (exported && context.mounted) {
        GomaoToast.show(
          context,
          l10n.exportSuccess,
          icon: CupertinoIcons.checkmark_alt,
        );
      }
    }

    final showChatList =
        convId != null && (messages.isNotEmpty || streamingMessage != null);
    final activeBranchState = activeConversation != null
        ? ConversationParameters.fromJsonString(
            activeConversation!.parametersJson,
          ).branchState
        : const ConversationBranchState();

    final composer = ConstrainedBox(
      constraints: const BoxConstraints(
        maxWidth: AppBreakpoints.maxReadingWidth,
      ),
      child: ChatComposer(
        activeConversation: activeConversation,
        activeModel: activeModel,
        isStreaming: streamingMessage != null,
        enableFileDrop: enableFileDrop,
        onPickModel: onPickModel,
        onOpenProviderSettings: onOpenProviderSettings,
        onOpenMcpSettings: onOpenMcpSettings,
      ),
    );

    return Container(
      color: tokens.canvas,
      child: Column(
        children: [
          // 顶栏：桌面端参考 ChatGPT（左侧模型下拉 + 折叠时显示侧边栏/新建图标），移动端原生导航栏
          if (isExpanded)
            DesktopTitleBar(
              reserveMacTrafficLightSpace: sidebarCollapsed,
              showBottomBorder: showChatList,
              leading: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (sidebarCollapsed) ...[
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
                    const SizedBox(width: 6),
                  ],
                  _ModelSelectorButton(
                    label: activeModel?.displayName ?? l10n.noModelSelected,
                    hasModel: activeModel != null,
                    onTap: onPickModel,
                  ),
                  if (showChatList && conversationWorkspace != null) ...[
                    const SizedBox(width: 8),
                    _WorkspaceBreadcrumbChip(
                      workspace: conversationWorkspace!,
                      onTap: () => onSelectWorkspace(conversationWorkspace!.id),
                    ),
                  ],
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showChatList)
                    DesktopIconButton(
                      icon: CupertinoIcons.share,
                      iconSize: 16,
                      semanticLabel: l10n.exportMarkdown,
                      onTap: handleExportMarkdown,
                    ),
                  DesktopIconButton(
                    icon: CupertinoIcons.slider_horizontal_3,
                    iconSize: 16.5,
                    semanticLabel: l10n.sessionSettingsTitle,
                    onTap: () {
                      showConversationSettingsDialog(
                        context: context,
                        conversation: activeConversation,
                        activeModel: activeModel,
                      );
                    },
                  ),
                ],
              ),
            )
          else
            CupertinoNavigationBar(
              backgroundColor: tokens.barBackground,
              border: Border(
                bottom: BorderSide(color: tokens.borderSubtle, width: 0.6),
              ),
              leading: CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                onPressed: onToggleSidebar,
                child: Icon(
                  CupertinoIcons.sidebar_left,
                  size: 21,
                  color: tokens.textPrimary,
                ),
              ),
              middle: _ModelSelectorButton(
                label: activeModel?.displayName ?? l10n.noModelSelected,
                hasModel: activeModel != null,
                onTap: onPickModel,
              ),
              trailing: CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                onPressed: onNewChat,
                child: Icon(
                  CupertinoIcons.square_pencil,
                  size: 20,
                  color: tokens.textPrimary,
                ),
              ),
            ),

          // 主内容区
          if (showChatList) ...[
            Expanded(
              child: MessageListView(
                conversationId: convId,
                messages: messages,
                branchState: activeBranchState,
                streamingMessage: streamingMessage,
              ),
            ),
            SafeArea(top: false, child: Center(child: composer)),
          ] else if (activeWorkspace != null) ...[
            Expanded(
              child: _WorkspaceOverviewBody(
                workspace: activeWorkspace!,
                composer: composer,
                onSelectConversation: onSelectConversation,
              ),
            ),
          ] else ...[
            // ChatGPT 风格：新对话状态下居中展示简洁标题 + 输入框 + 轻量快捷助手芯片
            Expanded(
              child: _CenteredNewChatBody(
                hasModel: activeModel != null,
                composer: composer,
                onOpenProviderSettings: onOpenProviderSettings,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 顶栏左侧简洁模型选择下拉按钮（参考 ChatGPT 桌面端无重边框风格）
class _ModelSelectorButton extends HookWidget {
  const _ModelSelectorButton({
    required this.label,
    required this.hasModel,
    required this.onTap,
  });

  final String label;
  final bool hasModel;
  final VoidCallback onTap;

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
          constraints: const BoxConstraints(maxWidth: 260),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: hovered.value
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: hasModel ? tokens.textPrimary : tokens.textSecondary,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Icon(
                CupertinoIcons.chevron_down,
                size: 12.5,
                color: tokens.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceBreadcrumbChip extends HookWidget {
  const _WorkspaceBreadcrumbChip({
    required this.workspace,
    required this.onTap,
  });

  final ChatWorkspace workspace;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final tokens = context.tokens;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: hovered.value ? tokens.surfaceHover : tokens.surfaceSecondary,
            borderRadius: BorderRadius.circular(AppTokens.radiusPill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.folder,
                size: 12.5,
                color: tokens.textSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                workspace.name,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// ChatGPT 风格居中新对话主界面（无多余品牌标语，聚焦输入）
class _CenteredNewChatBody extends ConsumerWidget {
  const _CenteredNewChatBody({
    required this.hasModel,
    required this.composer,
    required this.onOpenProviderSettings,
  });

  final bool hasModel;
  final Widget composer;
  final VoidCallback onOpenProviderSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final assistants = ref.watch(assistantListProvider).value ?? const [];
    final selectedAssistantId = ref.watch(chatDraftProvider).assistantId;

    return SafeArea(
      top: false,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  hasModel ? l10n.welcomeTitle : l10n.welcomeNoModelTitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: tokens.textPrimary,
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              if (!hasModel) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.welcomeNoModelSubtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: tokens.textSecondary, fontSize: 14),
                ),
                const SizedBox(height: 18),
                CupertinoButton(
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  onPressed: onOpenProviderSettings,
                  child: Text(
                    l10n.configureProviders,
                    style: TextStyle(
                      color: tokens.onAccent,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ] else ...[
                const SizedBox(height: 22),
                composer,
                if (assistants.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppBreakpoints.maxReadingWidth,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          for (final assistant in assistants.take(4))
                            _QuickAssistantChip(
                              name: assistant.name,
                              selected: selectedAssistantId == assistant.id,
                              onTap: () {
                                ref
                                    .read(chatDraftProvider.notifier)
                                    .applyAssistant(assistant);
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 工作区专属主页（参考 ChatGPT Projects：顶部工作区名与指令 + 居中输入框 + 工作区内会话列表）
class _WorkspaceOverviewBody extends HookConsumerWidget {
  const _WorkspaceOverviewBody({
    required this.workspace,
    required this.composer,
    required this.onSelectConversation,
  });

  final ChatWorkspace workspace;
  final Widget composer;
  final ValueChanged<String> onSelectConversation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scrollController = useScrollController();
    final tokens = context.tokens;
    final l10n = context.l10n;
    final allConversations =
        ref.watch(conversationListProvider).value ?? const [];
    final workspaceChats = allConversations
        .where((c) => c.folderName == workspace.id)
        .toList();

    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppBreakpoints.maxReadingWidth,
          ),
          child: CupertinoScrollbar(
            controller: scrollController,
            child: ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(0, 36, 0, 28),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.folder_fill,
                        size: 24,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          workspace.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: CupertinoButton(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          minimumSize: const Size(30, 30),
                          color: tokens.surfaceSecondary,
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusSm,
                          ),
                          onPressed: () {
                            showWorkspaceEditorDialog(
                              context: context,
                              ref: ref,
                              existing: workspace,
                            );
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                CupertinoIcons.pencil,
                                size: 13.5,
                                color: tokens.textSecondary,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                l10n.editWorkspace,
                                style: TextStyle(
                                  color: tokens.textSecondary,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (workspace.instructions.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surfaceSecondary.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                      ),
                      child: Text(
                        workspace.instructions,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textSecondary,
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                composer,
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: workspaceChats.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Text(
                              l10n.workspaceEmptyChats,
                              style: TextStyle(
                                color: tokens.textTertiary,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.workspaceChatCount(workspaceChats.length),
                              style: TextStyle(
                                color: tokens.textTertiary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            for (final chat in workspaceChats)
                              _WorkspaceChatRow(
                                conversation: chat,
                                onTap: () => onSelectConversation(chat.id),
                              ),
                          ],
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

class _WorkspaceChatRow extends HookWidget {
  const _WorkspaceChatRow({required this.conversation, required this.onTap});

  final ConversationEntity conversation;
  final VoidCallback onTap;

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
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            color: hovered.value
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            border: Border(
              bottom: BorderSide(color: tokens.borderSubtle, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.chat_bubble_text,
                size: 15,
                color: tokens.textTertiary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  conversation.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tokens.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatShortDate(conversation.updatedAt),
                style: TextStyle(color: tokens.textTertiary, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatShortDate(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$m/$d';
  }
}

class _QuickAssistantChip extends HookWidget {
  const _QuickAssistantChip({
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final tokens = context.tokens;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? tokens.surfaceSelected
                : hovered.value
                ? tokens.surfaceHover
                : tokens.surface,
            borderRadius: BorderRadius.circular(AppTokens.radiusPill),
            border: Border.all(
              color: selected ? tokens.accent : tokens.border,
              width: 0.8,
            ),
          ),
          child: Text(
            name,
            style: TextStyle(
              color: selected ? tokens.accent : tokens.textSecondary,
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
