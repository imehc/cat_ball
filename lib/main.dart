import 'package:chatgpt/states/settings_state.dart';
import 'package:flutter/material.dart';

import 'package:flutter_tiktoken/flutter_tiktoken.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'injection.dart';
import 'intl.dart';
import 'router.dart';
import 'theme.dart';
import 'utils.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await TiktokenDataProcessCenter().initata();
  await setupDatabse();
  await chatgpt.loadConfig();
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
      title: 'ChatGPT',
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
