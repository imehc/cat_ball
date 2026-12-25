import 'dart:async';
import 'dart:io';

import 'package:cat_ball/app/theme/app_breakpoints.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/attachments/application/attachment_picker_service.dart';
import 'package:cat_ball/features/attachments/presentation/attachment_widgets.dart';
import 'package:cat_ball/features/chat/application/chat_controller.dart';
import 'package:cat_ball/features/chat/application/conversation_providers.dart';
import 'package:cat_ball/features/chat/application/voice_and_export_service.dart';
import 'package:cat_ball/features/chat/domain/conversation_branch.dart';
import 'package:cat_ball/features/chat/domain/conversation_parameters.dart';
import 'package:cat_ball/features/chat/domain/workspace.dart';
import 'package:cat_ball/features/chat/presentation/composer/chat_composer.dart';
import 'package:cat_ball/features/chat/presentation/composer/model_picker_sheet.dart';
import 'package:cat_ball/features/chat/presentation/messages/message_list_view.dart';
import 'package:cat_ball/features/chat/presentation/preview/artifact_preview_panel.dart';
import 'package:cat_ball/features/chat/presentation/sidebar/conversation_sidebar.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/features/settings/domain/app_settings.dart';
import 'package:cat_ball/features/settings/presentation/settings_page.dart';
import 'package:cat_ball/features/update/application/app_update_service.dart';
import 'package:cat_ball/features/update/presentation/update_dialog.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/app_shell.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/desktop_title_bar.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:collection/collection.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// 主对话工作区页面（支持本地文件夹工作区、顶部可编辑对话标题与内联权限审批）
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
    final artifactState = ref.watch(activeArtifactPreviewProvider);

    final drawerOpen = useState(false);
    final isSettingsDialogOpen = useState(false);
    // 使用固定像素宽（而非容器百分比），收起/展开左侧会话栏时右侧 WKWebView 宽度恒定不变，彻底消除重绘留白与卡顿
    final artifactPaneWidth = useState(500.0);
    final artifactResizerHovered = useState(false);
    final artifactResizerDragging = useState(false);
    final searchFocusNode = useFocusNode();
    final isExpanded = context.isExpandedLayout;
    final tokens = context.tokens;

    useEffect(() {
      if (isExpanded && drawerOpen.value) {
        drawerOpen.value = false;
      }
      return null;
    }, [isExpanded]);

    // 桌面端与 Android 启动后延迟 4 秒静默检查 GitHub Releases 新版本（跳过测试环境与用户已忽略版本）
    useEffect(() {
      if ((!PlatformUtils.isDesktop && !PlatformUtils.isAndroid) ||
          Platform.environment.containsKey('FLUTTER_TEST')) {
        return null;
      }
      var cancelled = false;
      final timer = Timer(const Duration(seconds: 4), () async {
        if (cancelled || !context.mounted) return;
        final info = await ref
            .read(appUpdateControllerProvider.notifier)
            .check(silent: true);
        if (!cancelled &&
            context.mounted &&
            info != null &&
            info.hasUpdate &&
            !isSettingsDialogOpen.value) {
          await showAppUpdateDialog(context);
        }
      });
      return () {
        cancelled = true;
        timer.cancel();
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
      ref.read(activeArtifactPreviewProvider.notifier).clear();
      ref.read(activeWorkspaceIdProvider.notifier).select(null);
      ref.read(activeConversationIdProvider.notifier).select(null);
      ref.read(chatDraftProvider.notifier).resetForNewChat();
      if (!isExpanded) {
        drawerOpen.value = false;
      }
    }

    void handleSelectConversation(String id) {
      if (id != activeConvId) {
        ref.read(activeArtifactPreviewProvider.notifier).clear();
      }
      ref.read(activeConversationIdProvider.notifier).select(id);
      if (!isExpanded) {
        drawerOpen.value = false;
      }
    }

    void handleSelectWorkspace(String workspaceId) {
      ref.read(activeArtifactPreviewProvider.notifier).clear();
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

    Future<void> handlePickModel({
      GlobalKey? anchorKey,
      bool preferAbove = false,
      bool alignRight = false,
    }) async {
      final picked = await showModelPickerSheet(
        context: context,
        ref: ref,
        currentModelConfigId: activeModel?.id,
        anchorKey: anchorKey,
        preferAbove: preferAbove,
        alignRight: alignRight,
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
        body: LayoutBuilder(
          builder: (bodyCtx, bodyConstraints) {
            final mainArea = _WorkspaceMainArea(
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
              onOpenMcpSettings: () =>
                  handleOpenSettings(SettingsSection.tools),
            );

            final canHostDesktopSplit =
                PlatformUtils.isDesktop && bodyConstraints.maxWidth >= 720;
            if (!canHostDesktopSplit) {
              return mainArea;
            }

            final isPreviewOpen =
                artifactState.isOpen && artifactState.payload != null;
            final totalW = bodyConstraints.maxWidth;
            const minPreviewW = 360.0;
            final maxPreviewW = (totalW - 340.0).clamp(minPreviewW, 860.0);
            final previewW = artifactPaneWidth.value.clamp(
              minPreviewW,
              maxPreviewW,
            );
            final targetPreviewW = isPreviewOpen ? previewW : 0.0;

            return Row(
              children: [
                Expanded(child: mainArea),
                if (isPreviewOpen)
                  MouseRegion(
                    cursor: SystemMouseCursors.resizeColumn,
                    onEnter: (_) => artifactResizerHovered.value = true,
                    onExit: (_) => artifactResizerHovered.value = false,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragStart: (_) {
                        artifactResizerDragging.value = true;
                      },
                      onHorizontalDragUpdate: (details) {
                        final nextW = (previewW - details.delta.dx).clamp(
                          minPreviewW,
                          maxPreviewW,
                        );
                        artifactPaneWidth.value = nextW;
                      },
                      onHorizontalDragEnd: (_) {
                        artifactResizerDragging.value = false;
                      },
                      onHorizontalDragCancel: () {
                        artifactResizerDragging.value = false;
                      },
                      child: SizedBox(
                        width: 5,
                        height: double.infinity,
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            width:
                                artifactResizerHovered.value ||
                                    artifactResizerDragging.value
                                ? 2.0
                                : 0.6,
                            color:
                                artifactResizerHovered.value ||
                                    artifactResizerDragging.value
                                ? tokens.accent.withValues(alpha: 0.6)
                                : tokens.border,
                          ),
                        ),
                      ),
                    ),
                  ),
                // 与左侧侧边栏一致的 200ms easeOutCubic 滑入/收起动画；内层 OverflowBox 锁定目标宽，动画期间不重复 resize WKWebView
                AnimatedContainer(
                  duration: artifactResizerDragging.value
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  width: targetPreviewW,
                  clipBehavior: Clip.hardEdge,
                  decoration: BoxDecoration(color: tokens.canvas),
                  child: artifactState.payload == null
                      ? const SizedBox.shrink()
                      : IgnorePointer(
                          ignoring: !isPreviewOpen,
                          child: OverflowBox(
                            alignment: Alignment.topLeft,
                            minWidth: previewW,
                            maxWidth: previewW,
                            child: ArtifactPreviewPanel(
                              payload: artifactState.payload!,
                              onClose: () => ref
                                  .read(activeArtifactPreviewProvider.notifier)
                                  .collapse(),
                            ),
                          ),
                        ),
                ),
              ],
            );
          },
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
  final Future<void> Function({
    GlobalKey? anchorKey,
    bool preferAbove,
    bool alignRight,
  })
  onPickModel;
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
      final box = context.findRenderObject() as RenderBox?;
      final origin = box == null
          ? null
          : box.localToGlobal(Offset.zero) & Size(box.size.width, 64);
      final exported = await ref
          .read(conversationExportServiceProvider)
          .exportMarkdownFile(conv, sharePositionOrigin: origin);
      if (exported && context.mounted) {
        GomaoToast.show(
          context,
          l10n.exportSuccess,
          icon: CupertinoIcons.checkmark_alt,
        );
      }
    }

    Future<void> handleRenameConversation(String nextTitle) async {
      final conv = activeConversation;
      final trimmed = nextTitle.trim();
      if (trimmed.isEmpty) return;
      if (conv == null) {
        if (trimmed == l10n.newChat) return;
        final draft = ref.read(chatDraftProvider);
        await ref
            .read(conversationActionsProvider.notifier)
            .createConversation(
              title: trimmed,
              modelConfigId: activeModel?.id,
              assistantId: draft.assistantId,
            );
        return;
      }
      if (trimmed == conv.title) return;
      await ref
          .read(conversationActionsProvider.notifier)
          .rename(conv.id, trimmed);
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
        activeWorkspace: conversationWorkspace ?? activeWorkspace,
        enableFileDrop: enableFileDrop,
        onPickModel: (anchorKey) => onPickModel(
          anchorKey: anchorKey,
          preferAbove: true,
          alignRight: true,
        ),
        onSelectWorkspace: onSelectWorkspace,
        onOpenProviderSettings: onOpenProviderSettings,
        onOpenMcpSettings: onOpenMcpSettings,
      ),
    );

    Future<void> handleMainAreaPasteImage() async {
      final result = await ref
          .read(attachmentPickerServiceProvider)
          .readClipboardImages();
      if (result.attachments.isNotEmpty) {
        ref
            .read(pendingAttachmentsProvider.notifier)
            .addAll(result.attachments);
      }
      if (result.skippedTooLarge > 0 && context.mounted) {
        GomaoToast.show(context, l10n.attachmentTooLarge, isError: true);
      }
    }

    return Focus(
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (!PlatformUtils.isDesktop || event is! KeyDownEvent) {
          return KeyEventResult.ignored;
        }
        final hardware = HardwareKeyboard.instance;
        final hasPrimaryMod = PlatformUtils.isApple
            ? hardware.isMetaPressed
            : hardware.isControlPressed;
        if (!hasPrimaryMod || event.logicalKey != LogicalKeyboardKey.keyV) {
          return KeyEventResult.ignored;
        }
        // 若当前焦点在任意文本输入框内，交给输入框自身处理，不重复触发
        final focusedCtx = FocusManager.instance.primaryFocus?.context;
        if (focusedCtx != null &&
            (focusedCtx.widget is EditableText ||
                focusedCtx.findAncestorWidgetOfExactType<EditableText>() !=
                    null)) {
          return KeyEventResult.ignored;
        }
        handleMainAreaPasteImage();
        return KeyEventResult.handled;
      },
      child: Container(
        color: tokens.canvas,
        child: Column(
          children: [
            // 顶栏：桌面端无论宽屏还是窄屏均使用 DesktopTitleBar（确保预留 macOS 红绿灯安全区且空闲区可拖拽移动窗口）；仅移动端使用 CupertinoNavigationBar
            if (isExpanded || PlatformUtils.isDesktop)
              DesktopTitleBar(
                reserveMacTrafficLightSpace: !isExpanded || sidebarCollapsed,
                showBottomBorder: showChatList,
                leading: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isExpanded || sidebarCollapsed) ...[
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
                    if (showChatList && conversationWorkspace != null)
                      _WorkspaceBreadcrumbChip(
                        workspace: conversationWorkspace!,
                        onTap: () =>
                            onSelectWorkspace(conversationWorkspace!.id),
                      ),
                  ],
                ),
                center: showChatList && activeConversation != null
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (ref.watch(
                            generatingTitleIdsProvider.select(
                              (ids) => ids.contains(activeConversation!.id),
                            ),
                          )) ...[
                            const CupertinoActivityIndicator(radius: 6.5),
                            const SizedBox(width: 7),
                          ],
                          Flexible(
                            child: _EditableConversationTitle(
                              key: ValueKey('title_${activeConversation!.id}'),
                              title: activeConversation!.title,
                              onSubmitted: handleRenameConversation,
                            ),
                          ),
                        ],
                      )
                    : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (PlatformUtils.isDesktop)
                      Consumer(
                        builder: (ctx, ref, _) {
                          final art = ref.watch(activeArtifactPreviewProvider);
                          if (!art.hasArtifact || art.isOpen) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: DesktopIconButton(
                              icon: CupertinoIcons.sidebar_right,
                              iconSize: 16,
                              color: tokens.accent,
                              semanticLabel:
                                  '${l10n.artifactPreviewButton} · ${art.payload!.title}',
                              onTap: () => ref
                                  .read(activeArtifactPreviewProvider.notifier)
                                  .expand(),
                            ),
                          );
                        },
                      ),
                    if (showChatList)
                      DesktopIconButton(
                        icon: CupertinoIcons.share,
                        iconSize: 16,
                        semanticLabel: l10n.exportMarkdown,
                        onTap: handleExportMarkdown,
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
                  onPressed: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    onToggleSidebar();
                  },
                  child: Icon(
                    CupertinoIcons.sidebar_left,
                    size: 21,
                    color: tokens.textPrimary,
                  ),
                ),
                middle: _EditableConversationTitle(
                  key: ValueKey('m_title_${activeConversation?.id ?? 'new'}'),
                  title: activeConversation?.title ?? l10n.newChat,
                  onSubmitted: handleRenameConversation,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showChatList)
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(38, 44),
                        onPressed: handleExportMarkdown,
                        child: Icon(
                          CupertinoIcons.share,
                          size: 19,
                          color: tokens.textPrimary,
                        ),
                      ),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(38, 44),
                      onPressed: onNewChat,
                      child: Icon(
                        CupertinoIcons.square_pencil,
                        size: 20,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ],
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
      ),
    );
  }
}

/// 顶栏可内联编辑的对话标题（点击即编辑，Enter/失焦自动保存，Esc 取消）
class _EditableConversationTitle extends HookWidget {
  const _EditableConversationTitle({
    super.key,
    required this.title,
    required this.onSubmitted,
  });

  final String title;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    final isEditing = useState(false);
    final hovered = useState(false);
    final controller = useTextEditingController(text: title);
    final focusNode = useFocusNode();
    final tokens = context.tokens;
    final l10n = context.l10n;

    useEffect(() {
      if (!isEditing.value && controller.text != title) {
        controller.text = title;
      }
      return null;
    }, [title, isEditing.value]);

    void commitEdit() {
      if (!isEditing.value) return;
      isEditing.value = false;
      final next = controller.text.trim();
      if (next.isNotEmpty && next != title) {
        onSubmitted(next);
      } else {
        controller.text = title;
      }
    }

    void cancelEdit() {
      controller.text = title;
      isEditing.value = false;
    }

    useEffect(() {
      void onFocusChanged() {
        if (!focusNode.hasFocus && isEditing.value) {
          commitEdit();
        }
      }

      focusNode.addListener(onFocusChanged);
      return () => focusNode.removeListener(onFocusChanged);
    }, [focusNode]);

    if (isEditing.value) {
      final isCompact = context.isCompactLayout;
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isCompact ? 200 : 340,
          minWidth: isCompact ? 110 : 160,
        ),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): cancelEdit,
          },
          child: CupertinoTextField(
            controller: controller,
            focusNode: focusNode,
            autofocus: true,
            textAlign: TextAlign.center,
            maxLines: 1,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: tokens.surfaceSecondary,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              border: Border.all(
                color: tokens.accent.withValues(alpha: 0.7),
                width: 1,
              ),
            ),
            style: TextStyle(
              color: tokens.textPrimary,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
            onSubmitted: (_) => commitEdit(),
          ),
        ),
      );
    }

    return DesktopTooltip(
      message: l10n.rename,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => hovered.value = true,
        onExit: (_) => hovered.value = false,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            controller.text = title;
            controller.selection = TextSelection(
              baseOffset: 0,
              extentOffset: title.length,
            );
            isEditing.value = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              focusNode.requestFocus();
            });
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            constraints: const BoxConstraints(maxWidth: 380),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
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
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (hovered.value) ...[
                  const SizedBox(width: 5),
                  Icon(
                    CupertinoIcons.pencil,
                    size: 12,
                    color: tokens.textTertiary,
                  ),
                ],
              ],
            ),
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

    return DesktopTooltip(
      message: workspace.hasDirectory
          ? workspace.displayDirectories.join(' · ')
          : workspace.name,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => hovered.value = true,
        onExit: (_) => hovered.value = false,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: hovered.value
                  ? tokens.surfaceHover
                  : tokens.surfaceSecondary,
              borderRadius: BorderRadius.circular(AppTokens.radiusPill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  workspace.hasDirectory
                      ? CupertinoIcons.folder_fill
                      : CupertinoIcons.folder,
                  size: 12.5,
                  color: workspace.hasDirectory
                      ? tokens.accent
                      : tokens.textSecondary,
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
      ),
    );
  }
}

/// 简洁居中新对话主界面（聚焦输入，不再渲染预置助手芯片）
class _CenteredNewChatBody extends StatelessWidget {
  const _CenteredNewChatBody({
    required this.hasModel,
    required this.composer,
    required this.onOpenProviderSettings,
  });

  final bool hasModel;
  final Widget composer;
  final VoidCallback onOpenProviderSettings;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final isMobileCompact = !PlatformUtils.isDesktop && context.isCompactLayout;

    // 移动端紧凑屏：欢迎语居中、输入框始终固定锚定底部（紧贴软键盘上方），避免首条发送或弹键盘时输入框悬空跳动
    if (isMobileCompact) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 20,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        hasModel ? l10n.welcomeTitle : l10n.welcomeNoModelTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.4,
                        ),
                      ),
                      if (!hasModel) ...[
                        const SizedBox(height: 8),
                        Text(
                          l10n.welcomeNoModelSubtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: tokens.textSecondary,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 18),
                        CupertinoButton(
                          color: tokens.accent,
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusMd,
                          ),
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
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (hasModel) SafeArea(top: false, child: Center(child: composer)),
          ],
        ),
      );
    }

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
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 工作区专属主页（无对话时居中聚焦输入；有历史对话时列表在上、输入框锚定底部；多文件夹管理整合在输入框底部托盘中）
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

    final headerBlock = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.folder_fill, size: 24, color: tokens.accent),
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
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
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
          if (workspace.instructions.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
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
          ],
        ],
      ),
    );

    // 暂无对话时，与全局新对话主页保持一致：整体垂直居中，避免输入框紧贴顶部
    if (workspaceChats.isEmpty) {
      return SafeArea(
        top: false,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppBreakpoints.maxReadingWidth,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  headerBlock,
                  const SizedBox(height: 18),
                  composer,
                  const SizedBox(height: 12),
                  Text(
                    l10n.workspaceEmptyChats,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: tokens.textTertiary, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // 已有对话时：上方滚动展示工作区信息与会话列表，输入框稳定锚定在底部
    return Column(
      children: [
        Expanded(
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
                  padding: const EdgeInsets.fromLTRB(0, 28, 0, 20),
                  children: [
                    headerBlock,
                    const SizedBox(height: 20),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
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
        ),
        SafeArea(top: false, child: Center(child: composer)),
      ],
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
