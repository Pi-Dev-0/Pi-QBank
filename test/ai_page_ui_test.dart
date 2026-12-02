import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/ai_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('AIPage shows welcoming empty state and starter prompts', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AIPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Pi AI Study Assistant'), findsOneWidget);
    expect(find.text('Step-by-step math'), findsOneWidget);
    expect(find.text('Practice MCQs'), findsOneWidget);
    expect(find.text('Formula cheat sheet'), findsOneWidget);
    expect(find.text('Explain in Bangla'), findsOneWidget);

    // Tapping a quick template chip prefills the composer input.
    final chip = find.text('Explain concept');
    await tester.ensureVisible(chip);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(chip);
    await tester.pump();
    expect(find.text('Explain this concept simply: '), findsOneWidget);
  });

  testWidgets('AIPage toggles history view cleanly', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AIPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byTooltip('Chat History'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Start a new conversation'), findsOneWidget);
    expect(find.text('No saved chats yet'), findsOneWidget);
  });

  testWidgets('ChatMessage renders code blocks, markdown, and action bar', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ChatMessage(
            text: '# Heading\n* Bullet item\n```dart\nprint("hi");\n```',
            isUser: false,
            canSpeak: false,
            modelLabel: 'Gemini Test',
          ),
        ),
      ),
    );

    expect(find.text('Pi AI'), findsOneWidget);
    expect(find.text('Gemini Test'), findsOneWidget);
    expect(find.text('dart'), findsOneWidget);
    expect(find.text('print("hi");'), findsOneWidget);
    expect(find.text('Copy'), findsNWidgets(2)); // code copy + message copy
  });
}
