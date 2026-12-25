import 'package:cat_ball/features/chat/presentation/chat_workspace_page.dart';
import 'package:cat_ball/features/settings/presentation/settings_page.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:go_router/go_router.dart';

/// 构建 Gomao（戈矛）声明式路由实例
///
/// 采用工厂函数按应用实例创建独立 [GoRouter]，避免全局可变路由单例造成多实例或测试间状态污染；
/// 移动端与桌面端共用同一套语义化路由表，由各页面自身基于响应式断点自适应布局。
GoRouter createAppRouter({String initialLocation = '/'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/',
        name: 'workspace',
        pageBuilder: (context, state) =>
            const CupertinoPage<void>(child: ChatWorkspacePage()),
      ),
      GoRoute(
        path: '/settings',
        name: 'settings',
        pageBuilder: (context, state) {
          final rawSection = state.uri.queryParameters['section'];
          final initialSection = SettingsSection.values.firstWhere(
            (s) => s.name == rawSection,
            orElse: () => SettingsSection.general,
          );
          return CupertinoPage<void>(
            child: SettingsPage(initialSection: initialSection),
          );
        },
      ),
    ],
  );
}
