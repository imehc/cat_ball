import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../app/theme/app_breakpoints.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/database/app_database.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/desktop_title_bar.dart';
import '../../../shared/widgets/gomao_toast.dart';
import '../../settings/domain/app_settings.dart';
import '../application/conversation_providers.dart';
import 'sidebar/conversation_sidebar.dart';

/// Gomao（戈矛）主对话工作区页面
///
/// 阶段 1 承载全新自适应工作区壳层、实时 Drift 会话列表、欢迎态与交互骨架；
/// 阶段 2/3 将在此无缝挂载多协议模型选择器、流式消息阅读流、思考折叠卡片与复合输入面板。
class ChatWorkspacePage extends HookConsumerWidget {
  const ChatWorkspacePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final activeConversationAsync = ref.watch(activeConversationProvider);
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

    void handleNewChat() {
      ref.read(activeConversationIdProvider.notifier).select(null);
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

    final sidebar = ConversationSidebar(
      onNewChat: handleNewChat,
      onSelectConversation: handleSelectConversation,
      onOpenSettings: handleOpenSettings,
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
        onOpenSettings: handleOpenSettings,
        onFocusSearch: handleFocusSearch,
        body: _WorkspaceMainArea(
          activeConversation: activeConversationAsync.value,
          sidebarCollapsed: settings.sidebarCollapsed,
          isExpanded: isExpanded,
          onToggleSidebar: handleToggleSidebar,
          onNewChat: handleNewChat,
          onOpenSettings: () => handleOpenSettings('providers'),
        ),
      ),
    );
  }
}

/// 工作区右侧主内容区（区分桌面端融合顶栏与移动端原生导航栏）
class _WorkspaceMainArea extends ConsumerWidget {
  const _WorkspaceMainArea({
    required this.activeConversation,
    required this.sidebarCollapsed,
    required this.isExpanded,
    required this.onToggleSidebar,
    required this.onNewChat,
    required this.onOpenSettings,
  });

  final ConversationEntity? activeConversation;
  final bool sidebarCollapsed;
  final bool isExpanded;
  final VoidCallback onToggleSidebar;
  final VoidCallback onNewChat;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;

    final modelPill = GestureDetector(
      onTap: onOpenSettings,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: tokens.surfaceSecondary,
          borderRadius: BorderRadius.circular(AppTokens.radiusPill),
          border: Border.all(color: tokens.borderSubtle, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(CupertinoIcons.sparkles, size: 14, color: tokens.accent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                activeConversation?.title ?? l10n.noModelSelected,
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

    final bodyContent = Column(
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
            trailing: CupertinoButton(
              padding: const EdgeInsets.all(6),
              minimumSize: const Size(32, 32),
              onPressed: onOpenSettings,
              child: Icon(
                CupertinoIcons.slider_horizontal_3,
                size: 18,
                color: tokens.textSecondary,
              ),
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
        // 主阅读区域（严格居中限宽 maxReadingWidth，防止大屏文字过宽）
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppBreakpoints.maxReadingWidth,
              ),
              child: _WelcomeEmptyView(
                activeConversation: activeConversation,
                onOpenSettings: onOpenSettings,
              ),
            ),
          ),
        ),
        // 底部复合输入面板骨架（支持宽屏限宽居中 & 移动端安全区适配）
        SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppBreakpoints.maxReadingWidth,
              ),
              child: _PhaseOneComposerPreview(
                activeConversation: activeConversation,
              ),
            ),
          ),
        ),
      ],
    );

    return Container(color: tokens.canvas, child: bodyContent);
  }
}

/// 欢迎态与新建会话引导视图
class _WelcomeEmptyView extends StatelessWidget {
  const _WelcomeEmptyView({
    required this.activeConversation,
    required this.onOpenSettings,
  });

  final ConversationEntity? activeConversation;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;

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
            activeConversation?.title ?? l10n.welcomeTitle,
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
          CupertinoButton(
            color: tokens.accent,
            borderRadius: BorderRadius.circular(AppTokens.radiusMd),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            onPressed: onOpenSettings,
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
          ),
        ],
      ),
    );
  }
}

/// 阶段 1 复合输入区预览骨架
///
/// 允许用户创建本地会话验证 Drift 持久化与侧边栏同步，阶段 3 将接入完整流式推理与多模态附件。
class _PhaseOneComposerPreview extends HookConsumerWidget {
  const _PhaseOneComposerPreview({required this.activeConversation});

  final ConversationEntity? activeConversation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController();
    final tokens = context.tokens;
    final l10n = context.l10n;

    Future<void> handleSubmit() async {
      final text = controller.text.trim();
      if (text.isEmpty) return;
      controller.clear();
      if (activeConversation == null) {
        await ref
            .read(conversationActionsProvider.notifier)
            .createConversation(title: text);
      }
      if (context.mounted) {
        GomaoToast.show(
          context,
          l10n.phaseOneComposerHint,
          icon: CupertinoIcons.sparkles,
        );
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          border: Border.all(color: tokens.border, width: 0.9),
          boxShadow: [
            BoxShadow(
              color: CupertinoColors.black.withValues(
                alpha: context.isDark ? 0.22 : 0.05,
              ),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: CupertinoTextField(
                controller: controller,
                placeholder: l10n.inputPlaceholder,
                minLines: 1,
                maxLines: 5,
                decoration: null,
                padding: const EdgeInsets.symmetric(vertical: 6),
                style: TextStyle(color: tokens.textPrimary, fontSize: 15),
                placeholderStyle: TextStyle(
                  color: tokens.textTertiary,
                  fontSize: 15,
                ),
                onSubmitted: (_) => handleSubmit(),
              ),
            ),
            const SizedBox(width: 8),
            CupertinoButton(
              padding: const EdgeInsets.all(8),
              minimumSize: const Size(36, 36),
              color: tokens.accent,
              borderRadius: BorderRadius.circular(AppTokens.radiusPill),
              onPressed: handleSubmit,
              child: Icon(
                CupertinoIcons.arrow_up,
                size: 16,
                color: tokens.onAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
