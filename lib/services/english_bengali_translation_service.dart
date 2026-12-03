import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Translates English text to Bengali using Google's public translation
/// endpoint. The service is deliberately injectable so callers and tests can
/// provide their own HTTP client.
class EnglishBengaliTranslationService {
  EnglishBengaliTranslationService({http.Client? client})
      : _client = client ?? http.Client(),
        _ownsClient = client == null;

  static const Duration requestTimeout = Duration(seconds: 15);

  final http.Client _client;
  final bool _ownsClient;

  Future<String> translate(String text) async {
    final source = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (source.isEmpty) {
      throw const TranslationException('There is no text to translate.');
    }

    final uri = Uri.https(
      'translate.googleapis.com',
      '/translate_a/single',
      <String, String>{
        'client': 'gtx',
        'sl': 'en',
        'tl': 'bn',
        'dt': 't',
        'q': source,
      },
    );

    final response = await _client.get(uri).timeout(requestTimeout);
    if (response.statusCode != 200) {
      throw TranslationException(
        'Translation service returned HTTP ${response.statusCode}.',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! List || decoded.isEmpty || decoded.first is! List) {
      throw const TranslationException('The translation response was invalid.');
    }

    final translations = <String>[];
    for (final segment in decoded.first as List) {
      if (segment is List && segment.isNotEmpty && segment.first is String) {
        final translated = (segment.first as String).trim();
        if (translated.isNotEmpty) translations.add(translated);
      }
    }

    if (translations.isEmpty) {
      throw const TranslationException('No Bengali translation was found.');
    }
    return translations.join(' ');
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}

class TranslationException implements Exception {
  const TranslationException(this.message);

  final String message;

  @override
  String toString() => message;
}
