import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import 'ai_models_service.dart';

/// One image-capable AI endpoint.
class AiImageCandidate {
  const AiImageCandidate({
    required this.provider,
    required this.model,
    required this.baseUrl,
    required this.apiKey,
  });

  final String provider;
  final String model;
  final String baseUrl;
  final String apiKey;

  bool get isGoogle => provider == 'google';

  Uri get url {
    if (isGoogle) {
      return Uri.parse('$baseUrl/models/$model:generateContent?key=$apiKey');
    }
    return Uri.parse(
      baseUrl.endsWith('/chat/completions')
          ? baseUrl
          : '$baseUrl/chat/completions',
    );
  }

  Map<String, String> get headers {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (!isGoogle) {
      headers['Authorization'] = 'Bearer $apiKey';
      if (provider == 'openrouter') {
        headers['HTTP-Referer'] = 'https://github.com/rashidsahriar/Pi-QBank';
        headers['X-Title'] = 'Pi-QBank';
      }
    }
    return headers;
  }

  String get label => '$provider · $model';

  @override
  String toString() => label;
}

/// A base64 image ready to send to any provider.
class AiImagePart {
  const AiImagePart({required this.mime, required this.data});

  final String mime;
  final String data;
}

/// Tries the user's selected AI first, then every other image-capable model
/// that has a key. One successful answer is enough; the caller can then offer
/// that provider as the new default.
class AiImageFallbackService {
  AiImageFallbackService._();

  static const String _geminiKeyPref = 'gemini_api_key';

  static String _defaultBaseUrl(String provider) {
    switch (provider) {
      case 'openrouter':
        return AppConfig.openRouterBaseUrl;
      case 'openai':
        return 'https://api.openai.com/v1';
      default:
        return 'https://generativelanguage.googleapis.com/v1beta';
    }
  }

  static String _cleanBaseUrl(String raw, String provider) {
    var base = raw.trim();
    if (base.isEmpty) return _defaultBaseUrl(provider);

    final isGoogleUrl = base.contains('generativelanguage.googleapis.com');
    final isOpenRouterUrl = base.contains('openrouter.ai');
    final isOpenAiUrl = base.contains('api.openai.com');

    if (provider != 'google' && isGoogleUrl) return _defaultBaseUrl(provider);
    if (provider == 'google' && (isOpenRouterUrl || isOpenAiUrl)) {
      return _defaultBaseUrl(provider);
    }
    if (provider == 'openai' && isOpenRouterUrl) {
      return _defaultBaseUrl(provider);
    }
    if (provider == 'openrouter' && isOpenAiUrl) {
      return _defaultBaseUrl(provider);
    }

    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  static Future<String> _apiKeyFor(String provider) async {
    // The saved key belongs to Google only; never send it to other providers.
    if (provider == 'google') {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_geminiKeyPref)?.trim() ?? '';
      if (saved.isNotEmpty) return saved;
    }

    var key = await AIModelsService.getApiKey(provider);
    if (key.isEmpty) {
      switch (provider) {
        case 'google':
          key = AppConfig.geminiApiKey;
          break;
        case 'openrouter':
          key = AppConfig.openRouterApiKey;
          break;
        default:
          key = '';
      }
    }
    return key.trim();
  }

  static String _sanitiseSelectedModel(String provider, String model) {
    var result = model;
    if (provider == 'openrouter' && !result.contains('/')) {
      result = AppConfig.openRouterModelId;
    }
    if (result.startsWith('gemma') || result.contains('image')) {
      if (provider == 'google') {
        result = 'gemini-2.0-flash-001';
      } else if (provider == 'openrouter') {
        result = AppConfig.openRouterModelId;
      }
    }
    return result;
  }

  /// The selected endpoint first, then every other usable image model.
  static Future<List<AiImageCandidate>> candidates(
    SharedPreferences prefs,
  ) async {
    final selectedProvider = prefs.getString('global_ai_provider') ?? 'google';
    final rawSelectedModel = prefs.getString('global_image_model') ??
        prefs.getString('global_selected_model') ??
        prefs.getString('selected_model') ??
        'gemini-2.0-flash-001';
    final selectedModel =
        _sanitiseSelectedModel(selectedProvider, rawSelectedModel);
    final selectedBase = _cleanBaseUrl(
      prefs.getString('global_ai_base_url') ?? '',
      selectedProvider,
    );

    final seen = <String>{};
    final list = <AiImageCandidate>[];

    void add(AiImageCandidate candidate) {
      final key =
          '${candidate.provider}|${candidate.model}|${candidate.baseUrl}';
      if (seen.add(key)) list.add(candidate);
    }

    final selectedKey = await _apiKeyFor(selectedProvider);
    if (selectedKey.isNotEmpty) {
      add(
        AiImageCandidate(
          provider: selectedProvider,
          model: selectedModel,
          baseUrl: selectedBase,
          apiKey: selectedKey,
        ),
      );
    }

    final models = AIModelsService.models.isEmpty
        ? await AIModelsService.fetchModels()
        : AIModelsService.models;

    for (final model in models.where((m) => m.supportsImageInput)) {
      final key = await _apiKeyFor(model.provider);
      if (key.isEmpty) continue;
      final registryBase = await AIModelsService.getBaseUrl(model.provider);
      add(
        AiImageCandidate(
          provider: model.provider,
          model: model.id,
          baseUrl: _cleanBaseUrl(registryBase, model.provider),
          apiKey: key,
        ),
      );
    }

    // Safety net when the model registry is unreachable.
    for (final provider in const ['google', 'openrouter']) {
      final key = await _apiKeyFor(provider);
      if (key.isEmpty) continue;
      final model = provider == 'openrouter'
          ? AppConfig.openRouterModelId
          : 'gemini-2.0-flash-001';
      add(
        AiImageCandidate(
          provider: provider,
          model: model,
          baseUrl: _cleanBaseUrl('', provider),
          apiKey: key,
        ),
      );
    }

    return list;
  }

  static Map<String, dynamic> buildBody({
    required AiImageCandidate candidate,
    required String prompt,
    required List<AiImagePart> images,
  }) {
    if (candidate.isGoogle) {
      return {
        'contents': [
          {
            'role': 'user',
            'parts': [
              for (final image in images)
                {
                  'inline_data': {
                    'mime_type': image.mime,
                    'data': image.data,
                  }
                },
              {'text': prompt},
            ],
          }
        ],
      };
    }

    return {
      'model': candidate.model,
      'messages': [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': prompt},
            for (final image in images)
              {
                'type': 'image_url',
                'image_url': {
                  'url': 'data:${image.mime};base64,${image.data}',
                }
              },
          ],
        }
      ],
    };
  }

  /// POST one request and return the reply text. Throws on any failure.
  static Future<String> ask({
    required AiImageCandidate candidate,
    required String prompt,
    required List<AiImagePart> images,
  }) async {
    final response = await http.post(
      candidate.url,
      headers: candidate.headers,
      body: json.encode(
        buildBody(candidate: candidate, prompt: prompt, images: images),
      ),
    );

    if (response.statusCode != 200) {
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      final snippet = body.length > 240 ? body.substring(0, 240) : body;
      throw Exception(
          '${candidate.label}: HTTP ${response.statusCode} — $snippet');
    }

    final decoded = json.decode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) {
      throw Exception('${candidate.label}: unexpected response');
    }

    final candidates = decoded['candidates'];
    if (candidates is List && candidates.isNotEmpty) {
      final first = candidates.first;
      if (first is Map) {
        final content = first['content'];
        if (content is Map) {
          final parts = content['parts'];
          if (parts is List && parts.isNotEmpty) {
            final part = parts.first;
            if (part is Map && part['text'] != null) {
              return part['text'].toString();
            }
          }
        }
      }
    }

    final choices = decoded['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        final message = first['message'];
        if (message is Map && message['content'] != null) {
          return message['content'].toString();
        }
      }
    }

    throw Exception('${candidate.label}: empty reply');
  }

  /// Ask before changing the user's saved default after a fallback succeeds.
  static Future<bool> offerAsDefault(
    BuildContext context,
    AiImageCandidate candidate,
  ) async {
    if (!context.mounted) return false;
    final use = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Alternative AI কাজ করেছে',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Text(
          '${candidate.label} সফলভাবে প্রশ্ন তৈরি করেছে। এটিকে ভবিষ্যতের জন্য ডিফল্ট হিসেবে সেট করবেন?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('না'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF5B4FE9),
              foregroundColor: Colors.white,
            ),
            child: const Text('হ্যাঁ, সেট করুন'),
          ),
        ],
      ),
    );

    if (use != true) return false;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('global_ai_provider', candidate.provider);
    await prefs.setString('global_image_model', candidate.model);
    await prefs.setString('global_selected_model', candidate.model);
    await prefs.setString('selected_model', candidate.model);
    await prefs.setString('global_ai_base_url', candidate.baseUrl);
    return true;
  }
}
