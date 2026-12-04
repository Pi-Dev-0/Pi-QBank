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

  testWidgets('swiping a local source removes it and undo restores it',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const url = 'https://example.com/rss.xml';
    SharedPreferences.setMockInitialValues(<String, Object>{
      'customNewspapers': json.encode([
        <String, dynamic>{'name': 'My Custom News', 'url': url},
      ]),
      'favoriteNewspapers': <String>[url],
    });

    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    for (var i = 0;
        i < 30 && find.text('My Custom News').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('My Custom News'), findsOneWidget);

    final dismissible =
        tester.widget<Dismissible>(find.byType(Dismissible).first);
    expect(dismissible.direction, DismissDirection.endToStart);
    await tester.timedDrag(
      find.byType(Dismissible).first,
      const Offset(-400, 0),
      const Duration(milliseconds: 100),
    );
    for (var i = 0;
        i < 20 && find.text('Remove news source?').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Remove news source?'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Remove'));
    for (var i = 0; i < 20 && find.text('Undo').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('My Custom News'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    final remaining =
        json.decode(prefs.getString('customNewspapers')!) as List<dynamic>;
    expect(remaining, isEmpty);
    expect(prefs.getStringList('hiddenNewspapers'), contains(url));

    final undo = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    expect(undo.label, 'Undo');
    undo.onPressed();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final restored =
        json.decode(prefs.getString('customNewspapers')!) as List<dynamic>;
    expect(restored, hasLength(1));
    expect(prefs.getStringList('favoriteNewspapers'), contains(url));
    expect(find.text('My Custom News'), findsOneWidget);
  });

  testWidgets('hidden sources can be restored from the app bar',
      (tester) async {
    const url = 'https://example.com/rss.xml';
    SharedPreferences.setMockInitialValues(<String, Object>{
      'customNewspapers': json.encode([
        <String, dynamic>{'name': 'My Custom News', 'url': url},
      ]),
      'hiddenNewspapers': <String>[url],
    });

    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('My Custom News'), findsNothing);
    expect(find.byTooltip('Restore hidden sources'), findsOneWidget);

    await tester.tap(find.byTooltip('Restore hidden sources'));
    await tester.pumpAndSettle();
    expect(find.text('Restore hidden sources?'), findsOneWidget);

    await tester.tap(find.text('Restore all'));
    await tester.pump(const Duration(milliseconds: 400));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('hiddenNewspapers'), isEmpty);
    expect(find.text('My Custom News'), findsOneWidget);
  });
}
