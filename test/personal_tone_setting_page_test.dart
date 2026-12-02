import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/personal_tone_setting_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: PersonalToneSettingPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('renders the redesigned sections and a live preview',
      (tester) async {
    await pumpPage(tester);

    expect(find.text('Make the AI feel like yours'), findsOneWidget);
    expect(find.textContaining('Quick start'), findsOneWidget);
    expect(find.textContaining('Personality details'), findsOneWidget);
    expect(find.textContaining('Custom traits'), findsOneWidget);
    expect(find.textContaining('Live preview'), findsOneWidget);
    expect(find.textContaining('You are a helpful AI assistant.'),
        findsOneWidget);
  });

  testWidgets('applying a preset fills the form and preview', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('Teacher').first);
    await tester.pump();

    expect(
      find.textContaining('Your name is Teacher.'),
      findsOneWidget,
    );
    expect(find.textContaining('Your role is Educator.'), findsOneWidget);
    expect(find.textContaining('Clarity: High.'), findsOneWidget);
    expect(find.textContaining('loaded — tap Save to activate'), findsOneWidget);
  });

  testWidgets('quick-add traits update the preview', (tester) async {
    await pumpPage(tester);

    final chip = find.widgetWithText(ActionChip, 'Empathy');
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pump();

    expect(find.textContaining('Empathy: High.'), findsOneWidget);
  });

  testWidgets('saving a preset persists serializable icon and color values',
      (tester) async {
    await pumpPage(tester);

    final saveButton = find.text('Save as preset').first;
    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pump();

    final dialogField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogField, 'Math Mentor');
    await tester.tap(find.byType(ChoiceChip).first);
    final colorSwatches = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
      ),
    );
    await tester.tap(colorSwatches.at(2));
    await tester.tap(find.widgetWithText(FilledButton, 'Save preset'));
    await tester.pump();

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList('custom_saved_presets');
    expect(saved, isNotNull);
    final decoded = jsonDecode(saved!.first) as Map<String, dynamic>;
    expect(decoded['name'], 'Math Mentor');
    expect(decoded['iconCodePoint'], isA<int>());
    expect(decoded['colorValue'], Color(0xFF0EA5E9).value);
  });

  testWidgets('loads a legacy preset with integer color safely',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'custom_saved_presets': [
        jsonEncode(<String, dynamic>{
          'name': 'Legacy Preset',
          'gender': 'Neutral',
          'relationship': 'Mentor',
          'language': 'English',
          'purpose': 'Helping with exam prep',
          'customTraits': [
            {'trait': 'Clarity', 'value': 'High'},
          ],
          'isCustom': true,
          'iconCodePoint': Icons.bookmark.codePoint,
          'colorValue': Colors.deepPurple.value,
        }),
      ],
    });

    await pumpPage(tester);

    expect(find.text('Legacy Preset'), findsOneWidget);
    await tester.ensureVisible(find.text('Legacy Preset'));
    await tester.tap(find.text('Legacy Preset'));
    await tester.pump();
    expect(find.textContaining('Your role is Mentor.'), findsOneWidget);
  });
}
