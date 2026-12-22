import 'package:cupertino_ui/cupertino_ui.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'injection.dart';
import 'intl.dart';
import 'router.dart';
import 'states/settings_state.dart';
import 'theme.dart';
import 'utils.dart';
import 'services/local_store.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 初始化系统UI设置
  initSystemUI();

  await LocalStoreService.init();
  await setupDatabse();
  await chatService.loadConfig();
  initWindow();
  runApp(const ProviderScope(child: MyApp()));
}

class MyApp extends HookConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingStateProvider).valueOrNull;
    final themeMode = settings?.appTheme ?? AppThemeMode.system;
    final brightness = _getBrightness(themeMode, context);
    final theme = brightness == Brightness.dark
        ? darkThemeData
        : lightThemeData;

    // 根据主题模式设置系统UI样式
    WidgetsBinding.instance.addPostFrameCallback((_) {
      setSystemUIOverlayStyle(brightness);
    });

    return CupertinoApp.router(
      debugShowCheckedModeBanner: false,
      title: '猫球',
      theme: theme,
      localizationsDelegates: AppIntl.localizationsDelegates,
      supportedLocales: AppIntl.supportedLocales,
      locale: settings?.locale,
      routerConfig: router,
    );
  }

  Brightness _getBrightness(AppThemeMode themeMode, BuildContext context) {
    switch (themeMode) {
      case AppThemeMode.light:
        return Brightness.light;
      case AppThemeMode.dark:
        return Brightness.dark;
      case AppThemeMode.system:
        return MediaQuery.platformBrightnessOf(context);
    }
  }
}
