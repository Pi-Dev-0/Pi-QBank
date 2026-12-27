import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Universal backup for every Pi-QBank preference (favorites, hidden news
/// sources, AI settings, API keys, job tracker, notes, reading progress,
/// pinned tools, etc.).
///
/// The file is a versioned JSON envelope so future app versions can migrate
/// older backups instead of silently misreading them:
/// ```json
/// {
///   "format": "pi-qbank-universal-backup",
///   "version": 1,
///   "createdAt": "2026-12-26T...",
///   "entries": {
///     "favoriteNewspapers": {"type": "stringList", "value": ["..."]}
///   }
/// }
/// ```
class AppBackupService {
  static const String format = 'pi-qbank-universal-backup';
  static const int version = 1;

  /// Reads every key in [SharedPreferences] with its runtime type.
  static Future<Map<String, Map<String, dynamic>>> readEntries() async {
    final prefs = await SharedPreferences.getInstance();
    final entries = <String, Map<String, dynamic>>{};
    for (final key in prefs.getKeys()) {
      final value = prefs.get(key);
      final type = _typeOf(value);
      if (type == null) continue;
      entries[key] = {'type': type, 'value': _normaliseValue(value)};
    }
    return entries;
  }

  /// Serialises all current preferences to a human-readable backup string.
  static Future<String> createBackup({DateTime? now}) async =>
      encodeBackup(await readEntries(), now: now);

  /// Encodes already-read [entries] into the versioned backup JSON envelope.
  static String encodeBackup(Map<String, Map<String, dynamic>> entries,
      {DateTime? now}) {
    final data = <String, dynamic>{
      'format': format,
      'version': version,
      'createdAt': (now ?? DateTime.now()).toIso8601String(),
      'entries': entries,
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// Parses and validates a backup string without applying it.
  ///
  /// Throws [FormatException] with a user-facing message when the file is not
  /// a Pi-QBank backup or is malformed.
  static Map<String, Map<String, dynamic>> parseBackup(String contents) {
    final dynamic decoded;
    try {
      decoded = json.decode(contents);
    } on FormatException catch (e) {
      throw FormatException('Not a valid JSON backup file: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backup file must contain a JSON object.');
    }
    if (decoded['format'] != format) {
      throw const FormatException(
          'This is not a Pi-QBank universal backup file.');
    }
    final versionValue = decoded['version'];
    if (versionValue is! int || versionValue < 1 || versionValue > version) {
      throw FormatException(
          'Unsupported backup version: $versionValue (this app supports 1..$version).');
    }
    final rawEntries = decoded['entries'];
    if (rawEntries is! Map<String, dynamic>) {
      throw const FormatException('Backup file is missing the "entries" map.');
    }

    final entries = <String, Map<String, dynamic>>{};
    rawEntries.forEach((key, value) {
      if (value is! Map<String, dynamic>) {
        throw FormatException('Malformed entry for "$key".');
      }
      final type = value['type'];
      final entryValue = value['value'];
      if (!_supportedTypes.contains(type)) {
        throw FormatException('Unsupported value type "$type" for "$key".');
      }
      if (!_isValidValue(type, entryValue)) {
        throw FormatException('Malformed value for "$key".');
      }
      entries[key] = {'type': type, 'value': _coerceValue(type, entryValue)};
    });
    return entries;
  }

  /// Applies a parsed backup to SharedPreferences.
  ///
  /// Keys in the backup that are absent locally are created; existing keys are
  /// overwritten. Keys not present in the backup are left untouched. Returns
  /// the number of keys written.
  static Future<int> restoreEntries(
      Map<String, Map<String, dynamic>> entries) async {
    final prefs = await SharedPreferences.getInstance();
    for (final entry in entries.entries) {
      final key = entry.key;
      final type = entry.value['type'] as String;
      final value = entry.value['value'];
      switch (type) {
        case 'string':
          await prefs.setString(key, value as String);
        case 'bool':
          await prefs.setBool(key, value as bool);
        case 'int':
          await prefs.setInt(key, value as int);
        case 'double':
          await prefs.setDouble(key, (value as num).toDouble());
        case 'stringList':
          await prefs.setStringList(key, List<String>.from(value as List));
      }
    }
    return entries.length;
  }

  /// Convenience: parse and restore in one step.
  static Future<int> restore(String contents) =>
      restoreEntries(parseBackup(contents));

  static const Set<String> _supportedTypes = {
    'string',
    'bool',
    'int',
    'double',
    'stringList',
  };

  static String? _typeOf(Object? value) {
    if (value is String) return 'string';
    if (value is bool) return 'bool';
    if (value is int) return 'int';
    if (value is double) return 'double';
    if (value is List<String>) return 'stringList';
    if (value is List) {
      // SharedPreferences returns List<dynamic> on some platforms.
      if (value.every((item) => item is String)) return 'stringList';
    }
    return null;
  }

  static Object _normaliseValue(Object? value) =>
      value is List ? value.map((item) => item.toString()).toList() : value!;

  static bool _isValidValue(String? type, dynamic value) {
    switch (type) {
      case 'string':
        return value is String;
      case 'bool':
        return value is bool;
      case 'int':
        return value is int;
      case 'double':
        return value is num;
      case 'stringList':
        return value is List && value.every((item) => item is String);
      default:
        return false;
    }
  }

  static Object _coerceValue(String type, dynamic value) => type == 'double'
      ? (value as num).toDouble()
      : type == 'stringList'
          ? List<String>.from(value as List)
          : value;
}
