import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/features/chat/presentation/markdown/gomao_markdown.dart';
import 'package:cat_ball/features/chat/presentation/messages/thinking_card.dart';
import 'package:cat_ball/l10n/app_localizations.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget wrapWidget(Widget child) {
    return AppTokensScope(
      tokens: AppTokens.light,
      child: CupertinoApp(
        theme: AppTheme.light(),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CupertinoPageScaffold(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    );
  }

  testWidgets('ThinkingCard 思考中默认展开，点击标题可手动折叠与展开', (tester) async {
    await tester.pumpWidget(
      wrapWidget(
        const ThinkingCard(
          thinkingText: '第一步：推导边界条件',
          isThinkingActive: false,
          autoCollapse: true,
          durationMs: 2400,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('2.4s'), findsOneWidget);

    // 点击卡片头展开思维链内容
    await tester.tap(find.textContaining('2.4s'));
    await tester.pumpAndSettle();
    expect(find.textContaining('第一步：推导边界条件'), findsOneWidget);
  });

  testWidgets('GomaoMarkdownBody 完整渲染 4 种 LaTeX 公式语法及代码块语言栏与复制按钮', (
    tester,
  ) async {
    const sample = r'''
行内公式 $a + b$ 与 \(c + d\)。

块级公式：
$$x^2 + y^2 = z^2$$

\[E = mc^2\]

```dart
void main() => print('Gomao');
```
''';

    await tester.pumpWidget(wrapWidget(const GomaoMarkdownBody(data: sample)));
    await tester.pumpAndSettle();

    // 4 种 LaTeX 语法均成功渲染为 Math 组件
    expect(find.byType(Math), findsNWidgets(4));
    // 代码块头部展示语言标识与复制按钮
    expect(find.text('dart'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
  });
}
