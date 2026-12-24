import 'package:cat_ball/app/app.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/storage/secure_storage.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/chat/presentation/composer/chat_composer.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/shared/widgets/desktop_title_bar.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppDatabase db;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'gomao_locale_code': 'zh'});
    prefs = await SharedPreferences.getInstance();
    db = AppDatabase.inMemory();
  });

  Widget buildTestApp() {
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
        secureKeyStorageProvider.overrideWithValue(InMemorySecureKeyStorage()),
      ],
      child: const GomaoApp(),
    );
  }

  /// 卸载组件树并推进虚拟时钟以消化 Drift `StreamQueryStore.markAsClosed` 的零延迟清理计时器
  Future<void> unmountAndDrain(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(() => db.close());
  }

  testWidgets('宽屏桌面布局展示常驻侧边栏与工作区入口，并可以桌面模态窗打开设置切换语言', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildTestApp());
    await tester.pumpAndSettle();

    expect(find.text('尚未配置模型'), findsOneWidget);
    expect(find.text('新建对话'), findsOneWidget);
    expect(find.text('工作区'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);

    // 打开设置模态窗并验证左右分栏设置项显示
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    expect(find.text('通用'), findsOneWidget);
    expect(find.text('服务商与模型'), findsOneWidget);
    expect(find.text('MCP 与 Skills'), findsOneWidget);

    // 切换语言为 English，界面文案应即时响应更新
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();

    expect(find.text('General'), findsOneWidget);
    expect(find.text('Providers & Models'), findsOneWidget);
    expect(find.text('MCP & Skills'), findsOneWidget);

    await unmountAndDrain(tester);
  });

  testWidgets('紧凑移动布局隐藏侧边栏，通过顶栏按钮滑出抽屉', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(buildTestApp());
    await tester.pumpAndSettle();

    expect(find.text('尚未配置模型'), findsOneWidget);
    expect(
      find.byType(
        PlatformUtils.isDesktop ? DesktopTitleBar : CupertinoNavigationBar,
      ),
      findsOneWidget,
    );

    // 点击导航栏左侧图标打开抽屉
    await tester.tap(find.byIcon(CupertinoIcons.sidebar_left));
    await tester.pumpAndSettle();

    expect(find.text('新建对话'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);

    await unmountAndDrain(tester);
  });

  testWidgets('360px 窄屏手机下输入框含 MCP/联网/长模型名无溢出，且支持左边缘右滑拉出抽屉', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 预置长名模型与已启用 MCP 服务，检验 360px 紧凑屏下输入栏不发生 RenderFlex 溢出
    final seedContainer = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
        secureKeyStorageProvider.overrideWithValue(InMemorySecureKeyStorage()),
      ],
    );
    await tester.runAsync(() async {
      final ps = seedContainer.read(providerServiceProvider);
      final pid = await ps.saveProvider(
        name: 'OpenAI',
        protocolType: LlmProtocolType.openaiChat,
        baseUrl: 'https://api.openai.com/v1',
        apiKey: 'sk-test',
      );
      await ps.saveModel(
        providerId: pid,
        modelId: 'claude-opus-5-5-very-long-preview-name',
        displayName: 'Claude Opus 5.5 Ultra Long Model Name',
        supportsTools: true,
        supportsWebSearch: true,
        isDefault: true,
      );
      await seedContainer
          .read(mcpServersProvider.notifier)
          .upsert(
            const McpServerConfig(
              id: 'mcp-1',
              name: 'figma-mcp',
              transportType: McpTransportType.streamableHttp,
              url: 'https://mcp.example.com',
              enabled: true,
            ),
          );
    });
    seedContainer.dispose();

    await tester.pumpWidget(buildTestApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 验证输入框已渲染且无任何布局溢出异常
    expect(tester.takeException(), isNull);
    expect(find.byType(ChatComposer), findsOneWidget);

    // 从屏幕最左边缘向右滑动拉出侧边栏抽屉
    await tester.flingFrom(const Offset(6, 360), const Offset(220, 0), 800);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('设置'), findsOneWidget);

    await unmountAndDrain(tester);
  });
}
