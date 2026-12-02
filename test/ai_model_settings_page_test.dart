import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/ai_model_settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the registry fetch offline and fast during widget tests.
class _NoNetworkOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _NoNetworkClient();
}

class _NoNetworkClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    throw SocketException('No network in widget tests');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  setUp(() {
    HttpOverrides.global = _NoNetworkOverrides();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() => HttpOverrides.global = null);

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: AIModelSettingsPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  }

  testWidgets('renders all sections and a save bar', (tester) async {
    await pumpPage(tester);

    expect(find.text('Models & connections'), findsOneWidget);
    expect(find.textContaining('AI provider'), findsOneWidget);
    expect(find.textContaining('Models'), findsWidgets);
    expect(find.textContaining('API access'), findsOneWidget);
    expect(find.textContaining('Custom models'), findsOneWidget);
    expect(find.text('Save settings'), findsOneWidget);
    expect(find.text('Save & close'), findsOneWidget);
  });

  testWidgets('switching provider updates the base URL and marks changes',
      (tester) async {
    await pumpPage(tester);

    final urlField = tester.widget<TextField>(find.byType(TextField).first);
    expect(
      urlField.controller!.text,
      'https://generativelanguage.googleapis.com/v1beta',
    );

    await tester.tap(find.text('OpenRouter'));
    await tester.pump();

    final updated = tester.widget<TextField>(find.byType(TextField).first);
    expect(
      updated.controller!.text,
      'https://openrouter.ai/api/v1/chat/completions',
    );
    expect(find.text('Unsaved changes'), findsOneWidget);
  });

  testWidgets('custom models can be added, shown and selected',
      (tester) async {
    await pumpPage(tester);

    final addButton = find.text('Add model');
    await tester.ensureVisible(addButton);
    await tester.tap(addButton);
    await tester.pump();

    await tester.enterText(find.byType(TextField).last, 'gpt-4-test');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump();

    expect(find.text('gpt-4-test'), findsOneWidget);

    final textModelTile = find.text('Text model');
    await tester.ensureVisible(textModelTile);
    await tester.tap(textModelTile);
    await tester.pump();

    expect(find.text('gpt-4-test'), findsWidgets);
  });

  testWidgets('saves settings and rejects invalid base URLs', (tester) async {
    await pumpPage(tester);

    final field = find.byType(TextField).first;
    await tester.enterText(field, 'not-a-url');
    await tester.tap(find.text('Save settings'));
    await tester.pump();

    expect(find.text('Enter a full http(s) URL'), findsWidgets);

    await tester.enterText(field, 'https://example.com/v1');
    await tester.tap(find.text('Save & close'));
    await tester.pump();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('global_ai_base_url'), 'https://example.com/v1');
    expect(prefs.getString('global_ai_provider'), 'google');
    expect(prefs.getString('global_text_model'), isNotEmpty);
    expect(prefs.getString('selected_model'), isNotEmpty);
  });
}
