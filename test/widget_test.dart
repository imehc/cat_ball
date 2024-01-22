import 'package:cat_ball/intl.dart';
import 'package:cat_ball/widgets/chat_gpt_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openai_api/openai_api.dart';

void main() {
  testWidgets('GptModel Dropdown', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    const dropdown = GptModel(
      active: null,
    );
    await tester.pumpWidget(const MaterialApp(
      supportedLocales: AppIntl.supportedLocales,
      localizationsDelegates: AppIntl.localizationsDelegates,
      home: Scaffold(
        body: SizedBox(
          height: 32,
          child: dropdown,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('GPT-3.5'), findsOneWidget);
    expect(find.byType(DropdownMenuItem<String>), findsWidgets);
  });

  testWidgets('GptModel value', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    const dropdown = GptModel(
      active: Models.gpt4,
    );
    await tester.pumpWidget(const MaterialApp(
      supportedLocales: AppIntl.supportedLocales,
      localizationsDelegates: AppIntl.localizationsDelegates,
      home: Scaffold(
        body: SizedBox(
          height: 32,
          child: dropdown,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('GPT-3.5'), findsNothing);
    expect(find.byType(DropdownMenuItem<String>), findsNothing);
    expect(find.text('GPT-4'), findsOneWidget);
  });
}
