import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../injection.dart';
import '../env/env.dart';
import '../theme.dart';
import '../utils.dart';
part 'settings_state.freezed.dart';
part 'settings_state.g.dart';

@freezed
abstract class Settings with _$Settings {
  const factory Settings({
    String? apiKey,
    String? baseUrl,
    @Default(AppThemeMode.system) AppThemeMode appTheme,
    Locale? locale,
  }) = _Settings;

  static Future<Settings> load() async {
    final apiKey =
        localStorage.getItem<String>(SettingKey.apiKey.name) ?? Env.apiKey;
    final baseUrl =
        localStorage.getItem<String>(SettingKey.baseUrl.name) ?? Env.baseUrl;
    final appThemeIndex = localStorage.getItem<int>(SettingKey.appTheme.name);
    final appTheme = appThemeIndex ?? AppThemeMode.system.index;
    final locale = localStorage.getItem<String?>(SettingKey.locale.name);

    return Settings(
      apiKey: apiKey,
      baseUrl: baseUrl,
      appTheme: AppThemeMode.values[appTheme],
      locale: locale == null ? null : Locale(locale),
    );
  }
}

@riverpod
class SettingState extends _$SettingState {
  @override
  FutureOr<Settings> build() async {
    return Settings.load();
  }

  Future<void> setApiKey(String? apiKey) async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() async {
      await localStorage.setItem(SettingKey.apiKey.name, apiKey);
      final settings = state.valueOrNull ?? const Settings();
      chatService.loadConfig();
      return settings.copyWith(apiKey: apiKey);
    });
  }

  Future<void> setBaseUrl(String? baseUrl) async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() async {
      await localStorage.setItem(SettingKey.baseUrl.name, baseUrl);
      final settings = state.valueOrNull ?? const Settings();
      chatService.loadConfig();
      return settings.copyWith(baseUrl: baseUrl);
    });
  }

  Future<void> setAppTheme(AppThemeMode theme) async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() async {
      await localStorage.setItem(SettingKey.appTheme.name, theme.index);
      final settings = state.valueOrNull ?? const Settings();
      chatService.loadConfig();

      // 更新系统UI样式
      final brightness = _getBrightness(theme);
      setSystemUIOverlayStyle(brightness);

      return settings.copyWith(appTheme: theme);
    });
  }

  Future<void> setLocale(Locale? locale) async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() async {
      if (locale == null) {
        await localStorage.removeItem(SettingKey.locale.name);
      } else {
        await localStorage.setItem(SettingKey.locale.name, locale.languageCode);
      }
      final settings = state.valueOrNull ?? const Settings();
      chatService.loadConfig();
      return settings.copyWith(locale: locale);
    });
  }

  Brightness _getBrightness(AppThemeMode themeMode) {
    switch (themeMode) {
      case AppThemeMode.light:
        return Brightness.light;
      case AppThemeMode.dark:
        return Brightness.dark;
      case AppThemeMode.system:
        // 对于系统主题，我们使用默认的亮色主题
        // 实际的主题切换会在MyApp中处理
        return Brightness.light;
    }
  }
}

enum SettingKey {
  apiKey,
  baseUrl,
  appTheme,
  locale,
}

@freezed
class SettingItem with _$SettingItem {
  const factory SettingItem({
    required SettingKey key,
    required String title,
    String? subtitle,
    dynamic value,
    @Default(false) bool multiline,
    required String hint,
  }) = _SettingItem;
}
