import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets/custom_app_bar.dart';

/// A page for shaping the assistant's persona.
///
/// The values written here are read back by [AIPage] (see `tone_*` keys) and
/// injected into the system instruction for new messages.
class PersonalToneSettingPage extends StatefulWidget {
  const PersonalToneSettingPage({super.key});

  @override
  State<PersonalToneSettingPage> createState() =>
      _PersonalToneSettingPageState();
}

/// One editable key/value trait with stable controllers.
///
/// Keeping the controllers alive (instead of creating new ones inside build)
/// preserves focus, cursor position and in-progress text while typing.
class _TraitEntry {
  _TraitEntry({String name = '', String value = ''}) {
    nameController.text = name;
    valueController.text = value;
  }

  final TextEditingController nameController = TextEditingController();
  final TextEditingController valueController = TextEditingController();

  String get name => nameController.text.trim();
  String get value => valueController.text.trim();

  Map<String, String> toJson() => {'trait': name, 'value': value};

  void dispose() {
    nameController.dispose();
    valueController.dispose();
  }
}

class _PersonalToneSettingPageState extends State<PersonalToneSettingPage>
    with TickerProviderStateMixin {
  // Keep these in sync with AIPage._loadPersonalToneSettings().
  static const _kName = 'tone_name';
  static const _kGender = 'tone_gender';
  static const _kRelationship = 'tone_relationship';
  static const _kLanguage = 'tone_language';
  static const _kPurpose = 'tone_purpose';
  static const _kTraits = 'tone_customTraits';
  static const _kPresets = 'custom_saved_presets';

  static const _indigo = Color(0xFF4F46E5);
  static const _violet = Color(0xFF7C3AED);
  static const _ink = Color(0xFF0F172A);
  static const _muted = Color(0xFF64748B);
  static const _border = Color(0xFFE2E8F0);
  static const _canvas = Color(0xFFF5F7FB);

  static const _traitSuggestions = <Map<String, String>>[
    {'trait': 'Formality', 'value': 'Formal'},
    {'trait': 'Empathy', 'value': 'High'},
    {'trait': 'Humor', 'value': 'Moderate'},
    {'trait': 'Conciseness', 'value': 'High'},
    {'trait': 'Creativity', 'value': 'Moderate'},
    {'trait': 'Patience', 'value': 'High'},
  ];

  static const _languageChoices = <String>[
    'English',
    'Bengali',
    'Hindi',
    'Spanish',
    'Arabic',
  ];

  static const _iconChoices = <IconData>[
    Icons.bookmark_rounded,
    Icons.smart_toy_rounded,
    Icons.school_rounded,
    Icons.face_rounded,
    Icons.psychology_rounded,
    Icons.auto_awesome_rounded,
    Icons.code_rounded,
    Icons.brush_rounded,
    Icons.business_rounded,
  ];

  static const _colorChoices = <Color>[
    _violet,
    _indigo,
    Color(0xFF0EA5E9),
    Color(0xFF059669),
    Color(0xFFF59E0B),
    Color(0xFFEC4899),
  ];

  /// Icons used by older versions of this page, decoded by code point.
  static const _legacyIcons = <int, IconData>{
    0xe484: Icons.palette,
    0xe58c: Icons.smart_toy,
    0xe57d: Icons.school,
    0xe25c: Icons.favorite,
    0xe06f: Icons.bookmark,
    0xe5ca: Icons.check_circle,
    0xe000: Icons.error,
    0xe872: Icons.delete_forever,
    0xe838: Icons.star,
    0xe065: Icons.auto_awesome,
    0xe322: Icons.memory,
    0xe7fd: Icons.person,
    0xe62c: Icons.transgender,
    0xe7f0: Icons.people,
    0xe310: Icons.language,
    0xe335: Icons.lightbulb_outline,
    0xe62b: Icons.tune,
    0xe14a: Icons.add_circle_outline,
    0xe31b: Icons.label,
    0xe618: Icons.save,
    0xe06d: Icons.bookmark_add,
  };

  static final List<Map<String, dynamic>> _defaults = [
    {
      'id': 'builtin_custom',
      'name': 'Custom Tone',
      'gender': '',
      'relationship': '',
      'language': '',
      'purpose': '',
      'customTraits': <Map<String, String>>[],
      'source': 'default',
      'iconCodePoint': Icons.palette.codePoint,
      'colorValue': const Color(0xFF9C27B0),
    },
    {
      'id': 'builtin_assistant',
      'name': 'AI Assistant',
      'gender': 'Neutral',
      'relationship': 'Assistant',
      'language': 'English',
      'purpose': 'General assistance, information and task support',
      'customTraits': [
        {'trait': 'Formality', 'value': 'Formal'},
        {'trait': 'Empathy', 'value': 'High'},
        {'trait': 'Conciseness', 'value': 'High'},
      ],
      'source': 'default',
      'iconCodePoint': Icons.smart_toy.codePoint,
      'colorValue': const Color(0xFF2196F3),
    },
    {
      'id': 'builtin_teacher',
      'name': 'Teacher',
      'gender': 'Neutral',
      'relationship': 'Educator',
      'language': 'English',
      'purpose': 'Step-by-step instruction, explanation and guidance',
      'customTraits': [
        {'trait': 'Formality', 'value': 'Academic'},
        {'trait': 'Authority', 'value': 'High'},
        {'trait': 'Clarity', 'value': 'High'},
      ],
      'source': 'default',
      'iconCodePoint': Icons.school.codePoint,
      'colorValue': const Color(0xFF059669),
    },
    {
      'id': 'builtin_friend',
      'name': 'Friend',
      'gender': 'Neutral',
      'relationship': 'Friend',
      'language': 'English',
      'purpose': 'Casual conversation, emotional support, companionship',
      'customTraits': [
        {'trait': 'Formality', 'value': 'Informal'},
        {'trait': 'Humor', 'value': 'Moderate'},
        {'trait': 'Empathy', 'value': 'High'},
      ],
      'source': 'default',
      'iconCodePoint': Icons.favorite.codePoint,
      'colorValue': const Color(0xFFF59E0B),
    },
    {
      'id': 'builtin_bilingual',
      'name': 'Study Buddy',
      'gender': 'Neutral',
      'relationship': 'Tutor',
      'language': 'Bengali',
      'purpose': 'Simple bilingual explanations with solved examples',
      'customTraits': [
        {'trait': 'Clarity', 'value': 'High'},
        {'trait': 'Patience', 'value': 'High'},
      ],
      'source': 'default',
      'iconCodePoint': Icons.psychology.codePoint,
      'colorValue': const Color(0xFF0EA5E9),
    },
    {
      'id': 'builtin_writer',
      'name': 'Creative Writer',
      'gender': 'Neutral',
      'relationship': 'Writing partner',
      'language': 'English',
      'purpose': 'Brainstorming, storytelling and polished writing',
      'customTraits': [
        {'trait': 'Creativity', 'value': 'High'},
        {'trait': 'Humor', 'value': 'Moderate'},
      ],
      'source': 'default',
      'iconCodePoint': Icons.brush.codePoint,
      'colorValue': const Color(0xFFEC4899),
    },
  ];

  final _nameController = TextEditingController();
  final _genderController = TextEditingController();
  final _relationshipController = TextEditingController();
  final _languageController = TextEditingController();
  final _purposeController = TextEditingController();

  List<_TraitEntry> _traits = [];
  List<Map<String, dynamic>> _presets = List<Map<String, dynamic>>.from(_defaults);

  String? _activePresetId;
  bool _isLoading = true;
  bool _dirty = false;

  late final AnimationController _entryController;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _fade = CurvedAnimation(parent: _entryController, curve: Curves.easeOut);
    _slide = Tween<Offset>(begin: const Offset(0, 0.04), end: Offset.zero)
        .animate(_fade);
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;

    _nameController.text = prefs.getString(_kName) ?? '';
    _genderController.text = prefs.getString(_kGender) ?? '';
    _relationshipController.text = prefs.getString(_kRelationship) ?? '';
    _languageController.text = prefs.getString(_kLanguage) ?? '';
    _purposeController.text = prefs.getString(_kPurpose) ?? '';

    _replaceTraits(
      (prefs.getStringList(_kTraits) ?? <String>[]).map((raw) {
        try {
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          return <String, String>{
            'trait': (decoded['trait'] ?? '').toString(),
            'value': (decoded['value'] ?? '').toString(),
          };
        } catch (_) {
          return <String, String>{'trait': '', 'value': ''};
        }
      }),
    );

    final saved = <Map<String, dynamic>>[];
    final rawPresets = prefs.getStringList(_kPresets) ?? <String>[];
    for (var i = 0; i < rawPresets.length; i++) {
      try {
        saved.add(_normalizePreset(
          jsonDecode(rawPresets[i]) as Map<String, dynamic>,
          i,
        ));
      } catch (_) {
        // Skip a corrupt entry instead of breaking the whole page.
      }
    }

    _presets = [..._defaults, ...saved];
    _activePresetId = _findPresetByName(_nameController.text.trim())?['id'] as String?;

    setState(() {
      _dirty = false;
      _isLoading = false;
    });
    _entryController.forward();
  }

  Map<String, dynamic> _normalizePreset(Map<String, dynamic> decoded, int index) {
    final name = (decoded['name'] ?? 'Untitled preset').toString();
    final rawTraits = decoded['customTraits'];
    final traits = <Map<String, String>>[];
    if (rawTraits is List) {
      for (final item in rawTraits) {
        if (item is Map) {
          traits.add(<String, String>{
            'trait': (item['trait'] ?? '').toString(),
            'value': (item['value'] ?? '').toString(),
          });
        }
      }
    }
    return <String, dynamic>{
      ...decoded,
      'id': (decoded['id'] ?? 'legacy_${index}_$name').toString(),
      'name': name,
      'gender': (decoded['gender'] ?? '').toString(),
      'relationship': (decoded['relationship'] ?? '').toString(),
      'language': (decoded['language'] ?? '').toString(),
      'purpose': (decoded['purpose'] ?? '').toString(),
      'customTraits': traits,
      'source': 'user',
      'isCustom': true,
    };
  }

  void _replaceTraits(Iterable<Map<String, String>> items) {
    for (final trait in _traits) {
      trait.dispose();
    }
    _traits = items
        .map((data) => _TraitEntry(
              name: data['trait'] ?? '',
              value: data['value'] ?? '',
            ))
        .toList();
  }

  void _markDirty() {
    if (!mounted) return;
    if (_dirty && _activePresetId == null) return;
    setState(() {
      _dirty = true;
      _activePresetId = null;
    });
  }

  Map<String, dynamic>? _findPresetByName(String name) {
    if (name.isEmpty) return null;
    final wanted = name.toLowerCase();
    for (final preset in _presets) {
      if ((preset['name'] as String? ?? '').toLowerCase() == wanted) {
        return preset;
      }
    }
    return null;
  }

  Map<String, dynamic>? _presetById(String? id) {
    if (id == null) return null;
    for (final preset in _presets) {
      if (preset['id'] == id) return preset;
    }
    return null;
  }

  bool _isUserPreset(Map<String, dynamic> preset) =>
      preset['source'] == 'user' || preset['isUserPreset'] == true;

  IconData _iconFor(Map<String, dynamic> preset) {
    final raw = preset['iconCodePoint'] ?? preset['icon'];
    if (raw is int) {
      for (final icon in _iconChoices) {
        if (icon.codePoint == raw) return icon;
      }
      return _legacyIcons[raw] ?? Icons.star_rounded;
    }
    if (raw is IconData) return raw;
    return Icons.star_rounded;
  }

  Color _colorFor(Map<String, dynamic> preset) {
    final raw = preset['colorValue'] ?? preset['color'];
    if (raw is int) return Color(raw);
    if (raw is Color) return raw;
    return _violet;
  }

  String get _activeLabel {
    final preset = _presetById(_activePresetId);
    if (preset != null) return preset['name'] as String? ?? 'Custom';
    final name = _nameController.text.trim();
    return name.isEmpty ? 'Default Pi AI' : name;
  }

  String get _previewText {
    final buffer = StringBuffer('You are a helpful AI assistant.');
    final name = _nameController.text.trim();
    final gender = _genderController.text.trim();
    final relationship = _relationshipController.text.trim();
    final language = _languageController.text.trim();
    final purpose = _purposeController.text.trim();
    if (name.isNotEmpty) buffer.write(' Your name is $name.');
    if (gender.isNotEmpty) buffer.write(' You identify as $gender.');
    if (relationship.isNotEmpty) buffer.write(' Your role is $relationship.');
    if (language.isNotEmpty) buffer.write(' Always respond strictly in $language.');
    if (purpose.isNotEmpty) buffer.write(' Your main purpose is $purpose.');
    final filled = _traits.where((t) => t.name.isNotEmpty && t.value.isNotEmpty);
    if (filled.isNotEmpty) {
      buffer.write(' Additionally, consider these traits:');
      for (final trait in filled) {
        buffer.write(' ${trait.name}: ${trait.value}.');
      }
    }
    return buffer.toString();
  }

  Future<void> _saveSettings({bool notify = true}) async {
    FocusScope.of(context).unfocus();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kName, _nameController.text.trim());
    await prefs.setString(_kGender, _genderController.text.trim());
    await prefs.setString(_kRelationship, _relationshipController.text.trim());
    await prefs.setString(_kLanguage, _languageController.text.trim());
    await prefs.setString(_kPurpose, _purposeController.text.trim());
    await prefs.setStringList(
      _kTraits,
      _traits.map((trait) => jsonEncode(trait.toJson())).toList(),
    );
    if (!mounted) return;
    setState(() {
      _dirty = false;
      _activePresetId =
          _findPresetByName(_nameController.text.trim())?['id'] as String?;
    });
    if (notify) {
      _snack(
        'Tone saved — it will be used for new messages',
        icon: Icons.check_circle_rounded,
        color: const Color(0xFF059669),
      );
    }
  }

  Future<void> _persistPresets() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = _presets.where(_isUserPreset).map((preset) {
      final traits = (preset['customTraits'] as List?) ?? const <dynamic>[];
      return jsonEncode(<String, dynamic>{
        'id': preset['id'] ?? preset['name'],
        'name': preset['name'] ?? '',
        'gender': preset['gender'] ?? '',
        'relationship': preset['relationship'] ?? '',
        'language': preset['language'] ?? '',
        'purpose': preset['purpose'] ?? '',
        'customTraits': traits.map((trait) {
          final map = trait as Map;
          return <String, String>{
            'trait': (map['trait'] ?? '').toString(),
            'value': (map['value'] ?? '').toString(),
          };
        }).toList(),
        'isCustom': true,
        'source': 'user',
        'iconCodePoint': _iconFor(preset).codePoint,
        'colorValue': _colorFor(preset).value,
      });
    }).toList();
    await prefs.setStringList(_kPresets, encoded);
  }

  void _applyPreset(Map<String, dynamic> preset) {
    FocusScope.of(context).unfocus();
    setState(() {
      _nameController.text = (preset['name'] ?? '').toString();
      _genderController.text = (preset['gender'] ?? '').toString();
      _relationshipController.text = (preset['relationship'] ?? '').toString();
      _languageController.text = (preset['language'] ?? '').toString();
      _purposeController.text = (preset['purpose'] ?? '').toString();
      final rawTraits = preset['customTraits'];
      _replaceTraits(
        rawTraits is List
            ? rawTraits.whereType<Map>().map((trait) => <String, String>{
                  'trait': (trait['trait'] ?? '').toString(),
                  'value': (trait['value'] ?? '').toString(),
                })
            : const <Map<String, String>>[],
      );
      _activePresetId = preset['id'] as String?;
      _dirty = true;
    });
    _snack(
      '${preset['name']} loaded — tap Save to activate it',
      icon: _iconFor(preset),
      color: _colorFor(preset),
      action: SnackBarAction(
        label: 'SAVE',
        textColor: Colors.white,
        onPressed: () => _saveSettings(),
      ),
    );
  }

  Future<bool> _saveCustomPreset(
    String name,
    IconData icon,
    Color color,
  ) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      _snack('Please enter a preset name',
          icon: Icons.error_outline_rounded, color: Colors.red.shade600);
      return false;
    }
    if (_presets.any((preset) =>
        (preset['name'] as String? ?? '').toLowerCase() ==
        trimmed.toLowerCase())) {
      _snack('A preset with that name already exists',
          icon: Icons.error_outline_rounded, color: Colors.red.shade600);
      return false;
    }

    await _saveSettings(notify: false);
    final preset = <String, dynamic>{
      'id': 'user_${DateTime.now().microsecondsSinceEpoch}',
      'name': trimmed,
      'gender': _genderController.text.trim(),
      'relationship': _relationshipController.text.trim(),
      'language': _languageController.text.trim(),
      'purpose': _purposeController.text.trim(),
      'customTraits': _traits.map((trait) => trait.toJson()).toList(),
      'source': 'user',
      'isCustom': true,
      'iconCodePoint': icon.codePoint,
      'colorValue': color.value,
    };
    setState(() {
      _presets.add(preset);
      _activePresetId = preset['id'] as String;
      _dirty = false;
    });
    await _persistPresets();
    if (mounted) {
      _snack('Preset "$trimmed" saved',
          icon: Icons.bookmark_added_rounded, color: _violet);
    }
    return true;
  }

  Future<void> _deletePreset(Map<String, dynamic> preset) async {
    final index = _presets.indexWhere((p) => p['id'] == preset['id']);
    if (index < 0) return;
    setState(() {
      _presets.removeAt(index);
      if (_activePresetId == preset['id']) _activePresetId = null;
    });
    await _persistPresets();
    if (!mounted) return;
    _snack(
      'Preset "${preset['name']}" deleted',
      icon: Icons.delete_outline_rounded,
      color: Colors.red.shade600,
      action: SnackBarAction(
        label: 'UNDO',
        textColor: Colors.white,
        onPressed: () => _restorePreset(index, preset),
      ),
    );
  }

  Future<void> _restorePreset(int index, Map<String, dynamic> preset) async {
    setState(() {
      final safeIndex = index.clamp(0, _presets.length);
      _presets.insert(safeIndex, preset);
    });
    await _persistPresets();
  }

  Future<void> _renamePreset(Map<String, dynamic> preset, String newName) async {
    final index = _presets.indexWhere((p) => p['id'] == preset['id']);
    if (index < 0) return;
    setState(() => _presets[index] = {...preset, 'name': newName});
    await _persistPresets();
    if (mounted) _snack('Preset renamed to "$newName"', icon: Icons.edit_rounded);
  }

  Future<void> _updatePresetFromForm(Map<String, dynamic> preset) async {
    final index = _presets.indexWhere((p) => p['id'] == preset['id']);
    if (index < 0) return;
    setState(() {
      _presets[index] = {
        ...preset,
        'gender': _genderController.text.trim(),
        'relationship': _relationshipController.text.trim(),
        'language': _languageController.text.trim(),
        'purpose': _purposeController.text.trim(),
        'customTraits': _traits.map((trait) => trait.toJson()).toList(),
      };
    });
    await _persistPresets();
    if (mounted) {
      _snack('Preset "${preset['name']}" updated',
          icon: Icons.update_rounded, color: _indigo);
    }
  }

  Future<void> _resetToDefault() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _nameController.clear();
      _genderController.clear();
      _relationshipController.clear();
      _languageController.clear();
      _purposeController.clear();
      _replaceTraits(const <Map<String, String>>[]);
      _activePresetId = null;
      _dirty = false;
    });
    await _saveSettings(notify: false);
    if (mounted) {
      _snack('Restored the default tone', icon: Icons.restart_alt_rounded);
    }
  }

  void _addTrait({String name = '', String value = ''}) {
    if (_traits.length >= 12) {
      _snack('You can add up to 12 traits',
          icon: Icons.info_outline_rounded, color: Colors.amber.shade700);
      return;
    }
    setState(() => _traits.add(_TraitEntry(name: name, value: value)));
    _markDirty();
  }

  void _addSuggestedTrait(Map<String, String> suggestion) {
    final exists = _traits.any((trait) =>
        trait.name.toLowerCase() == (suggestion['trait'] ?? '').toLowerCase());
    if (exists) {
      _snack('That trait is already in the list',
          icon: Icons.info_outline_rounded, color: Colors.amber.shade700);
      return;
    }
    _addTrait(name: suggestion['trait'] ?? '', value: suggestion['value'] ?? '');
  }

  void _removeTrait(int index) {
    FocusScope.of(context).unfocus();
    setState(() => _traits.removeAt(index).dispose());
    _markDirty();
  }

  void _snack(
    String message, {
    IconData icon = Icons.check_circle_rounded,
    Color? color,
    SnackBarAction? action,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          backgroundColor: color ?? _ink,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          margin: const EdgeInsets.all(16),
          action: action,
          duration: const Duration(seconds: 4),
        ),
      );
  }

  Future<bool> _confirmDiscard() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Discard changes?'),
        content: const Text('Your edits have not been saved yet.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _confirmReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Reset to default?'),
        content: const Text(
          'This clears every field and restores the original Pi AI tone. '
          'Your saved presets are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _resetToDefault();
  }

  Future<void> _copyPreview() async {
    await Clipboard.setData(ClipboardData(text: _previewText));
    if (mounted) {
      _snack(
        'Instruction copied to clipboard',
        icon: Icons.content_copy_rounded,
        color: const Color(0xFF0EA5E9),
      );
    }
  }

  void _showSavePresetDialog() {
    final nameController = TextEditingController();
    IconData chosenIcon = Icons.bookmark_rounded;
    Color chosenColor = _violet;
    String? error;

    showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Text('Save as preset'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  maxLength: 28,
                  onChanged: (_) => setDialogState(() => error = null),
                  decoration: InputDecoration(
                    labelText: 'Preset name',
                    hintText: 'e.g., Math Mentor',
                    errorText: error,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('Icon',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _muted)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: _iconChoices.map((icon) {
                    return ChoiceChip(
                      avatar: Icon(icon,
                          size: 17,
                          color: chosenIcon == icon ? Colors.white : _muted),
                      label: const SizedBox(width: 0, height: 0),
                      padding: const EdgeInsets.all(8),
                      selected: chosenIcon == icon,
                      onSelected: (_) =>
                          setDialogState(() => chosenIcon = icon),
                      selectedColor: _violet,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                const Text('Color',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _muted)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  children: _colorChoices.map((color) {
                    final selected = chosenColor == color;
                    return GestureDetector(
                      onTap: () => setDialogState(() => chosenColor = color),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected ? _ink : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          selected ? Icons.check_rounded : null,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _indigo),
              onPressed: () async {
                final name = nameController.text.trim();
                if (name.isEmpty) {
                  setDialogState(() => error = 'Enter a name first');
                  return;
                }
                if (_presets.any((preset) =>
                    (preset['name'] as String? ?? '').toLowerCase() ==
                    name.toLowerCase())) {
                  setDialogState(
                      () => error = 'You already have a preset with this name');
                  return;
                }
                final saved = await _saveCustomPreset(
                  name,
                  chosenIcon,
                  chosenColor,
                );
                if (ctx.mounted && saved) Navigator.pop(ctx, true);
              },
              child: const Text('Save preset'),
            ),
          ],
        ),
      ),
    ).whenComplete(nameController.dispose);
  }

  void _showRenameDialog(Map<String, dynamic> preset) {
    final nameController =
        TextEditingController(text: preset['name']?.toString() ?? '');
    String? error;

    showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Text('Rename preset'),
          content: TextField(
            controller: nameController,
            autofocus: true,
            onChanged: (_) => setDialogState(() => error = null),
            decoration: InputDecoration(
              labelText: 'Preset name',
              errorText: error,
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _indigo),
              onPressed: () {
                final name = nameController.text.trim();
                if (name.isEmpty) {
                  setDialogState(() => error = 'Enter a name first');
                  return;
                }
                if (_presets.any((other) =>
                    other['id'] != preset['id'] &&
                    (other['name'] as String? ?? '').toLowerCase() ==
                        name.toLowerCase())) {
                  setDialogState(
                      () => error = 'Another preset uses this name');
                  return;
                }
                Navigator.pop(ctx, true);
                _renamePreset(preset, name);
              },
              child: const Text('Rename'),
            ),
          ],
        ),
      ),
    ).whenComplete(nameController.dispose);
  }

  void _showDeleteDialog(Map<String, dynamic> preset) {
    showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Delete preset?'),
        content: Text(
          '"${preset['name']}" will be removed from your presets. '
          'You can undo this from the snack bar.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
            child: const Text('Delete'),
          ),
        ],
      ),
    ).then((confirmed) {
      if (confirmed == true) _deletePreset(preset);
    });
  }

  void _showPresetMenu(Map<String, dynamic> preset) {
    final isUser = _isUserPreset(preset);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: CircleAvatar(
                backgroundColor: _colorFor(preset).withAlpha(35),
                child: Icon(_iconFor(preset),
                    color: _colorFor(preset), size: 19),
              ),
              title: Text(
                preset['name']?.toString() ?? 'Preset',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text('Choose an action'),
            ),
            ListTile(
              leading: const Icon(Icons.touch_app_outlined),
              title: const Text('Apply to form'),
              onTap: () {
                Navigator.pop(ctx);
                _applyPreset(preset);
              },
            ),
            if (isUser) ...[
              ListTile(
                leading: const Icon(Icons.update_outlined),
                title: const Text('Overwrite with current settings'),
                onTap: () {
                  Navigator.pop(ctx);
                  _updatePresetFromForm(preset);
                },
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Rename'),
                onTap: () {
                  Navigator.pop(ctx);
                  _showRenameDialog(preset);
                },
              ),
              ListTile(
                leading:
                    Icon(Icons.delete_outline, color: Colors.red.shade600),
                title: Text('Delete',
                    style: TextStyle(color: Colors.red.shade600)),
                onTap: () {
                  Navigator.pop(ctx);
                  _showDeleteDialog(preset);
                },
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _showHelpSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'How personal tone works',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 16),
              _helpRow(Icons.grid_view_rounded, 'Presets',
                  'Start from a ready-made personality, then tweak it.'),
              _helpRow(Icons.badge_outlined, 'Details',
                  'The name, role and language shape every reply. Language also sets the voice locale.'),
              _helpRow(Icons.tune_rounded, 'Traits',
                  'Extra key/value notes the assistant should keep in mind.'),
              _helpRow(Icons.schedule_rounded, 'When it applies',
                  'Saved changes affect new messages only — old chats stay as they are.'),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _indigo),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Got it'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _helpRow(IconData icon, String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: _indigo.withAlpha(22),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: _indigo, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(body,
                    style: const TextStyle(
                        fontSize: 12, color: _muted, height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _entryController.dispose();
    _nameController.dispose();
    _genderController.dispose();
    _relationshipController.dispose();
    _languageController.dispose();
    _purposeController.dispose();
    for (final trait in _traits) {
      trait.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _canvas,
      appBar: CustomAppBar(
        title: 'Personal Tone',
        centerTitle: true,
        showNotification: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline_rounded),
            tooltip: 'How it works',
            onPressed: _showHelpSheet,
          ),
          IconButton(
            icon: const Icon(Icons.restart_alt_rounded),
            tooltip: 'Reset to default',
            onPressed: _confirmReset,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: _indigo),
                  SizedBox(height: 10),
                  Text('Loading your tone…',
                      style: TextStyle(color: _muted, fontSize: 12)),
                ],
              ),
            )
          : PopScope<void>(
              canPop: !_dirty,
              onPopInvokedWithResult: (didPop, result) async {
                if (didPop) return;
                final navigator = Navigator.of(context);
                final shouldPop = await _confirmDiscard();
                if (!shouldPop || !mounted) return;
                navigator.pop();
              },
              child: Column(
                children: [
                  Expanded(child: _buildScrollableContent()),
                  _buildActionBar(),
                ],
              ),
            ),
    );
  }

  Widget _buildScrollableContent() {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHero(),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final presets = _buildPresetSection();
                  final details = _buildDetailsSection();
                  final traits = _buildTraitSection();
                  final preview = _buildPreviewSection();

                  if (constraints.maxWidth >= 940) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              presets,
                              const SizedBox(height: 12),
                              traits,
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            children: [
                              details,
                              const SizedBox(height: 12),
                              preview,
                            ],
                          ),
                        ),
                      ],
                    );
                  }

                  return Column(
                    children: [
                      presets,
                      const SizedBox(height: 12),
                      details,
                      const SizedBox(height: 12),
                      traits,
                      const SizedBox(height: 12),
                      preview,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHero() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_indigo, _violet],
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: _violet.withAlpha(60),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -20,
            top: -28,
            child: Container(
              width: 100,
              height: 100,
              decoration: const BoxDecoration(
                color: Colors.white24,
                shape: BoxShape.circle,
              ),
            ),
          ),
          Positioned(
            right: 40,
            bottom: -36,
            child: Container(
              width: 70,
              height: 70,
              decoration: const BoxDecoration(
                color: Colors.white12,
                shape: BoxShape.circle,
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha(45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.auto_awesome_rounded,
                        color: Colors.white, size: 18),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'PERSONALIZATION',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Make the AI feel like yours',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Pick a preset, then fine-tune it. Changes apply to new messages.',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 11.5,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _heroChip(Icons.check_circle_rounded, 'Active: $_activeLabel'),
                  if (_dirty)
                    _heroChip(Icons.edit_rounded, 'Unsaved changes',
                        color: const Color(0xFFFBBF24)),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroChip(IconData icon, String label, {Color color = Colors.white}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(38),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withAlpha(50)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 12),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard({
    required int step,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required List<Widget> children,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: const Color(0x0A0F172A),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: color.withAlpha(22),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${step.toString().padLeft(2, '0')}  ·  $title',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: _muted,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _buildPresetSection() {
    return _sectionCard(
      step: 1,
      title: 'Quick start',
      subtitle: 'Tap a preset to load it, long-press for more options.',
      icon: Icons.grid_view_rounded,
      color: _violet,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 480 ? 3 : 2;
            final width =
                (constraints.maxWidth - (columns - 1) * 8) / columns;
            final cards = <Widget>[
              ..._presets.map((preset) => _buildPresetCard(preset)),
              _buildAddPresetCard(),
            ];
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final card in cards)
                  SizedBox(width: width, child: card),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildPresetCard(Map<String, dynamic> preset) {
    final active = preset['id'] == _activePresetId;
    final color = _colorFor(preset);
    final icon = _iconFor(preset);
    final isUser = _isUserPreset(preset);

    return InkWell(
      onTap: () => _applyPreset(preset),
      onLongPress: () => _showPresetMenu(preset),
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: active ? color.withAlpha(18) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: active ? color.withAlpha(170) : _border,
            width: active ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: color.withAlpha(30),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, color: color, size: 16),
                ),
                const Spacer(),
                if (active)
                  Icon(Icons.check_circle_rounded, color: color, size: 16),
                if (isUser)
                  InkWell(
                    onTap: () => _showPresetMenu(preset),
                    borderRadius: BorderRadius.circular(12),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.more_vert_rounded,
                          color: _muted, size: 16),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              preset['name']?.toString() ?? 'Preset',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              (preset['purpose']?.toString().isNotEmpty ?? false)
                  ? preset['purpose'] as String
                  : 'A blank canvas for your own tone',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10,
                color: _muted,
                height: 1.25,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddPresetCard() {
    return InkWell(
      onTap: _showSavePresetDialog,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        height: 94,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _indigo.withAlpha(100), width: 1.5),
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_rounded, color: _indigo, size: 22),
            SizedBox(height: 6),
            Text(
              'Save as preset',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _indigo,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailsSection() {
    return _sectionCard(
      step: 2,
      title: 'Personality details',
      subtitle: 'These become the assistant\'s identity and instructions.',
      icon: Icons.badge_outlined,
      color: const Color(0xFF059669),
      children: [
        _buildField(
          controller: _nameController,
          label: 'AI name',
          hint: 'e.g., Study Buddy',
          helper: 'Shown in the chat title and greetings.',
          icon: Icons.badge_outlined,
        ),
        _buildField(
          controller: _genderController,
          label: 'Identity',
          hint: 'e.g., Neutral',
          helper: 'Optional — how the AI describes itself.',
          icon: Icons.person_outline_rounded,
        ),
        _buildField(
          controller: _relationshipController,
          label: 'Relationship / role',
          hint: 'e.g., Friend, Tutor, Colleague',
          helper: 'Sets how the AI relates to you.',
          icon: Icons.groups_outlined,
        ),
        _buildField(
          controller: _languageController,
          label: 'Language',
          hint: 'e.g., English, Bengali',
          helper: 'Controls replies and the voice language.',
          icon: Icons.language_rounded,
        ),
        const SizedBox(height: 2),
        Wrap(
          spacing: 6,
          children: [
            for (final language in _languageChoices)
              ActionChip(
                label: Text(language,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: _languageController.text.trim() == language
                          ? Colors.white
                          : _muted,
                    )),
                backgroundColor: _languageController.text.trim() == language
                    ? _indigo
                    : const Color(0xFFF1F5F9),
                side: BorderSide.none,
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                onPressed: () {
                  setState(() => _languageController.text = language);
                  _markDirty();
                },
              ),
          ],
        ),
        const SizedBox(height: 10),
        _buildField(
          controller: _purposeController,
          label: 'Purpose',
          hint: 'e.g., Help me learn math step by step',
          helper: 'What the AI should focus on helping you with.',
          icon: Icons.lightbulb_outline_rounded,
          maxLines: 3,
          maxLength: 160,
        ),
      ],
    );
  }

  Widget _buildField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required String helper,
    required IconData icon,
    int maxLines = 1,
    int? maxLength,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        maxLength: maxLength,
        onChanged: (_) => _markDirty(),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: helper,
          helperStyle: const TextStyle(fontSize: 10, color: _muted),
          helperMaxLines: 1,
          prefixIcon: Icon(icon, color: _indigo, size: 17),
          filled: true,
          fillColor: const Color(0xFFF8FAFC),
          contentPadding:
              const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _indigo, width: 1.6),
          ),
        ),
      ),
    );
  }

  Widget _buildTraitSection() {
    return _sectionCard(
      step: 3,
      title: 'Custom traits',
      subtitle: 'Small details the AI should remember about your setup.',
      icon: Icons.tune_rounded,
      color: const Color(0xFFF59E0B),
      children: [
        if (_traits.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _border),
            ),
            child: const Column(
              children: [
                Icon(Icons.tune_rounded, color: _muted, size: 24),
                SizedBox(height: 6),
                Text('No traits yet',
                    style: TextStyle(
                        fontWeight: FontWeight.w700, color: _ink, fontSize: 12)),
                SizedBox(height: 2),
                Text('Add one below or tap a suggestion.',
                    style: TextStyle(color: _muted, fontSize: 10.5)),
              ],
            ),
          )
        else
          for (var i = 0; i < _traits.length; i++)
            _buildTraitRow(i, _traits[i]),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => _addTrait(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add custom trait'),
            style: OutlinedButton.styleFrom(
              foregroundColor: _indigo,
              side: BorderSide(color: _indigo.withAlpha(120)),
              padding: const EdgeInsets.symmetric(vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Quick add',
          style: TextStyle(
              fontSize: 10.5, fontWeight: FontWeight.w700, color: _muted),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final suggestion in _traitSuggestions)
              ActionChip(
                avatar: const Icon(Icons.add_rounded, size: 13),
                label: Text(suggestion['trait'] ?? '',
                    style: const TextStyle(fontSize: 10.5)),
                backgroundColor: const Color(0xFFF1F5F9),
                side: BorderSide.none,
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                onPressed: () => _addSuggestedTrait(suggestion),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildTraitRow(int index, _TraitEntry trait) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: const Color(0xFFF59E0B).withAlpha(35),
                child: Text(
                  '${index + 1}',
                  style: const TextStyle(
                    color: Color(0xFFB45309),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                'Trait ${index + 1}',
                style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: _ink),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(Icons.close_rounded, color: Colors.red.shade500),
                tooltip: 'Remove trait',
                visualDensity: VisualDensity.compact,
                onPressed: () => _removeTrait(index),
              ),
            ],
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              final nameField = _buildTraitField(
                controller: trait.nameController,
                label: 'Trait',
                hint: 'e.g., Favorite subject',
                icon: Icons.label_outline_rounded,
              );
              final valueField = _buildTraitField(
                controller: trait.valueController,
                label: 'Value',
                hint: 'e.g., Mathematics',
                icon: Icons.star_border_rounded,
              );
              if (constraints.maxWidth < 400) {
                return Column(
                  children: [
                    nameField,
                    const SizedBox(height: 8),
                    valueField,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: nameField),
                  const SizedBox(width: 8),
                  Expanded(child: valueField),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTraitField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
  }) {
    return TextField(
      controller: controller,
      onChanged: (_) => _markDirty(),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        prefixIcon: Icon(icon, color: _indigo, size: 17),
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _indigo, width: 1.5),
        ),
      ),
    );
  }

  Widget _buildPreviewSection() {
    return _sectionCard(
      step: 4,
      title: 'Live preview',
      subtitle: 'This instruction travels with every new message.',
      icon: Icons.visibility_outlined,
      color: const Color(0xFF0EA5E9),
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.terminal_rounded,
                      color: Color(0xFF38BDF8), size: 14),
                  const SizedBox(width: 6),
                  const Text(
                    'SYSTEM INSTRUCTION',
                    style: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                    ),
                  ),
                  const Spacer(),
                  InkWell(
                    onTap: _copyPreview,
                    borderRadius: BorderRadius.circular(8),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.copy_rounded,
                          color: Colors.white70, size: 15),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _previewText,
                style: const TextStyle(
                  color: Color(0xFFE2E8F0),
                  fontSize: 11.5,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        const Row(
          children: [
            Icon(Icons.info_outline_rounded, size: 14, color: _muted),
            SizedBox(width: 6),
            Expanded(
              child: Text(
                'Saved changes affect new messages only.',
                style: TextStyle(color: _muted, fontSize: 11.5),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActionBar() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(top: BorderSide(color: _border)),
        boxShadow: [
          BoxShadow(
            color: const Color(0x0A0F172A),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final save = FilledButton.icon(
                onPressed: _saveSettings,
                icon: const Icon(Icons.save_rounded, size: 18),
                label: Text(constraints.maxWidth < 460 ? 'Save' : 'Save tone'),
                style: FilledButton.styleFrom(
                  backgroundColor: _indigo,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              );
              final preset = OutlinedButton.icon(
                onPressed: _showSavePresetDialog,
                icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                label: Text(
                    constraints.maxWidth < 460 ? 'Preset' : 'Save as preset'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _violet,
                  side: BorderSide(color: _violet.withAlpha(120)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              );
              if (constraints.maxWidth < 460) {
                return Column(
                  children: [
                    SizedBox(width: double.infinity, child: save),
                    const SizedBox(height: 6),
                    SizedBox(width: double.infinity, child: preset),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: save),
                  const SizedBox(width: 8),
                  Expanded(child: preset),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
