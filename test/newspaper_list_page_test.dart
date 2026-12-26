import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/newspaper_list_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Deterministic fake for the Apps Script provider registry and favicons.
class _FakeHttpOverrides extends HttpOverrides {
  _FakeHttpOverrides();

  bool failProviders = false;
  List<Map<String, dynamic>>? providers;

  static const _defaultProviders = <Map<String, dynamic>>[
    {
      'Name': 'First News',
      'Link': 'https://first.example.com/',
      'Type': 'News',
    },
    {
      'Name': 'Second News',
      'Link': 'https://second.example.com/',
      'Type': 'News',
    },
    {
      'Name': 'An Edu Link',
      'Link': 'https://edu.example.com/',
      'Type': 'Edu',
    },
  ];

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FakeHttpClient(this);
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._overrides);

  final _FakeHttpOverrides _overrides;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest(_overrides, url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this._overrides, this.uri);

  final _FakeHttpOverrides _overrides;

  @override
  final Uri uri;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() async {
    if (uri.toString() == NewspaperListPage.kAppScriptUrl) {
      if (_overrides.failProviders) {
        return _FakeHttpClientResponse(500, 'Server error');
      }
      final body = json
          .encode(_overrides.providers ?? _FakeHttpOverrides._defaultProviders);
      return _FakeHttpClientResponse(200, body);
    }
    return _FakeHttpClientResponse(404, '');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _values = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = [value.toString()];
  }

  @override
  List<String>? operator [](String name) => _values[name.toLowerCase()];

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _values.forEach(action);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse implements HttpClientResponse {
  _FakeHttpClientResponse(this.statusCode, this._body);

  @override
  final int statusCode;

  final String _body;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  Stream<List<int>> get content => Stream.value(utf8.encode(_body));

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> data)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      content.listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  int get contentLength => utf8.encode(_body).length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'Error';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  late _FakeHttpOverrides httpOverrides;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    httpOverrides = _FakeHttpOverrides();
    HttpOverrides.global = httpOverrides;
  });

  tearDown(() => HttpOverrides.global = null);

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
    final hidden =
        json.decode(prefs.getString('hiddenNewspapers')!) as List<dynamic>;
    expect(hidden, hasLength(1));
    expect((hidden.first as Map<String, dynamic>)['url'], url);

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

  testWidgets('hidden sources are listed and restored one by one',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const url = 'https://example.com/rss.xml';
    SharedPreferences.setMockInitialValues(<String, Object>{
      'hiddenNewspapers': json.encode([
        <String, dynamic>{
          'id': 'custom_${url}_0',
          'name': 'My Custom News',
          'url': url,
          'source': 'custom',
          'favorite': false,
        },
      ]),
    });

    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('My Custom News'), findsNothing);
    expect(find.byTooltip('Hidden news sources'), findsOneWidget);

    await tester.tap(find.byTooltip('Hidden news sources'));
    await tester.pumpAndSettle();
    expect(find.text('Hidden news sources'), findsOneWidget);
    expect(find.text('My Custom News'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Restore'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final prefs = await SharedPreferences.getInstance();
    expect(json.decode(prefs.getString('hiddenNewspapers')!) as List<dynamic>,
        isEmpty);
    final custom =
        json.decode(prefs.getString('customNewspapers')!) as List<dynamic>;
    expect(custom, hasLength(1));
    expect(find.text('My Custom News'), findsOneWidget);
  });

  testWidgets('the same url cannot be added twice', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    for (final name in <String>['First Source', 'Second Source']) {
      await tester.tap(find.byTooltip('Add custom news'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), name);
      await tester.enterText(fields.at(1), 'https://example.com/rss.xml');
      await tester.tap(find.text('Add'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    expect(
      find.text('This news source is already in your list'),
      findsOneWidget,
    );
    final prefs = await SharedPreferences.getInstance();
    final custom =
        json.decode(prefs.getString('customNewspapers')!) as List<dynamic>;
    expect(custom, hasLength(1));
  });

  testWidgets('removing one duplicate entry keeps the other', (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const url = 'https://example.com/rss.xml';
    SharedPreferences.setMockInitialValues(<String, Object>{
      'customNewspapers': json.encode([
        <String, dynamic>{'id': 'first', 'name': 'First Source', 'url': url},
        <String, dynamic>{'id': 'second', 'name': 'Second Source', 'url': url},
      ]),
    });

    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    for (var i = 0;
        i < 30 && find.text('First Source').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('First Source'), findsOneWidget);
    expect(find.text('Second Source'), findsOneWidget);

    final keys = find
        .byType(Dismissible)
        .evaluate()
        .map((element) => (element.widget as Dismissible).key)
        .toList();
    expect(keys, contains(const ValueKey<String>('first')));
    expect(keys, contains(const ValueKey<String>('second')));

    final firstIndex = keys.indexOf(const ValueKey<String>('first'));
    await tester.timedDrag(
      find.byType(Dismissible).at(firstIndex),
      const Offset(-400, 0),
      const Duration(milliseconds: 100),
    );
    for (var i = 0;
        i < 20 && find.text('Remove news source?').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.widgetWithText(ElevatedButton, 'Remove'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('First Source'), findsNothing);
    expect(find.text('Second Source'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    final remaining =
        json.decode(prefs.getString('customNewspapers')!) as List<dynamic>;
    expect(remaining, hasLength(1));
    expect((remaining.first as Map<String, dynamic>)['name'], 'Second Source');
  });

  testWidgets('loads new providers from the registry and caches them',
      (tester) async {
    httpOverrides.providers = [
      ..._FakeHttpOverrides._defaultProviders,
      {
        'Name': 'Brand New News',
        'Link': 'https://brandnew.example.com/',
        'Type': 'News',
      },
    ];

    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    for (var i = 0;
        i < 30 && find.text('Brand New News').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Brand New News'), findsOneWidget);
    expect(find.text('An Edu Link'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    final cached = json.decode(prefs.getString('cachedNewsProviders')!) as List;
    expect(cached, hasLength(3));
  });

  testWidgets('shows cached providers and a retry banner when fetch fails',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'cachedNewsProviders': json.encode([
        {
          'name': 'Cached Provider',
          'url': 'https://cached.example.com/',
        },
      ]),
    });
    httpOverrides.failProviders = true;

    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    for (var i = 0;
        i < 30 && find.textContaining('Could not refresh').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Cached Provider'), findsOneWidget);
    expect(find.textContaining('Could not refresh news providers'),
        findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    // Retry recovers once the network is back.
    httpOverrides.failProviders = false;
    await tester.tap(find.text('Retry'));
    for (var i = 0; i < 30 && find.text('First News').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('First News'), findsOneWidget);
    expect(find.textContaining('Could not refresh'), findsNothing);
  });

  testWidgets('refresh action reloads providers added to the registry',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    for (var i = 0; i < 30 && find.text('First News').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Added Later'), findsNothing);

    httpOverrides.providers = [
      ..._FakeHttpOverrides._defaultProviders,
      {
        'Name': 'Added Later',
        'Link': 'https://later.example.com/',
        'Type': 'News',
      },
    ];
    await tester.drag(find.byType(RefreshIndicator), const Offset(0, 300));
    for (var i = 0;
        i < 40 && find.text('Added Later').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Added Later'), findsOneWidget);
    expect(find.byTooltip('Refresh news providers'), findsNothing);
  });

  testWidgets('legacy index-based hidden server entry survives reordering',
      (tester) async {
    const url = 'https://first.example.com/';
    SharedPreferences.setMockInitialValues(<String, Object>{
      'hiddenNewspapers': json.encode([
        {
          'id': 'server_${url}_7',
          'name': 'First News',
          'url': url,
          'source': 'server',
          'favorite': false,
        },
      ]),
    });

    await tester.pumpWidget(const MaterialApp(home: NewspaperListPage()));
    for (var i = 0;
        i < 30 && find.text('Second News').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('First News'), findsNothing);
    expect(find.text('Second News'), findsOneWidget);
    expect(find.byTooltip('Hidden news sources'), findsOneWidget);
  });
}
