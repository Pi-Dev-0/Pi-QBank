import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/widgets/ai_markdown_view.dart';

Widget _harness(String text) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AiMarkdownView(text: text),
        ),
      ),
    );

Finder rendersText(String fragment) => find.byWidgetPredicate(
      (widget) => widget is SelectableText &&
          (widget.textSpan?.toPlainText() ?? widget.data ?? '')
              .contains(fragment),
);

void main() {
  testWidgets('pipe tables are rendered as a real table, not raw pipes', (
    tester,
  ) async {
    const markdown = '''
2. Comparison Table

| Feature | Real Numbers | Complex Numbers |
|:--- | ---:|
| Basic Form | x | x + a * bi |
| Square Roots | Negative has no root | Negative has a root |
''';

    await tester.pumpWidget(_harness(markdown));

    expect(find.byType(Table), findsOneWidget);
    expect(rendersText('Feature'), findsWidgets);
    expect(rendersText('Complex Numbers'), findsWidgets);
    expect(rendersText('x + a * bi'), findsWidgets);
    expect(rendersText('| Feature |'), findsNothing);
  });

  testWidgets('horizontal rules become divider lines', (tester) async {
    await tester.pumpWidget(_harness('First paragraph.\n\n---\n\nSecond.'));

    final dividers = find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).gradient != null,
    );
    expect(dividers, findsOneWidget);
    expect(rendersText('---'), findsNothing);
  });

  testWidgets('deep headings and block quotes are styled blocks', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness('#### A. Number line\n> A quote line\n\n- first\n- second'),
    );

    expect(rendersText('A. Number line'), findsWidgets);
    expect(rendersText('A quote line'), findsWidgets);
    expect(rendersText('####'), findsNothing);
    expect(rendersText('first'), findsWidgets);
  });

  testWidgets('math and malformed mathbb survive inside a table cell', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        '| Set | Form |\n|---|---|\n| Real | \\(mathbb(R)\\) |\n| Ratio | \\frac{a}{b} |',
      ),
    );

    expect(find.byType(Table), findsOneWidget);
    expect(rendersText('mathbb'), findsNothing);
    expect(rendersText('R'), findsWidgets);
    expect(
      find.byKey(const ValueKey('math-fraction-rule')),
      findsOneWidget,
      reason: 'the fraction in the cell is still typeset',
    );
  });
}
