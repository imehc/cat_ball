import 'package:flutter/material.dart';
import 'package:flutter_tiktoken/flutter_tiktoken.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'injection.dart';
import 'router.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await TiktokenDataProcessCenter().initata();
  await setupDatabse();
  await chatgpt.loadConfig();
  runApp(const ProviderScope(
    child: MyApp(),
  ));
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      title: 'ChatGPT',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
    );
    // return MaterialApp(
    //   title: 'ChatGPT',
    //   debugShowCheckedModeBanner: false,
    //   theme: ThemeData(
    //     // colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
    //     // primarySwatch: Colors.blue,
    //     useMaterial3: true,
    //   ),
    //   home: const ChatScreen(),
    // );
  }
}
