import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/books_page.dart';
import 'package:pi_qbank/pages/guide_book.dart';
import 'package:pi_qbank/widgets/book_library_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _plainRows = [
  ['CLASS', 'SUBJECT', 'URL'],
  ['Class1', 'Bangla', 'https://example.com/bangla.pdf'],
  ['Class1', 'English', '#'],
  ['SSC', 'Math', 'https://example.com/math.pdf'],
];

String _encryptedBody(String key) {
  final plain = utf8.encode(jsonEncode(_plainRows));
  final keyBytes = utf8.encode(key);
  final encoded = <int>[];
  for (var i = 0; i < plain.length; i++) {
    encoded.add(plain[i] ^ keyBytes[i % keyBytes.length]);
  }
  return base64.encode(encoded);
}

class _FakeOverrides extends HttpOverrides {
  _FakeOverrides(this.body, {this.statusCode = 200});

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

class _Host extends StatefulWidget {
  const _Host();

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const GuideBookPage()),
      );
    });
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('Home screen')));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  tearDown(() => HttpOverrides.global = null);

  Future<void> pumpPage(
    WidgetTester tester,
    Widget page, {
    String? body,
    int statusCode = 200,
  }) async {
    HttpOverrides.global =
        _FakeOverrides(body ?? jsonEncode(_plainRows), statusCode: statusCode);
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  }

  test('decodeBooksBody reverses the XOR + base64 encoding', () {
    expect(
      decodeBooksBody(_encryptedBody('BOOKS_SECRET_KEY'), 'BOOKS_SECRET_KEY'),
      jsonEncode(_plainRows),
    );
  });

  testWidgets(
      'guide page shows the class dropdown, no refresh or sort, and cards',
      (tester) async {
    await pumpPage(tester, const GuideBookPage());

    expect(find.byType(PopupMenuButton<String>), findsOneWidget);
    expect(find.text('Bangla'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.byIcon(Icons.sort_by_alpha_rounded), findsNothing);
  });

  testWidgets('app bar class dropdown filters the subject list',
      (tester) async {
    await pumpPage(tester, const GuideBookPage());

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SSC').last);
    await tester.pumpAndSettle();

    expect(find.text('Math'), findsOneWidget);
    expect(find.text('Bangla'), findsNothing);
    expect(find.text('English'), findsNothing);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All classes').last);
    await tester.pumpAndSettle();
    expect(find.text('Bangla'), findsOneWidget);
  });

  testWidgets('search filters the subject list', (tester) async {
    await pumpPage(tester, const GuideBookPage());

    await tester.tap(find.byIcon(Icons.search_rounded));
    await tester.pump();

    await tester.enterText(
      find.byWidgetPredicate((widget) =>
          widget is TextField &&
          (widget.decoration?.hintText ?? '').contains('Search')),
      'Bangla',
    );
    await tester.pump();

    expect(find.text('Bangla'), findsWidgets);
    expect(find.text('English'), findsNothing);
  });

  testWidgets('available-only filter hides placeholder entries',
      (tester) async {
    await pumpPage(tester, const GuideBookPage());

    await tester.tap(find.byIcon(Icons.cloud_download_outlined).last);
    await tester.pump();

    expect(find.text('Bangla'), findsOneWidget);
    expect(find.text('English'), findsNothing);
  });

  testWidgets('books page decrypts the registry response', (tester) async {
    await pumpPage(
      tester,
      const BooksPage(),
      body: _encryptedBody('BOOKS_SECRET_KEY'),
    );

    expect(find.text('Class1'), findsWidgets);
    expect(find.text('Bangla'), findsOneWidget);
  });

  testWidgets('shows an error state on a failed request', (tester) async {
    await pumpPage(tester, const GuideBookPage(), statusCode: 500);

    expect(find.text('Connection Error'), findsOneWidget);
  });

  testWidgets('guide page back button returns to the previous screen',
      (tester) async {
    await pumpPage(tester, const _Host());

    expect(find.text('Class1'), findsWidgets);
    expect(find.byTooltip('Back'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(find.text('Home screen'), findsOneWidget);
  });
}
