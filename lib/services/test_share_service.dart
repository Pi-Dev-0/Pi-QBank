import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// A user-facing problem while publishing a test.
class TestShareException implements Exception {
  TestShareException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Publishes a generated test to the Google Apps Script endpoint.
///
/// The service owns the HTTP details so the page can stay focused on the flow:
/// timeout, UTF-8 decoding, response shape, and the numeric/string share code.
class TestShareService {
  TestShareService({
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    this.contentType = 'application/json',
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  /// Apps Script can reject the CORS preflight for `application/json` on Web.
  /// Web builds pass `text/plain;charset=utf-8`; mobile keeps JSON.
  final String contentType;

  Future<String> publish({
    required String url,
    required String testType,
    required String language,
    required int duration,
    required String jsonData,
  }) async {
    final trimmedUrl = url.trim();
    if (trimmedUrl.isEmpty) {
      throw TestShareException('The share service URL is not configured.');
    }

    final payload = jsonEncode({
      'testType': testType,
      'language': language,
      'duration': duration,
      'jsonData': jsonData,
    });

    http.Response response;
    try {
      final initial = await _client
          .post(
            Uri.parse(trimmedUrl),
            headers: {
              'Content-Type': contentType,
              'Accept': 'application/json',
            },
            body: payload,
          )
          .timeout(timeout);
      response = await _followRedirect(initial, payload: payload);
    } on TimeoutException {
      throw TestShareException(
        'The server took too long to respond. Please try again.',
      );
    } catch (e) {
      throw TestShareException('Network error: $e');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TestShareException('Server error: ${response.statusCode}');
    }

    dynamic data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw TestShareException('The server returned an invalid response.');
    }

    if (data is! Map) {
      throw TestShareException('The server returned an unexpected response.');
    }

    final successValue = data['success'];
    final success = successValue == true ||
        (successValue is String && successValue.toLowerCase() == 'true') ||
        '${data['status'] ?? ''}'.toUpperCase() == 'SUCCESS';

    if (!success) {
      final message = data['error'] ?? data['message'];
      throw TestShareException(
        '${message ?? 'Failed to share the test.'}',
      );
    }

    final code = data['testId']?.toString().trim();
    if (code == null || code.isEmpty) {
      throw TestShareException('The server did not return a share code.');
    }

    return code;
  }

  /// Apps Script answers POSTs with a 302 to a `script.googleusercontent.com`
  /// echo URL. Dart's `http.post` does not follow that hop, so the caller sees
  /// a 302 instead of the JSON result. Follow it here: 301/302/303 become GET,
  /// 307/308 keep the original POST body.
  Future<http.Response> _followRedirect(
    http.Response response, {
    required String payload,
  }) async {
    var current = response;
    for (var hop = 0; hop < 5; hop++) {
      final status = current.statusCode;
      if (status != 301 &&
          status != 302 &&
          status != 303 &&
          status != 307 &&
          status != 308) {
        break;
      }

      final location = current.headers['location'];
      if (location == null || location.isEmpty) break;
      final uri = Uri.parse(location);

      if (status == 307 || status == 308) {
        current = await _client
            .post(
              uri,
              headers: {
                'Content-Type': contentType,
                'Accept': 'application/json',
              },
              body: payload,
            )
            .timeout(timeout);
      } else {
        current = await _client.get(
          uri,
          headers: {'Accept': 'application/json'},
        ).timeout(timeout);
      }
    }
    return current;
  }

  void dispose() => _client.close();
}
