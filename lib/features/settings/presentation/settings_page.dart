import 'package:cat_ball/app/theme/app_breakpoints.dart';
import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/assistants/presentation/assistants_settings_view.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/features/providers/presentation/providers_settings_view.dart';
import 'package:cat_ball/features/settings/domain/app_settings.dart';
import 'package:cat_ball/features/settings/presentation/data_sync_settings_view.dart';
import 'package:cat_ball/features/tools/presentation/tools_settings_view.dart';
import 'package:cat_ball/features/update/application/app_update_service.dart';
import 'package:cat_ball/features/update/domain/app_update_info.dart';
import 'package:cat_ball/features/update/presentation/update_dialog.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/desktop_title_bar.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// 设置中心分组枚举
enum SettingsSection { general, providers, assistants, tools, data, about }

/// 在桌面/宽屏下以居中模态窗口打开设置中心（无移动端返回箭头，支持 Esc 与点击外部关闭）
Future<void> showDesktopSettingsDialog(
  BuildContext context, {
  SettingsSection initialSection = SettingsSection.general,
}) {
  return showCupertinoDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogCtx) => _DesktopSettingsModal(
      initialSection: initialSection,
      onClose: () => Navigator.of(dialogCtx).pop(),
    ),
  );
}

/// 自适应设置中心页面（供移动端路由推入及直接访问 `/settings` 使用）
class SettingsPage extends HookConsumerWidget {
  const SettingsPage({
    super.key,
    this.initialSection = SettingsSection.general,
  });

  /// 初始默认选中的设置分组
  final SettingsSection initialSection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedSection = useState(initialSection);
    final tokens = context.tokens;

    return CupertinoPageScaffold(
      backgroundColor: tokens.canvas,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 820) {
            return CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (context.canPop()) context.pop();
                },
              },
              child: Focus(
                autofocus: true,
                child: Column(
                  children: [
                    DesktopTitleBar(
                      reserveMacTrafficLightSpace: true,
                      leading: context.canPop()
                          ? DesktopIconButton(
                              icon: CupertinoIcons.back,
                              iconSize: 16,
                              semanticLabel: context.l10n.close,
                              onTap: () => context.pop(),
                            )
                          : null,
                      center: Text(
                        context.l10n.settingsTitle,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _DesktopSettingsBody(
                        selectedSection: selectedSection.value,
                        onSelectSection: (s) => selectedSection.value = s,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          return _MobileSettingsOverview(
            onOpenSection: (section) {
              Navigator.of(context).push(
                CupertinoPageRoute<void>(
                  builder: (_) => _MobileSettingsDetailPage(section: section),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// 桌面端居中设置模态窗（类似 ChatGPT / macOS 偏好设置）
class _DesktopSettingsModal extends HookWidget {
  const _DesktopSettingsModal({
    required this.initialSection,
    required this.onClose,
  });

  final SettingsSection initialSection;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final selectedSection = useState(initialSection);
    final tokens = context.tokens;
    final l10n = context.l10n;
    final screen = MediaQuery.sizeOf(context);
    final modalWidth = (screen.width - 64).clamp(640.0, 880.0);
    final modalHeight = (screen.height - 64).clamp(440.0, 660.0);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): onClose,
      },
      child: Focus(
        autofocus: true,
        child: Center(
          child: Container(
            width: modalWidth,
            height: modalHeight,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: tokens.canvas,
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: tokens.border, width: 0.9),
              boxShadow: [
                BoxShadow(
                  color: CupertinoColors.black.withValues(
                    alpha: context.isDark ? 0.5 : 0.2,
                  ),
                  blurRadius: 36,
                  offset: const Offset(0, 16),
                ),
              ],
            ),
            child: Column(
              children: [
                // 顶部标题栏与右上角关闭按钮
                Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: tokens.canvas,
                    border: Border(
                      bottom: BorderSide(
                        color: tokens.borderSubtle,
                        width: 0.7,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        l10n.settingsTitle,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const Spacer(),
                      DesktopIconButton(
                        icon: CupertinoIcons.xmark,
                        iconSize: 15,
                        semanticLabel: l10n.close,
                        onTap: onClose,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _DesktopSettingsBody(
                    selectedSection: selectedSection.value,
                    onSelectSection: (s) => selectedSection.value = s,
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

/// 桌面端左右分栏设置主体（左侧分类栏 + 右侧表单区）
class _DesktopSettingsBody extends HookWidget {
  const _DesktopSettingsBody({
    required this.selectedSection,
    required this.onSelectSection,
  });

  final SettingsSection selectedSection;
  final ValueChanged<SettingsSection> onSelectSection;

  @override
  Widget build(BuildContext context) {
    final contentScrollController = useScrollController();
    final tokens = context.tokens;

    return Row(
      children: [
        Container(
          width: 210,
          decoration: BoxDecoration(
            color: tokens.sidebarBackground,
            border: Border(right: BorderSide(color: tokens.border, width: 0.6)),
          ),
          child: ListView(
            padding: const EdgeInsets.all(10),
            children: [
              for (final section in SettingsSection.values)
                _DesktopNavTile(
                  section: section,
                  selected: section == selectedSection,
                  onTap: () => onSelectSection(section),
                ),
            ],
          ),
        ),
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppBreakpoints.maxSettingsContentWidth,
              ),
              child: CupertinoScrollbar(
                controller: contentScrollController,
                child: SingleChildScrollView(
                  controller: contentScrollController,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 20,
                  ),
                  child: _SettingsSectionContent(section: selectedSection),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DesktopNavTile extends HookWidget {
  const _DesktopNavTile({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final SettingsSection section;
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
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 36,
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: selected
                ? tokens.surfaceSelected
                : hovered.value
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            children: [
              Icon(
                _sectionIcon(section),
                size: 15.5,
                color: selected ? tokens.accent : tokens.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  _sectionTitle(context, section),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? tokens.textPrimary : tokens.textSecondary,
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 移动端设置一级入口页
class _MobileSettingsOverview extends StatelessWidget {
  const _MobileSettingsOverview({required this.onOpenSection});

  final ValueChanged<SettingsSection> onOpenSection;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;

    return CupertinoPageScaffold(
      backgroundColor: tokens.sidebarBackground,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: tokens.barBackground,
        middle: Text(l10n.settingsTitle),
      ),
      child: SafeArea(
        child: ListView(
          children: [
            CupertinoListSection.insetGrouped(
              backgroundColor: tokens.sidebarBackground,
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              ),
              children: [
                _buildMobileTile(context, SettingsSection.providers),
                _buildMobileTile(context, SettingsSection.assistants),
                _buildMobileTile(context, SettingsSection.tools),
              ],
            ),
            CupertinoListSection.insetGrouped(
              backgroundColor: tokens.sidebarBackground,
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              ),
              children: [
                _buildMobileTile(context, SettingsSection.general),
                _buildMobileTile(context, SettingsSection.data),
                _buildMobileTile(context, SettingsSection.about),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileTile(BuildContext context, SettingsSection section) {
    final tokens = context.tokens;
    return CupertinoListTile.notched(
      leading: Icon(_sectionIcon(section), size: 20, color: tokens.accent),
      title: Text(
        _sectionTitle(context, section),
        style: TextStyle(color: tokens.textPrimary, fontSize: 15),
      ),
      trailing: const CupertinoListTileChevron(),
      onTap: () => onOpenSection(section),
    );
  }
}

/// 移动端设置二级详情页
class _MobileSettingsDetailPage extends StatelessWidget {
  const _MobileSettingsDetailPage({required this.section});

  final SettingsSection section;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return CupertinoPageScaffold(
      backgroundColor: tokens.canvas,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: tokens.barBackground,
        middle: Text(_sectionTitle(context, section)),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: _SettingsSectionContent(section: section),
        ),
      ),
    );
  }
}

/// 各设置分组的具体内容面板
class _SettingsSectionContent extends HookConsumerWidget {
  const _SettingsSectionContent({required this.section});

  final SettingsSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (section) {
      SettingsSection.general => const _GeneralSettingsPanel(),
      SettingsSection.providers => const ProvidersSettingsView(),
      SettingsSection.assistants => const AssistantsSettingsView(),
      SettingsSection.tools => const ToolsSettingsView(),
      SettingsSection.data => const DataSyncSettingsView(),
      SettingsSection.about => const _AboutSettingsPanel(),
    };
  }
}

/// 通用设置面板（外观、语言、输入与阅读偏好、标题生成模型）
class _GeneralSettingsPanel extends HookConsumerWidget {
  const _GeneralSettingsPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final titleModelId = ref.watch(titleModelConfigIdProvider);
    final enabledModels = ref.watch(enabledModelsProvider).value ?? const [];
    final titleModelBtnKey = useMemoized(GlobalKey.new);
    final tokens = context.tokens;
    final l10n = context.l10n;

    final selectedTitleModel = titleModelId == null
        ? null
        : enabledModels.where((m) => m.id == titleModelId).firstOrNull;

    Future<void> handlePickTitleModel() async {
      final picked = await showDesktopPopupMenu<String>(
        context: context,
        anchorKey: titleModelBtnKey,
        alignRight: true,
        minWidth: 236,
        maxWidth: 300,
        items: [
          DesktopMenuItem<String>(
            value: '__follow__',
            label: l10n.titleModelFollowCurrent,
            icon: CupertinoIcons.sparkles,
            isSelected: selectedTitleModel == null,
          ),
          for (var i = 0; i < enabledModels.length; i++)
            DesktopMenuItem<String>(
              value: enabledModels[i].id,
              label: enabledModels[i].displayName,
              subtitle: enabledModels[i].modelId != enabledModels[i].displayName
                  ? enabledModels[i].modelId
                  : null,
              dividerBefore: i == 0,
              isSelected: selectedTitleModel?.id == enabledModels[i].id,
            ),
        ],
      );
      if (picked == null) return;
      await ref
          .read(titleModelConfigIdProvider.notifier)
          .select(picked == '__follow__' ? null : picked);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingsCard(
          title: l10n.appearanceTitle,
          child: SizedBox(
            width: double.infinity,
            child: CupertinoSlidingSegmentedControl<AppThemeMode>(
              groupValue: settings.themeMode,
              onValueChanged: (value) {
                if (value != null) notifier.setThemeMode(value);
              },
              children: {
                AppThemeMode.system: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(l10n.themeSystem),
                ),
                AppThemeMode.light: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(l10n.themeLight),
                ),
                AppThemeMode.dark: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(l10n.themeDark),
                ),
              },
            ),
          ),
        ),
        const SizedBox(height: 14),
        _SettingsCard(
          title: l10n.languageTitle,
          child: SizedBox(
            width: double.infinity,
            child: CupertinoSlidingSegmentedControl<String>(
              groupValue: settings.localeCode ?? 'system',
              onValueChanged: (value) {
                if (value == null) return;
                notifier.setLocaleCode(value == 'system' ? null : value);
              },
              children: {
                'system': Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(l10n.languageSystem),
                ),
                'zh': Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(l10n.languageZh),
                ),
                'en': Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(l10n.languageEn),
                ),
              },
            ),
          ),
        ),
        const SizedBox(height: 14),
        _SettingsCard(
          title: l10n.inputBehaviorTitle,
          child: Column(
            children: [
              if (!PlatformUtils.isMobile) ...[
                _SwitchRow(
                  title: l10n.sendWithEnterTitle,
                  subtitle: l10n.sendWithEnterSubtitle,
                  value: settings.sendWithEnter,
                  onChanged: notifier.setSendWithEnter,
                ),
                Container(
                  height: 0.6,
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  color: tokens.borderSubtle,
                ),
              ],
              _SwitchRow(
                title: l10n.autoCollapseThinkingTitle,
                subtitle: l10n.autoCollapseThinkingSubtitle,
                value: settings.autoCollapseThinking,
                onChanged: notifier.setAutoCollapseThinking,
              ),
              Container(
                height: 0.6,
                margin: const EdgeInsets.symmetric(vertical: 12),
                color: tokens.borderSubtle,
              ),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.titleModelTitle,
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.titleModelSubtitle,
                          style: TextStyle(
                            color: tokens.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      key: titleModelBtnKey,
                      behavior: HitTestBehavior.opaque,
                      onTap: handlePickTitleModel,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 196),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.surfaceSecondary,
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusSm,
                          ),
                          border: Border.all(
                            color: tokens.borderSubtle,
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                selectedTitleModel?.displayName ??
                                    l10n.titleModelFollowCurrent,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Icon(
                              CupertinoIcons.chevron_down,
                              size: 11.5,
                              color: tokens.textTertiary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 关于与 GitHub Releases 自动更新面板（直连 GitHub，无需手动配置地址）
class _AboutSettingsPanel extends HookConsumerWidget {
  const _AboutSettingsPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final updateState = ref.watch(appUpdateControllerProvider);
    final updateService = ref.watch(appUpdateServiceProvider);

    final versionFuture = useMemoized(() async {
      try {
        final info = await PackageInfo.fromPlatform();
        return '${info.version} (${info.buildNumber})';
      } catch (_) {
        return '2.0.0';
      }
    });
    final versionSnap = useFuture(versionFuture);

    Future<void> handleCheckUpdate() async {
      final info = await ref.read(appUpdateControllerProvider.notifier).check();
      if (!context.mounted) return;
      final latestState = ref.read(appUpdateControllerProvider);
      if (latestState.status == UpdateStatus.error) {
        GomaoToast.show(
          context,
          latestState.errorMessage ?? '检查更新失败',
          isError: true,
        );
      } else if (info != null && info.hasUpdate) {
        await showAppUpdateDialog(context);
      } else if (info != null) {
        GomaoToast.show(
          context,
          l10n.updateUpToDate(info.currentVersion.toString()),
          icon: CupertinoIcons.checkmark_circle_fill,
        );
      }
    }

    final isChecking = updateState.status == UpdateStatus.checking;
    final repoSlug = '${updateService.repoOwner}/${updateService.repoName}';

    return _SettingsCard(
      title: l10n.settingsGroupAbout,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                l10n.versionLabel,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
              const Spacer(),
              Text(
                versionSnap.data ?? '2.0.0',
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 13.5,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
          Container(
            height: 0.6,
            margin: const EdgeInsets.symmetric(vertical: 12),
            color: tokens.borderSubtle,
          ),
          Row(
            children: [
              Text(
                l10n.githubRepoLabel,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
              const Spacer(),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () async {
                    final uri = Uri.tryParse(updateService.repositoryUrl);
                    if (uri != null) {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        repoSlug,
                        style: TextStyle(
                          color: tokens.accent,
                          fontSize: 13.5,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        CupertinoIcons.arrow_up_right_square,
                        size: 13.5,
                        color: tokens.accent,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: CupertinoButton.tinted(
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              onPressed: isChecking ? null : handleCheckUpdate,
              child: isChecking
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CupertinoActivityIndicator(radius: 7),
                        const SizedBox(width: 8),
                        Text(l10n.updateChecking),
                      ],
                    )
                  : Text(l10n.checkForUpdates),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: tokens.border, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: tokens.textPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12.5,
                  height: 1.4,
                  decoration: TextDecoration.none,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        CupertinoSwitch(
          value: value,
          activeTrackColor: tokens.accent,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

IconData _sectionIcon(SettingsSection section) {
  return switch (section) {
    SettingsSection.general => CupertinoIcons.slider_horizontal_3,
    SettingsSection.providers => CupertinoIcons.cube_box,
    SettingsSection.assistants => CupertinoIcons.person_2,
    SettingsSection.tools => CupertinoIcons.wrench,
    SettingsSection.data => CupertinoIcons.tray_full,
    SettingsSection.about => CupertinoIcons.info_circle,
  };
}

String _sectionTitle(BuildContext context, SettingsSection section) {
  final l10n = context.l10n;
  return switch (section) {
    SettingsSection.general => l10n.settingsGroupGeneral,
    SettingsSection.providers => l10n.settingsGroupProviders,
    SettingsSection.assistants => l10n.settingsGroupAssistants,
    SettingsSection.tools => l10n.settingsGroupTools,
    SettingsSection.data => l10n.settingsGroupData,
    SettingsSection.about => l10n.settingsGroupAbout,
  };
}
