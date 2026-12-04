import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// The direction of a translation request.
enum TranslationDirection {
  englishToBengali('en', 'bn', 'English', 'বাংলা'),
  bengaliToEnglish('bn', 'en', 'বাংলা', 'English');

  const TranslationDirection(
    this.sourceLanguage,
    this.targetLanguage,
    this.sourceLabel,
    this.targetLabel,
  );

  /// ISO code sent to the translation service as the source language.
  final String sourceLanguage;

  /// ISO code sent to the translation service as the target language.
  final String targetLanguage;

  /// Human readable source language name (for dialog titles).
  final String sourceLabel;

  /// Human readable target language name (for dialog titles).
  final String targetLabel;

  TranslationDirection get reversed =>
      this == englishToBengali ? bengaliToEnglish : englishToBengali;
}

/// Injectable translate function used by the newspaper reader dialog.
typedef TextTranslator = Future<String> Function(
  String text, {
  TranslationDirection direction,
});

/// Translates text between English and Bengali using Google's public
/// translation endpoint. The service is deliberately injectable so callers and
/// tests can provide their own HTTP client.
class EnglishBengaliTranslationService {
  EnglishBengaliTranslationService({http.Client? client})
      : _client = client ?? http.Client(),
        _ownsClient = client == null;

  static const Duration requestTimeout = Duration(seconds: 15);

  final http.Client _client;
  final bool _ownsClient;

  /// Picks a direction from the script used by [text]: Bengali script is
  /// translated to English, everything else is treated as English.
  static TranslationDirection directionFor(String text) {
    final hasBengali = text.runes.any(
      (r) => r >= 0x0980 && r <= 0x09FF, // Unicode Bengali block
    );
    return hasBengali
        ? TranslationDirection.bengaliToEnglish
        : TranslationDirection.englishToBengali;
  }

  /// Translates [text]. When [direction] is omitted it is detected from the
  /// text's script, so selecting words in either language just works.
  Future<String> translate(
    String text, {
    TranslationDirection? direction,
  }) async {
    final source = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (source.isEmpty) {
      throw const TranslationException('There is no text to translate.');
    }

    final selectedDirection = direction ?? directionFor(source);
    final uri = Uri.https(
      'translate.googleapis.com',
      '/translate_a/single',
      <String, String>{
        'client': 'gtx',
        'sl': selectedDirection.sourceLanguage,
        'tl': selectedDirection.targetLanguage,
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
      throw const TranslationException('No translation was found.');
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
