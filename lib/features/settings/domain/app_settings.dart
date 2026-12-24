import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'app_settings.freezed.dart';
part 'app_settings.g.dart';

/// 应用全局 UI 与交互设置不可变状态模型
@freezed
abstract class AppSettings with _$AppSettings {
  const factory AppSettings({
    /// 外观主题模式（跟随系统 / 浅色 / 深色）
    @Default(AppThemeMode.system) AppThemeMode themeMode,

    /// 界面语言代码（`null` 表示跟随系统，`'zh'` 或 `'en'`）
    String? localeCode,

    /// 桌面端侧边栏当前宽度
    @Default(264.0) double sidebarWidth,

    /// 桌面端侧边栏是否折叠
    @Default(false) bool sidebarCollapsed,

    /// 桌面端是否按 Enter 直接发送（关闭时 Enter 换行，Ctrl/Cmd+Enter 发送）
    @Default(true) bool sendWithEnter,

    /// 深度思考完成后是否自动折叠思考卡片
    @Default(true) bool autoCollapseThinking,
  }) = _AppSettings;

  const AppSettings._();

  /// 将语言代码转换为 Flutter [Locale]；为 `null` 时跟随系统语言
  Locale? get locale => localeCode == null ? null : Locale(localeCode!);
}

/// 应用全局设置状态管理器
///
/// 同步读取与持久化 [PreferencesStorage]，并在主题变化时同步更新移动端系统栏样式。
@Riverpod(keepAlive: true)
class AppSettingsNotifier extends _$AppSettingsNotifier {
  @override
  AppSettings build() {
    final prefs = ref.watch(preferencesStorageProvider);
    final rawIndex = prefs.themeModeIndex;
    final themeMode = rawIndex >= 0 && rawIndex < AppThemeMode.values.length
        ? AppThemeMode.values[rawIndex]
        : AppThemeMode.system;

    return AppSettings(
      themeMode: themeMode,
      localeCode: prefs.localeCode,
      sidebarWidth: prefs.sidebarWidth,
      sidebarCollapsed: prefs.sidebarCollapsed,
      sendWithEnter: prefs.sendWithEnter,
      autoCollapseThinking: prefs.autoCollapseThinking,
    );
  }

  /// 切换外观主题模式
  Future<void> setThemeMode(AppThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    await ref.read(preferencesStorageProvider).setThemeModeIndex(mode.index);
    if (mode != AppThemeMode.system) {
      PlatformUtils.applySystemUIOverlayStyle(
        mode == AppThemeMode.dark ? Brightness.dark : Brightness.light,
      );
    }
  }

  /// 切换界面语言（传入 `null` 恢复跟随系统）
  Future<void> setLocaleCode(String? code) async {
    state = state.copyWith(localeCode: code);
    await ref.read(preferencesStorageProvider).setLocaleCode(code);
  }

  /// 切换桌面端侧边栏展开/折叠状态
  Future<void> toggleSidebarCollapsed() async {
    final next = !state.sidebarCollapsed;
    state = state.copyWith(sidebarCollapsed: next);
    await ref.read(preferencesStorageProvider).setSidebarCollapsed(next);
  }

  /// 更新桌面端侧边栏宽度（拖拽结束后持久化）
  Future<void> setSidebarWidth(double width) async {
    final clamped = width.clamp(220.0, 360.0);
    state = state.copyWith(sidebarWidth: clamped);
    await ref.read(preferencesStorageProvider).setSidebarWidth(clamped);
  }

  /// 切换桌面端回车键发送偏好
  Future<void> setSendWithEnter(bool enabled) async {
    state = state.copyWith(sendWithEnter: enabled);
    await ref.read(preferencesStorageProvider).setSendWithEnter(enabled);
  }

  /// 切换思考完成后自动折叠开关
  Future<void> setAutoCollapseThinking(bool enabled) async {
    state = state.copyWith(autoCollapseThinking: enabled);
    await ref.read(preferencesStorageProvider).setAutoCollapseThinking(enabled);
  }
}

/// 对话标题生成模型偏好（`null` 表示跟随当前对话模型）
class TitleModelConfigIdNotifier extends Notifier<String?> {
  @override
  String? build() {
    return ref.watch(preferencesStorageProvider).titleModelConfigId;
  }

  Future<void> select(String? modelConfigId) async {
    final normalized = modelConfigId?.trim();
    state = (normalized == null || normalized.isEmpty) ? null : normalized;
    await ref
        .read(preferencesStorageProvider)
        .setTitleModelConfigId(state);
  }
}

final titleModelConfigIdProvider =
    NotifierProvider<TitleModelConfigIdNotifier, String?>(
      TitleModelConfigIdNotifier.new,
    );
