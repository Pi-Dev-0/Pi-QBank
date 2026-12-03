import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/json_to_test_maker_page.dart';

void main() {
  const badJson =
    '{"topic":"T","questions":[{"question":"Q1","answer":"A",}]}';
const validJson =
    '{"topic":"T","questions":[{"question":"Q1","options":{"1":"A","2":"B"},"correct_answer":"1"}]}';

  Future<TextField> pasteJson(WidgetTester tester, String text) async {
    final finder = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          (widget.decoration?.hintText ?? '').contains('Paste the JSON'),
    );
    await tester.enterText(finder, text);
    await tester.pump();
    return tester.widget<TextField>(finder);
  }

  testWidgets('invalid JSON shows the error location and a highlight action',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: JsonToTestMakerPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    final field = await pasteJson(tester, badJson);

    expect(find.textContaining('Invalid JSON'), findsWidgets);
    expect(find.textContaining('line 1, column'), findsOneWidget);
    expect(field.decoration!.enabledBorder, isA<OutlineInputBorder>());
    expect(
      (field.decoration!.enabledBorder! as OutlineInputBorder)
          .borderSide
          .color,
      isNot(equals(Colors.grey.shade300)),
    );

    final highlight = find.text('Highlight');
    expect(highlight, findsOneWidget);
    await tester.ensureVisible(highlight);
    await tester.tap(highlight);
    await tester.pump();

    final updated = tester.widget<TextField>(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            (widget.decoration?.hintText ?? '').contains('Paste the JSON'),
      ),
    );
    expect(updated.controller!.selection.isCollapsed, isFalse);
    expect(updated.controller!.selection.start, greaterThan(0));
  });

  testWidgets('valid JSON clears the error markers', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: JsonToTestMakerPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    await pasteJson(tester, badJson);
    expect(find.text('Highlight'), findsOneWidget);

    await pasteJson(tester, validJson);

    expect(find.textContaining('Valid JSON'), findsOneWidget);
    expect(find.text('Highlight'), findsNothing);
  });
}
