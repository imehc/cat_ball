import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../app/theme/app_breakpoints.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/database/database_providers.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../../shared/widgets/desktop_title_bar.dart';
import '../../../shared/widgets/gomao_toast.dart';
import '../../assistants/presentation/assistants_settings_view.dart';
import '../../providers/presentation/providers_settings_view.dart';
import '../../tools/presentation/tools_settings_view.dart';
import '../../update/application/app_update_service.dart';
import '../../update/domain/app_update_info.dart';
import '../../update/presentation/update_dialog.dart';
import '../domain/app_settings.dart';
import 'data_sync_settings_view.dart';

/// 设置中心分组枚举
enum SettingsSection { general, providers, assistants, tools, data, about }

/// 自适应设置中心页面
///
/// 彻底替代旧版 400×400 小弹窗，按窗口可用宽度自动切换两套原生交互形态：
/// - **宽屏/桌面端（`>= 820px`）**：左侧分类导航栏 + 右侧限宽表单详情区；
/// - **紧凑/移动端（`< 820px`）**：经典 iOS `CupertinoListSection.insetGrouped` 分组列表，
///   点击分组项进入对应子页面，支持系统边缘右滑返回。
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
            return _DesktopSettingsLayout(
              selectedSection: selectedSection.value,
              onSelectSection: (section) => selectedSection.value = section,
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

/// 桌面端左右分栏设置布局
class _DesktopSettingsLayout extends StatelessWidget {
  const _DesktopSettingsLayout({
    required this.selectedSection,
    required this.onSelectSection,
  });

  final SettingsSection selectedSection;
  final ValueChanged<SettingsSection> onSelectSection;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;

    return Column(
      children: [
        DesktopTitleBar(
          reserveMacTrafficLightSpace: true,
          leading: CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            minimumSize: const Size(32, 32),
            onPressed: () => context.pop(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(CupertinoIcons.back, size: 17, color: tokens.accent),
                const SizedBox(width: 2),
                Text(
                  l10n.appName,
                  style: TextStyle(color: tokens.accent, fontSize: 14),
                ),
              ],
            ),
          ),
          center: Text(
            l10n.settingsTitle,
            style: TextStyle(
              color: tokens.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: Row(
            children: [
              // 左侧分类导航栏
              Container(
                width: 230,
                decoration: BoxDecoration(
                  color: tokens.sidebarBackground,
                  border: Border(
                    right: BorderSide(color: tokens.border, width: 0.6),
                  ),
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
              // 右侧限宽详情区
              Expanded(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppBreakpoints.maxSettingsContentWidth,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 28,
                        vertical: 24,
                      ),
                      child: _SettingsSectionContent(section: selectedSection),
                    ),
                  ),
                ),
              ),
            ],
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
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 38,
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 12),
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
                size: 16,
                color: selected ? tokens.accent : tokens.textSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _sectionTitle(context, section),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? tokens.textPrimary : tokens.textSecondary,
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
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

/// 通用与外观设置面板（主题、语言、输入行为、思考折叠偏好）
class _GeneralSettingsPanel extends ConsumerWidget {
  const _GeneralSettingsPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final tokens = context.tokens;
    final l10n = context.l10n;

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
        const SizedBox(height: 16),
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
        const SizedBox(height: 16),
        _SettingsCard(
          title: l10n.inputBehaviorTitle,
          child: Column(
            children: [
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
              _SwitchRow(
                title: l10n.autoCollapseThinkingTitle,
                subtitle: l10n.autoCollapseThinkingSubtitle,
                value: settings.autoCollapseThinking,
                onChanged: notifier.setAutoCollapseThinking,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 关于 Gomao（戈矛）与桌面端/安卓应用内更新面板
class _AboutSettingsPanel extends HookConsumerWidget {
  const _AboutSettingsPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final prefs = ref.watch(preferencesStorageProvider);
    final updateState = ref.watch(appUpdateControllerProvider);
    final mirrorCtrl = useTextEditingController(
      text: prefs.updateMirrorUrl ?? '',
    );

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
      await prefs.setUpdateMirrorUrl(mirrorCtrl.text);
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

    return _SettingsCard(
      title: '${l10n.appName} · Gomao',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.aboutDescription,
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 14,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                l10n.versionLabel,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const Spacer(),
              Text(
                versionSnap.data ?? '2.0.0',
                style: TextStyle(color: tokens.textSecondary, fontSize: 14),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            l10n.updateMirrorLabel,
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          CupertinoTextField(
            controller: mirrorCtrl,
            placeholder: l10n.updateMirrorHint,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            onSubmitted: (v) => prefs.setUpdateMirrorUrl(v),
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
              fontSize: 15,
              fontWeight: FontWeight.w600,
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
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12.5,
                  height: 1.4,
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
    SettingsSection.tools => CupertinoIcons.globe,
    SettingsSection.data => CupertinoIcons.cloud,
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
