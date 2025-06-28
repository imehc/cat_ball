import 'package:flutter/material.dart';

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
  runApp(const ProviderScope(
    child: MyApp(),
  ));
}

class MyApp extends HookConsumerWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingStateProvider).valueOrNull;
    final themeMode = settings?.appTheme ?? ThemeMode.system;
    
    // 根据主题模式设置系统UI样式
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final brightness = _getBrightness(themeMode, context);
      setSystemUIOverlayStyle(brightness);
    });
    
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: '猫球',
      theme: lightThemeData,
      darkTheme: darkThemeData,
      themeMode: themeMode,
      localizationsDelegates: AppIntl.localizationsDelegates,
      supportedLocales: AppIntl.supportedLocales,
      locale: settings?.locale,
      routerConfig: router,
    );
  }
  
  Brightness _getBrightness(ThemeMode themeMode, BuildContext context) {
    switch (themeMode) {
      case ThemeMode.light:
        return Brightness.light;
      case ThemeMode.dark:
        return Brightness.dark;
      case ThemeMode.system:
        return MediaQuery.platformBrightnessOf(context);
    }
  }
}
