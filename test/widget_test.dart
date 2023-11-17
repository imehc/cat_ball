import 'package:chatgpt/intl.dart';
import 'package:chatgpt/models/session.dart';
import 'package:chatgpt/widgets/chat_gpt_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
    expect(find.byType(DropdownMenuItem<Model>), findsWidgets);
  });

  testWidgets('GptModel value', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    const dropdown = GptModel(
      active: Model.gpt4,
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
    expect(find.byType(DropdownMenuItem<Model>), findsNothing);
    expect(find.text('GPT-4'), findsOneWidget);
  });
}
