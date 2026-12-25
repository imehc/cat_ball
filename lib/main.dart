import 'package:cat_ball/app/app.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Gomao（戈矛）应用启动入口
///
/// 按顺序完成：绑定初始化 -> 全局未捕获异常日志兜底 -> 桌面窗口/移动端系统栏初始化
/// -> `SharedPreferences` 预加载 -> 注入 `ProviderScope` 启动根组件。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 兜底捕获 Flutter 框架与异步未处理异常，统一输出脱敏日志
  FlutterError.onError = (details) {
    AppLogger.error('Flutter 框架未捕获异常', details.exception, details.stack);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    AppLogger.error('异步未捕获异常', error, stack);
    return true;
  };

  PlatformUtils.initMobileSystemUI();
  await PlatformUtils.initDesktopWindow();

  final sharedPreferences = await SharedPreferences.getInstance();

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(sharedPreferences),
      ],
      child: const GomaoApp(),
    ),
  );
}
