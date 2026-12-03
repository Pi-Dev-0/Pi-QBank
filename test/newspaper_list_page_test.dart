import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/newspaper_list_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('the add custom news action opens the dialog and saves a source',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byTooltip('Add custom news'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Add Custom News'), findsOneWidget);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'My Custom News');
    await tester.enterText(fields.at(1), 'https://example.com/rss.xml');
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('customNewspapers');
    expect(raw, isNotNull);
    final decoded = json.decode(raw!) as List<dynamic>;
    expect(decoded, hasLength(1));
    final saved = decoded.first as Map<String, dynamic>;
    expect(saved['name'], 'My Custom News');
    expect(saved['url'], 'https://example.com/rss.xml');
  });

  testWidgets('the add custom news dialog rejects an invalid url',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byTooltip('Add custom news'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Bad Source');
    await tester.enterText(fields.at(1), 'not-a-url');
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('customNewspapers'), isNull);

    expect(find.text('Add Custom News'), findsOneWidget);
  });
}
