import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/ai_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _registry = '''
{
  "status": "success",
  "models": [
    {"id": "gemini-3.1-flash-lite", "provider": "google", "type": "text", "displayName": "Gemini Flash Lite"},
    {"id": "gpt-4o-mini", "provider": "openai", "type": "text", "displayName": "GPT-4o Mini"}
  ],
  "providers": [
    {"provider": "google", "baseUrl": "https://generativelanguage.googleapis.com/v1beta"},
    {"provider": "openai", "baseUrl": "https://api.openai.com/v1/chat/completions"}
  ]
}
''';

class _FakeOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeClient();
}

class _FakeClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _FakeRequest();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeRequest implements HttpClientRequest {
  final HttpHeaders _headers = _FakeHeaders();

  @override
  HttpHeaders get headers => _headers;

  @override
  void add(List<int> data) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<void> flush() async {}

  @override
  Future<HttpClientResponse> close() async => _FakeResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeResponse implements HttpClientResponse {
  final List<int> _body = utf8.encode(_registry);

  @override
  int get statusCode => 200;

  @override
  String get reasonPhrase => 'OK';

  @override
  HttpHeaders get headers => _FakeHeaders();

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const <RedirectInfo>[];

  @override
  bool get persistentConnection => false;

  @override
  int get contentLength => _body.length;

  @override
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    return Stream<List<int>>.fromIterable([_body]).listen(onData,
        onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    HttpOverrides.global = _FakeOverrides();
  });

  tearDown(() => HttpOverrides.global = null);

  testWidgets('the app bar quick model chip opens the model selector',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AIPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));

    final chipFinder = find.byKey(const ValueKey<String>('quick-model-chip'));
    expect(chipFinder, findsOneWidget);

    await tester.tap(chipFinder);
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Select AI Model'), findsOneWidget);
  });
}
