import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pi_qbank/services/english_bengali_translation_service.dart';

void main() {
  test('translates and joins Google response segments', () async {
    late Uri requestUri;
    final client = MockClient((request) async {
      requestUri = request.url;
      return http.Response.bytes(
        utf8.encode(
          jsonEncode([
            [
              ['হ্যালো', 'Hello', null, null],
              [' বিশ্ব', ' world', null, null],
            ],
          ]),
        ),
        200,
      );
    });
    final service = EnglishBengaliTranslationService(client: client);

    expect(await service.translate('Hello world'), 'হ্যালো বিশ্ব');
    expect(requestUri.host, 'translate.googleapis.com');
    expect(requestUri.queryParameters['sl'], 'en');
    expect(requestUri.queryParameters['tl'], 'bn');
    expect(requestUri.queryParameters['q'], 'Hello world');
  });

  test('rejects an empty selection', () async {
    final service = EnglishBengaliTranslationService(
      client: MockClient((_) async => http.Response('{}', 200)),
    );

    expect(
      () => service.translate('   '),
      throwsA(isA<TranslationException>()),
    );
  });
}
