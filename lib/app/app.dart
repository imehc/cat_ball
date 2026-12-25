import 'package:cat_ball/app/router.dart';
import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/settings/domain/app_settings.dart';
import 'package:cat_ball/l10n/app_localizations.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// Gomao（戈矛）应用根组件
///
/// 负责响应全局设置变化（浅色/深色/跟随系统主题、中文/英文/跟随系统语言），
/// 注入 [AppTokensScope] 设计令牌并同步移动端系统状态栏样式。
class GomaoApp extends HookConsumerWidget {
  const GomaoApp({super.key, this.router});

  /// 可选外部注入的路由实例（便于 Widget 测试按需指定初始路径与隔离状态）
  final GoRouter? router;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeRouter = useMemoized(() => router ?? createAppRouter(), [
      router,
    ]);
    useEffect(() {
      if (router != null) return null;
      return activeRouter.dispose;
    }, [activeRouter, router]);

    final settings = ref.watch(appSettingsProvider);
    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    final brightness = AppTheme.resolveBrightness(
      settings.themeMode,
      platformBrightness,
    );
    final isDark = brightness == Brightness.dark;
    final tokens = isDark ? AppTokens.dark : AppTokens.light;
    final theme = isDark ? AppTheme.dark() : AppTheme.light();

    // 同步移动端状态栏/导航栏图标亮度
    WidgetsBinding.instance.addPostFrameCallback((_) {
      PlatformUtils.applySystemUIOverlayStyle(brightness);
    });

    return AppTokensScope(
      tokens: tokens,
      child: CupertinoApp.router(
        debugShowCheckedModeBanner: false,
        onGenerateTitle: (ctx) {
          final appName = AppLocalizations.of(ctx)?.appName ?? 'Gomao';
          PlatformUtils.setDesktopWindowTitle(appName);
          return appName;
        },
        theme: theme,
        locale: settings.locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: activeRouter,
      ),
    );
  }
}
