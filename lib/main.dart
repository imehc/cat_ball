import 'package:flutter/material.dart';

import 'package:flutter_tiktoken/flutter_tiktoken.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:localstorage/localstorage.dart';

import 'injection.dart';
import 'intl.dart';
import 'router.dart';
import 'states/settings_state.dart';
import 'theme.dart';
import 'utils.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 启动页 显示通知栏，待验证
  // SystemChrome.setEnabledSystemUIMode(
  //   SystemUiMode.manual,
  //   overlays: [SystemUiOverlay.bottom, SystemUiOverlay.top],
  // );
  await TiktokenDataProcessCenter().initata();
  await initLocalStorage();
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
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: '猫球',
      theme: lightThemeData,
      darkTheme: darkThemeData,
      themeMode: settings?.appTheme,
      localizationsDelegates: AppIntl.localizationsDelegates,
      supportedLocales: AppIntl.supportedLocales,
      locale: settings?.locale,
      routerConfig: router,
    );
  }
}
