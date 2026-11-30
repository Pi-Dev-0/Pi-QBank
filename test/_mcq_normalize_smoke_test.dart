
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/mcq_test_page.dart';

void main() {
  testWidgets('AI A-D options render like cloud numeric options',
      (tester) async {
    const aiResponse = '''
{"questions":[{"question":"AI MCQ?","options":{"A":"first","B":"second","C":"third","D":"fourth"},"correct_answer":"B"}]}
''';

    await tester.pumpWidget(
      MaterialApp(
        home: MCQTestPage(
          numberOfQuestions: 1,
          testTimeInMinutes: 1,
          aiResponse: aiResponse,
          language: 'Bangla',
          showAllQuestions: true,
          liveExamOptions: true,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('AI MCQ?'), findsOneWidget);
    expect(find.text('ক'), findsOneWidget);
    expect(find.text('খ'), findsOneWidget);
    expect(find.text('গ'), findsOneWidget);
    expect(find.text('ঘ'), findsOneWidget);
    expect(find.text('A'), findsNothing);

    // Dispose the page so its periodic timer is cancelled before the test ends.
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
  });
}
