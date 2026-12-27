import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/suggestions_page.dart';

final _sampleBody = jsonEncode(<String, dynamic>{
  'status': 'success',
  'data': [
    {
      'class': 'Class 5',
      'subject': 'English',
      'suggestion':
          r'\(Seen Comprehension)\\Saikat Islam reads about tigers.\\\(Unseen Comprehension)\\A short story about a lion.',
    },
    {
      'class': 'Class 5',
      'subject': 'Math',
      'suggestion': r'\(Algebra)\\Practice equations daily.',
    },
    {
      'class': 'SSC',
      'subject': 'বাংলা ১ম পত্র',
      'suggestion': r'\(গদ্য)\\• সুভা\\\(পদ্য)\\• কপোতাক্ষ নদ',
    },
  ],
});

class _FakeHttpOverrides extends HttpOverrides {
  _FakeHttpOverrides(this.body, {this.statusCode = 200});

  final String body;
  final int statusCode;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FakeClient(body, statusCode);
}

class _FakeClient implements HttpClient {
  _FakeClient(this.body, this.statusCode);

  final String body;
  final int statusCode;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeRequest(body, statusCode);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this.body, this.statusCode);

  final String body;
  final int statusCode;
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
  Future<HttpClientResponse> close() async => _FakeResponse(body, statusCode);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeResponse implements HttpClientResponse {
  _FakeResponse(this.body, int statusCode) : _statusCode = statusCode;

  final String body;
  final int _statusCode;
  final HttpHeaders _headers = _FakeHeaders();

  @override
  int get statusCode => _statusCode;

  @override
  String get reasonPhrase => 'OK';

  @override
  HttpHeaders get headers => _headers;

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const <RedirectInfo>[];

  @override
  bool get persistentConnection => false;

  @override
  int get contentLength => utf8.encode(body).length;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([utf8.encode(body)]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  tearDown(() => HttpOverrides.global = null);

  test('parseSuggestionSections splits titled sections', () {
    final sections = parseSuggestionSections(
      r'\(Introduction)\\Read the passage carefully.\\\(Examples)\\Tigers and lions.',
    );

    expect(sections.length, 2);
    expect(sections.first.title, 'Introduction');
    expect(sections.first.content, 'Read the passage carefully.');
    expect(sections.last.title, 'Examples');
    expect(sections.last.content, 'Tigers and lions.');
  });

  test('parseSuggestionSections strips structural backslashes', () {
    final sections = parseSuggestionSections(
      r'\(গদ্য)\n• সুভা\\\n• বই পড়া\\\n\(পদ্য)\n• কপোতাক্ষ নদ\\',
    );

    expect(sections.map((section) => section.title), ['গদ্য', 'পদ্য']);
    expect(sections.first.content, '• সুভা\n• বই পড়া');
    expect(sections.last.content, '• কপোতাক্ষ নদ');
    for (final section in sections) {
      expect(section.content.contains('\\'), isFalse);
    }
  });

  test('parseSuggestionSections falls back when there are no titles', () {
    final sections = parseSuggestionSections(r'First line\\Second line');
    expect(sections.length, 1);
    expect(sections.first.content, 'First line\nSecond line');
    expect(sections.first.title, DateTime.now().year.toString());
  });

  Future<void> pumpPage(WidgetTester tester, {int statusCode = 200}) async {
    HttpOverrides.global =
        _FakeHttpOverrides(_sampleBody, statusCode: statusCode);
    await tester.pumpWidget(const MaterialApp(home: SuggestionsPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  }

  testWidgets('renders app bar selector, no hero or refresh, and class groups',
      (tester) async {
    await pumpPage(tester);

    expect(find.text('Suggestions for every class'), findsNothing);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    expect(find.byType(PopupMenuButton<String>), findsOneWidget);
    expect(find.byTooltip('Search suggestions'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.text('Class 5'), findsWidgets);
    expect(find.text('SSC'), findsWidgets);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Math'), findsOneWidget);
  });

  testWidgets('opens a subject sheet with its sections', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('English'));
    await tester.pump();

    expect(find.textContaining('Seen Comprehension'), findsWidgets);
    expect(
        find.textContaining('Saikat Islam reads about tigers'), findsOneWidget);
    expect(find.textContaining('Unseen Comprehension'), findsWidgets);
  });

  testWidgets('app bar class dropdown narrows the visible groups',
      (tester) async {
    await pumpPage(tester);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SSC').last);
    await tester.pumpAndSettle();

    expect(find.text('SSC'), findsWidgets);
    expect(find.text('English'), findsNothing);

    // Switching back to "All classes" restores every group.
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All classes').last);
    await tester.pumpAndSettle();

    expect(find.text('Class 5'), findsWidgets);
    expect(find.text('English'), findsOneWidget);
  });

  testWidgets('app bar search filters suggestions', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.byTooltip('Search suggestions'));
    await tester.pump();
    await tester.enterText(
      find.byWidgetPredicate((widget) =>
          widget is TextField &&
          (widget.decoration?.hintText ?? '').contains('Search')),
      'Math',
    );
    await tester.pump();

    expect(find.text('Math'), findsWidgets);
    expect(find.text('English'), findsNothing);
  });

  testWidgets('shows an error state when the request fails', (tester) async {
    await pumpPage(tester, statusCode: 500);

    expect(find.text('Connection Error'), findsOneWidget);
    expect(find.textContaining('Unable to load suggestions'), findsOneWidget);
  });
}
