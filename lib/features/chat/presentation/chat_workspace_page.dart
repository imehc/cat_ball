import 'package:collection/collection.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../app/theme/app_breakpoints.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/platform_utils.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/desktop_title_bar.dart';
import '../../../shared/widgets/gomao_toast.dart';
import '../../assistants/application/assistant_service.dart';
import '../../attachments/application/attachment_picker_service.dart';
import '../../attachments/presentation/attachment_widgets.dart';
import '../../providers/application/provider_service.dart';
import '../../settings/domain/app_settings.dart';
import '../application/chat_controller.dart';
import '../application/conversation_providers.dart';
import '../application/voice_and_export_service.dart';
import 'composer/chat_composer.dart';
import 'composer/conversation_settings_dialog.dart';
import 'composer/model_picker_sheet.dart';
import 'messages/message_list_view.dart';
import 'sidebar/conversation_sidebar.dart';

/// Gomao（戈矛）主对话工作区页面
///
/// 整合自适应壳层（桌面常驻侧边栏 + 移动端抽屉）、实时模型选择器胶囊、
/// 流式消息阅读流（含深度思考折叠卡片、LaTeX 与代码块复制）以及多行复合输入面板。
class ChatWorkspacePage extends HookConsumerWidget {
  const ChatWorkspacePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final activeConversation = ref.watch(activeConversationProvider).value;
    final enabledModels = ref.watch(enabledModelsProvider).value ?? const [];
    final draft = ref.watch(chatDraftProvider);
    final streamingMap = ref.watch(chatControllerProvider);

    final drawerOpen = useState(false);
    final searchFocusNode = useFocusNode();
    final isExpanded = context.isExpandedLayout;

    // 窗口从紧凑屏拉伸到宽屏时自动复位移动端抽屉开关状态
    useEffect(() {
      if (isExpanded && drawerOpen.value) {
        drawerOpen.value = false;
      }
      return null;
    }, [isExpanded]);

    // 计算当前生效的模型配置（优先会话绑定 -> 草稿选择 -> 全局默认 -> 列表首个）
    final activeModel = _resolveCurrentModel(
      enabledModels: enabledModels,
      conversationModelId: activeConversation?.modelConfigId,
      draftModelId: draft.modelConfigId,
    );

    final activeConvId = activeConversation?.id;
    final streamingMessage = activeConvId == null
        ? null
        : streamingMap[activeConvId];

    void handleNewChat() {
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

    void handleOpenSettings([String? section]) {
      if (!isExpanded) {
        drawerOpen.value = false;
      }
      final uri = section == null ? '/settings' : '/settings?section=$section';
      context.push(uri);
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
        onOpenProviderSettings: () => handleOpenSettings('providers'),
      );
      if (picked != null) {
        await ref.read(chatControllerProvider.notifier).selectModel(picked.id);
      }
    }

    final sidebar = ConversationSidebar(
      onNewChat: handleNewChat,
      onSelectConversation: handleSelectConversation,
      onOpenSettings: () => handleOpenSettings(),
      searchFocusNode: searchFocusNode,
      isDesktopPane: isExpanded,
    );

    return CupertinoPageScaffold(
      backgroundColor: context.tokens.canvas,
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
          activeModel: activeModel,
          streamingMessage: streamingMessage,
          sidebarCollapsed: settings.sidebarCollapsed,
          isExpanded: isExpanded,
          onToggleSidebar: handleToggleSidebar,
          onNewChat: handleNewChat,
          onPickModel: handlePickModel,
          onOpenProviderSettings: () => handleOpenSettings('providers'),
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

/// 工作区右侧主内容区（区分桌面端融合顶栏与移动端原生导航栏，桌面端支持拖拽文件上传）
class _WorkspaceMainArea extends HookConsumerWidget {
  const _WorkspaceMainArea({
    required this.activeConversation,
    required this.activeModel,
    required this.streamingMessage,
    required this.sidebarCollapsed,
    required this.isExpanded,
    required this.onToggleSidebar,
    required this.onNewChat,
    required this.onPickModel,
    required this.onOpenProviderSettings,
  });

  final ConversationEntity? activeConversation;
  final ModelConfigEntity? activeModel;
  final StreamingMessageState? streamingMessage;
  final bool sidebarCollapsed;
  final bool isExpanded;
  final VoidCallback onToggleSidebar;
  final VoidCallback onNewChat;
  final VoidCallback onPickModel;
  final VoidCallback onOpenProviderSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDraggingFile = useState(false);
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

    final modelPill = GestureDetector(
      onTap: onPickModel,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 260),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: tokens.surfaceSecondary,
          borderRadius: BorderRadius.circular(AppTokens.radiusPill),
          border: Border.all(color: tokens.borderSubtle, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              activeModel != null
                  ? CupertinoIcons.sparkles
                  : CupertinoIcons.cube_box,
              size: 14,
              color: tokens.accent,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                activeModel?.displayName ?? l10n.noModelSelected,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              CupertinoIcons.chevron_down,
              size: 12,
              color: tokens.textTertiary,
            ),
          ],
        ),
      ),
    );

    final showChatList =
        convId != null && (messages.isNotEmpty || streamingMessage != null);

    final workspaceColumn = Container(
      color: tokens.canvas,
      child: Column(
        children: [
          // 顶栏：宽屏采用桌面自定义融合标题栏，紧凑/中屏采用原生 CupertinoNavigationBar
          if (isExpanded)
            DesktopTitleBar(
              reserveMacTrafficLightSpace: sidebarCollapsed,
              leading: CupertinoButton(
                padding: const EdgeInsets.all(6),
                minimumSize: const Size(32, 32),
                onPressed: onToggleSidebar,
                child: Icon(
                  CupertinoIcons.sidebar_left,
                  size: 18,
                  color: tokens.textSecondary,
                ),
              ),
              center: modelPill,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showChatList)
                    CupertinoButton(
                      padding: const EdgeInsets.all(6),
                      minimumSize: const Size(32, 32),
                      onPressed: handleExportMarkdown,
                      child: Icon(
                        CupertinoIcons.share,
                        size: 17,
                        color: tokens.textSecondary,
                      ),
                    ),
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
                      size: 18,
                      color: tokens.textSecondary,
                    ),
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
              middle: modelPill,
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

          // 中部阅读区：有消息时展示完整流式消息列表，空态展示欢迎引导与助手卡片
          Expanded(
            child: showChatList
                ? MessageListView(
                    conversationId: convId,
                    messages: messages,
                    streamingMessage: streamingMessage,
                  )
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: AppBreakpoints.maxReadingWidth,
                      ),
                      child: _WelcomeEmptyView(
                        hasModel: activeModel != null,
                        onOpenProviderSettings: onOpenProviderSettings,
                      ),
                    ),
                  ),
          ),

          // 底部复合输入面板（宽屏居中限宽 + 移动端安全区适配）
          SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppBreakpoints.maxReadingWidth,
                ),
                child: ChatComposer(
                  activeConversation: activeConversation,
                  activeModel: activeModel,
                  isStreaming: streamingMessage != null,
                  onOpenProviderSettings: onOpenProviderSettings,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    // 桌面端外层包裹 DropTarget，支持直接将图片/PDF/代码文件拖入窗口上传
    if (!PlatformUtils.isDesktop) {
      return workspaceColumn;
    }

    return DropTarget(
      onDragEntered: (_) => isDraggingFile.value = true,
      onDragExited: (_) => isDraggingFile.value = false,
      onDragDone: (details) async {
        isDraggingFile.value = false;
        final paths = details.files
            .map((f) => f.path)
            .where((path) => path.isNotEmpty)
            .toList();
        if (paths.isEmpty) return;
        final result = await ref
            .read(attachmentPickerServiceProvider)
            .processFilePaths(paths);
        if (result.attachments.isNotEmpty) {
          ref
              .read(pendingAttachmentsProvider.notifier)
              .addAll(result.attachments);
        }
        if (result.skippedTooLarge > 0 && context.mounted) {
          GomaoToast.show(context, l10n.attachmentTooLarge, isError: true);
        }
      },
      child: Stack(
        children: [
          workspaceColumn,
          if (isDraggingFile.value)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: tokens.canvas.withValues(alpha: 0.88),
                  padding: const EdgeInsets.all(24),
                  child: Container(
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                      border: Border.all(color: tokens.accent, width: 1.5),
                    ),
                    alignment: Alignment.center,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.cloud_upload,
                          size: 40,
                          color: tokens.accent,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          l10n.dropFilesHint,
                          style: TextStyle(
                            color: tokens.accent,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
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
    );
  }
}

/// 空会话欢迎视图（未配模型时引导配置服务商；已配模型时展示快捷助手卡片）
class _WelcomeEmptyView extends ConsumerWidget {
  const _WelcomeEmptyView({
    required this.hasModel,
    required this.onOpenProviderSettings,
  });

  final bool hasModel;
  final VoidCallback onOpenProviderSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final assistants = ref.watch(assistantListProvider).value ?? const [];
    final selectedAssistantId = ref.watch(chatDraftProvider).assistantId;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: tokens.accent.withValues(alpha: 0.25),
                width: 1,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              '戈',
              style: TextStyle(
                color: tokens.accent,
                fontSize: 26,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            l10n.welcomeTitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: tokens.textPrimary,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(
              l10n.welcomeSubtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 14.5,
                height: 1.55,
              ),
            ),
          ),
          const SizedBox(height: 24),
          if (!hasModel)
            CupertinoButton(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              onPressed: onOpenProviderSettings,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.slider_horizontal_3,
                    size: 16,
                    color: tokens.onAccent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    l10n.configureProviders,
                    style: TextStyle(
                      color: tokens.onAccent,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            )
          else if (assistants.isNotEmpty) ...[
            Text(
              l10n.quickPromptsTitle,
              style: TextStyle(
                color: tokens.textTertiary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                for (final assistant in assistants.take(4))
                  GestureDetector(
                    onTap: () {
                      ref
                          .read(chatDraftProvider.notifier)
                          .applyAssistant(assistant);
                    },
                    child: Container(
                      width: 210,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: selectedAssistantId == assistant.id
                            ? tokens.surfaceSelected
                            : tokens.surface,
                        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                        border: Border.all(
                          color: selectedAssistantId == assistant.id
                              ? tokens.accent
                              : tokens.border,
                          width: 0.8,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            assistant.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: tokens.textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (assistant.description.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              assistant.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: tokens.textSecondary,
                                fontSize: 12,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
