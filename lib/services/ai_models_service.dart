import 'dart:convert';
import 'package:http/http.dart' as http;

/// Service that fetches the list of available AI models and provider
/// base URLs from a Google Apps Script endpoint.
///
/// The script reads one compact Google Sheet (row 1 = header):
///   A-E: model data (id, provider, type, displayName, description)
///   F-G: provider base URLs (provider, baseUrl)
///   H-I: shared API keys (provider, apiKey)
///
/// The script returns a JSON object:
/// ```json
/// {
///   "models": [
///     {
///       "id": "gemma-3-27b-it",
///       "provider": "google",
///       "type": "text",
///       "displayName": "Gemma 3 27B",
///       "description": "Google's open-weight model"
///     }
///   ],
///   "providers": [
///     { "provider": "google", "baseUrl": "https://generativelanguage.googleapis.com/v1beta" },
///     { "provider": "openrouter", "baseUrl": "https://openrouter.ai/api/v1/chat/completions" }
///   ]
/// }
/// ```
class AIModelsService {
  static const String _appScriptUrl =
      'https://script.google.com/macros/s/AKfycbzB0Su0HklAXiePU7SRXA_h866eyGmhy-3UE1DKy689gOvRiJanJl_BbpBhemvng46sXQ/exec';

  static List<AIModel> _cachedModels = [];
  static Map<String, String> _cachedBaseUrls = {};
  static Map<String, String> _cachedApiKeys = {};
  static DateTime? _lastFetch;
  static String? _lastError;
  static const Duration _cacheExpiry = Duration(minutes: 30);

  /// A short diagnostic for the last failed registry fetch.
  static String? get lastError => _lastError;

  /// All models, fetched from the Apps Script (or cache).
  /// Returns empty list if the Apps Script is unreachable and no cache exists.
  static Future<List<AIModel>> fetchModels({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedModels.isNotEmpty && _lastFetch != null) {
      if (DateTime.now().difference(_lastFetch!) < _cacheExpiry) {
        return _cachedModels;
      }
    }

    try {
      final response = await http.get(Uri.parse(_appScriptUrl)).timeout(
            const Duration(seconds: 15),
          );

      if (response.statusCode != 200) {
        _lastError = 'Apps Script returned HTTP ${response.statusCode}.';
        return _cachedModels;
      }

      final decoded = json.decode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException(
            'Apps Script returned a non-object JSON response.');
      }
      final data = decoded;
      if (data['models'] is! List) {
        throw const FormatException(
            'Apps Script JSON is missing the "models" array.');
      }

      // Parse models
      final List<dynamic> modelsJson = data['models'] as List<dynamic>;
      _cachedModels = modelsJson
          .whereType<Map<String, dynamic>>()
          .expand(AIModel.fromJsonList)
          .where((model) => model.id.isNotEmpty)
          .toList();

      // Parse provider base URLs
      final List<dynamic> providersJson =
          data['providers'] as List<dynamic>? ?? [];
      _cachedBaseUrls = {};
      for (final p in providersJson.whereType<Map<String, dynamic>>()) {
        final provider = p['provider'] as String?;
        final baseUrl = p['baseUrl'] as String?;
        if (provider != null && baseUrl != null) {
          _cachedBaseUrls[provider.trim().toLowerCase()] = baseUrl.trim();
        }
      }

      // Parse shared API keys from Sheet
      final List<dynamic> apiKeysJson = data['apiKeys'] as List<dynamic>? ?? [];
      _cachedApiKeys = {};
      for (final k in apiKeysJson.whereType<Map<String, dynamic>>()) {
        final provider = k['provider'] as String?;
        final apiKey = k['apiKey'] as String?;
        if (provider != null && apiKey != null) {
          _cachedApiKeys[provider.trim().toLowerCase()] = apiKey.trim();
        }
      }

      _lastFetch = DateTime.now();
      _lastError = null;
      return _cachedModels;
    } catch (error) {
      _lastError = 'Could not read the Apps Script model registry: $error';
      // Network/JSON error — return cached models if available.
    }

    // Return cached models if available, otherwise empty
    return _cachedModels;
  }

  /// Synchronous getter for cached base URL (may be empty if not fetched yet).
  static String getBaseUrlSync(String provider) {
    return _cachedBaseUrls[provider] ?? '';
  }

  /// Get the base URL for a given provider.
  static Future<String> getBaseUrl(String provider) async {
    if (_cachedBaseUrls.isEmpty) {
      await fetchModels();
    }
    return _cachedBaseUrls[provider] ?? '';
  }

  /// Get the shared API key for a given provider (from the Google Sheet).
  /// Returns empty string if no shared key is available.
  static Future<String> getApiKey(String provider) async {
    if (_cachedApiKeys.isEmpty) {
      await fetchModels();
    }
    return _cachedApiKeys[provider] ?? '';
  }

  /// Whether a shared API key is available for the provider.
  static Future<bool> hasSharedApiKey(String provider) async {
    final key = await getApiKey(provider);
    return key.isNotEmpty;
  }

  static List<AIModel> get models => _cachedModels;
}

/// Represents a single AI model entry.
class AIModel {
  final String id;
  final String provider;
  final String type;
  final String displayName;
  final String description;

  const AIModel({
    required this.id,
    required this.provider,
    required this.type,
    required this.displayName,
    required this.description,
  });

  bool get supportsImageInput {
    final declaredTypes = type.split(RegExp(r'[,|+/ ]+'));
    return declaredTypes.any(
          (value) =>
              value == 'image' || value == 'vision' || value == 'multimodal',
        ) ||
        (provider == 'google' &&
            id.replaceFirst(RegExp(r'^models/'), '') == 'gemini-3.8-flash');
  }

  bool get supportsTextInput {
    final declaredTypes = type.split(RegExp(r'[,|+/ ]+'));
    return declaredTypes.any(
      (value) => value == 'text' || value == 'multimodal',
    );
  }

  factory AIModel.fromJson(Map<String, dynamic> json) => AIModel(
        id: (json['id'] as String? ?? '').trim(),
        provider:
            (json['provider'] as String? ?? 'google').trim().toLowerCase(),
        type: (json['type'] as String? ?? 'text').trim().toLowerCase(),
        displayName:
            (json['displayName'] as String? ?? json['id'] as String? ?? '')
                .trim(),
        description: (json['description'] as String? ?? '').trim(),
      );

  static List<AIModel> fromJsonList(Map<String, dynamic> json) {
    final ids = _splitList(json['id']);
    if (ids.isEmpty) return const [];

    final types = _splitList(json['type']);
    final provider =
        (json['provider'] as String? ?? 'google').trim().toLowerCase();
    final displayNames = _splitList(json['displayName']);
    final description = (json['description'] as String? ?? '').trim();

    return [
      for (var index = 0; index < ids.length; index++)
        AIModel(
          id: ids[index].replaceFirst(RegExp(r'^models/'), ''),
          provider: provider,
          type: _normaliseType(
            ids[index],
            types.length == ids.length ? types[index] : types.join(','),
          ),
          displayName: displayNames.length == ids.length
              ? displayNames[index]
              : (ids.length == 1 && displayNames.length == 1
                  ? displayNames.first
                  : ids[index]),
          description: description,
        ),
    ];
  }

  static List<String> _splitList(dynamic value) =>
      (value is String ? value : '')
          .split(RegExp(r'[,;|\n]+'))
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)
          .toList();

  static String _normaliseType(String id, String declaredType) {
    final types = _splitList(declaredType);
    final normalisedId = id.replaceFirst(RegExp(r'^models/'), '').toLowerCase();
    if (normalisedId == 'gemini-3.8-flash' ||
        (types.contains('text') &&
            (types.contains('image') || types.contains('vision')))) {
      return 'multimodal';
    }
    return (declaredType.trim().isEmpty ? 'text' : declaredType.trim())
        .toLowerCase();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'provider': provider,
        'type': type,
        'displayName': displayName,
        'description': description,
      };
}
