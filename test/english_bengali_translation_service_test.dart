import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pi_qbank/services/english_bengali_translation_service.dart';

http.Response _googleResponse(String translation) {
  return http.Response.bytes(
    utf8.encode(jsonEncode([
      [
        [translation, 'source text', null, null],
      ],
    ])),
    200,
  );
}

void main() {
  test('translates English to Bengali and joins response segments', () async {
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

  test('auto-detects Bengali text and translates it to English', () async {
    late Uri requestUri;
    final client = MockClient((request) async {
      requestUri = request.url;
      return _googleResponse('Hello');
    });
    final service = EnglishBengaliTranslationService(client: client);

    expect(await service.translate('হ্যালো'), 'Hello');
    expect(requestUri.queryParameters['sl'], 'bn');
    expect(requestUri.queryParameters['tl'], 'en');
    expect(requestUri.queryParameters['q'], 'হ্যালো');
  });

  test('respects an explicit direction override', () async {
    late Uri requestUri;
    final client = MockClient((request) async {
      requestUri = request.url;
      return _googleResponse('Hello');
    });
    final service = EnglishBengaliTranslationService(client: client);

    await service.translate(
      'হ্যালো',
      direction: TranslationDirection.englishToBengali,
    );
    expect(requestUri.queryParameters['sl'], 'en');
    expect(requestUri.queryParameters['tl'], 'bn');
  });

  test('directionFor picks the direction from the script', () {
    expect(
      EnglishBengaliTranslationService.directionFor('The quick brown fox'),
      TranslationDirection.englishToBengali,
    );
    expect(
      EnglishBengaliTranslationService.directionFor('আজ আবহাওয়া ভালো'),
      TranslationDirection.bengaliToEnglish,
    );
    expect(
      TranslationDirection.englishToBengali.reversed,
      TranslationDirection.bengaliToEnglish,
    );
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
