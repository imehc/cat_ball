import 'package:cat_ball/intl.dart';
import 'package:cat_ball/widgets/chat_gpt_model.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('GptModel Selector', (WidgetTester tester) async {
    const selector = GptModel(
      active: null,
    );
    await tester.pumpWidget(const CupertinoApp(
      supportedLocales: AppIntl.supportedLocales,
      localizationsDelegates: AppIntl.localizationsDelegates,
      home: CupertinoPageScaffold(
        child: SizedBox(
          height: 48,
          child: selector,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Kimi-1.8'), findsOneWidget);
    expect(find.byType(CupertinoButton), findsOneWidget);

    await tester.tap(find.byType(CupertinoButton));
    await tester.pumpAndSettle();
    expect(find.text('GPT-3.5'), findsOneWidget);
    expect(find.text('GPT-4'), findsOneWidget);
  });

  testWidgets('GptModel value', (WidgetTester tester) async {
    const selector = GptModel(
      active: 'gpt-4',
    );
    await tester.pumpWidget(const CupertinoApp(
      supportedLocales: AppIntl.supportedLocales,
      localizationsDelegates: AppIntl.localizationsDelegates,
      home: CupertinoPageScaffold(
        child: SizedBox(
          height: 48,
          child: selector,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Kimi-1.8'), findsNothing);
    expect(find.byType(CupertinoButton), findsNothing);
    expect(find.text('GPT-4'), findsOneWidget);
  });
}
