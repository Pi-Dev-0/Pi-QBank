import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/services/download_service.dart';

class _SlowResponse implements HttpClientResponse {
  _SlowResponse(this._controller);

  final StreamController<List<int>> _controller;

  @override
  int get statusCode => 200;

  @override
  String get reasonPhrase => 'OK';

  @override
  HttpHeaders get headers => _FakeHeaders();

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  bool get persistentConnection => false;

  @override
  int get contentLength => 100;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _controller.stream.listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHeaders implements HttpHeaders {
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

class _SlowClient implements HttpClient {
  _SlowClient(this._controller);

  final StreamController<List<int>> _controller;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _SlowRequest(_controller);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _SlowRequest implements HttpClientRequest {
  _SlowRequest(this._controller);

  final StreamController<List<int>> _controller;

  @override
  final Uri uri = Uri.parse('https://example.com/book.pdf');

  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() async => _SlowResponse(_controller);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _SlowOverrides extends HttpOverrides {
  _SlowOverrides(this._controller);

  final StreamController<List<int>> _controller;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _SlowClient(_controller);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getTemporaryDirectory') {
        return Directory.systemTemp.path;
      }
      return null;
    });
  });

  tearDown(() {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    HttpOverrides.global = null;
    final dir = Directory.systemTemp;
    for (final entity in dir.listSync().whereType<File>()) {
      if (entity.uri.pathSegments.last == 'cancel_test_book.pdf') {
        entity.deleteSync();
      }
    }
  });

  test('cancel token stops an in-flight download and deletes partial file',
      () async {
    final controller = StreamController<List<int>>();
    HttpOverrides.global = _SlowOverrides(controller);
    final token = DownloadCancelToken();

    final future = DownloadService.downloadPDF(
      url: 'https://example.com/book.pdf',
      fileName: 'cancel_test_book.pdf',
      cancelToken: token,
      onProgress: (_) {
        token.cancel();
      },
    );

    controller.add(utf8.encode('%PDF-1.4 partial'));
    await expectLater(
      future.timeout(const Duration(seconds: 5)),
      throwsA(isA<DownloadCancelledException>()),
    );
    final file = File('${Directory.systemTemp.path}/cancel_test_book.pdf');
    expect(await file.exists(), isFalse);
    await controller.close();
  });
}
