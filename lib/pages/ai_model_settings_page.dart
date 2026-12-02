import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/ai_models_service.dart';
import '../widgets/api_key_dialog.dart' as api_key_dialog;
import '../widgets/custom_app_bar.dart';

/// Settings for the AI provider, models and API credentials.
///
/// All keys written here are read by [AIPage] and the image fallback service;
/// keep the legacy fallbacks intact when changing this page.
class AIModelSettingsPage extends StatefulWidget {
  const AIModelSettingsPage({super.key});

  @override
  State<AIModelSettingsPage> createState() => _AIModelSettingsPageState();
}

class _ProviderOption {
  const _ProviderOption(this.id, this.label, this.icon, this.color);

  final String id;
  final String label;
  final IconData icon;
  final Color color;
}

class _AIModelSettingsPageState extends State<AIModelSettingsPage>
    with TickerProviderStateMixin {
  static const _defaultModel = 'gemini-3.8-flash';

  static const _indigo = Color(0xFF4F46E5);
  static const _violet = Color(0xFF7C3AED);
  static const _ink = Color(0xFF0F172A);
  static const _muted = Color(0xFF64748B);
  static const _border = Color(0xFFE2E8F0);
  static const _canvas = Color(0xFFF5F7FB);

  static const _providers = <_ProviderOption>[
    _ProviderOption('google', 'Google', Icons.g_mobiledata_rounded,
        Color(0xFF4285F4)),
    _ProviderOption('openrouter', 'OpenRouter', Icons.cloud_rounded,
        Color(0xFF7C3AED)),
    _ProviderOption('openai', 'OpenAI', Icons.smart_toy_rounded,
        Color(0xFF059669)),
  ];

  /// Used when the registry has no base URL for a provider yet.
  static const _fallbackBaseUrls = <String, String>{
    'google': 'https://generativelanguage.googleapis.com/v1beta',
    'openrouter': 'https://openrouter.ai/api/v1/chat/completions',
    'openai': 'https://api.openai.com/v1/chat/completions',
  };

  String? _textModel;
  String? _imageModel;
  String _provider = 'google';
  final _baseUrlController = TextEditingController();

  List<AIModel> _allModels = [];
  List<AIModel> _googleModels = [];
  List<AIModel> _openRouterModels = [];
  List<AIModel> _openAIModels = [];
  final Map<String, String> _providerBaseUrls = {};

  List<String> _customModels = [];

  bool _modelsLoading = true;
  String? _modelsError;
  bool _userKeyConfigured = false;
  bool _sharedKeyAvailable = false;
  bool _dirty = false;
  DateTime? _lastSynced;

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
    _initialize();
  }

  Future<void> _initialize() async {
    await _loadSettings();
    await _fetchModels();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;

    final savedImageModel = prefs.getString('global_image_model');
    setState(() {
      _provider = prefs.getString('global_ai_provider') ?? 'google';
      _customModels = prefs.getStringList('custom_ai_models') ?? [];
      _textModel = prefs.getString('global_text_model') ??
          prefs.getString('global_selected_model') ??
          prefs.getString('selected_model') ??
          _defaultModel;
      _imageModel = savedImageModel == null ||
              savedImageModel == 'gemini-2.5-flash' ||
              savedImageModel == 'gemini-2.5-flash-lite' ||
              savedImageModel == 'gemma-4-27b-it'
          ? _defaultModel
          : savedImageModel;
      final savedUrl = prefs.getString('global_ai_base_url');
      _baseUrlController.text = (savedUrl == null || savedUrl.isEmpty)
          ? _fallbackBaseUrls[_provider] ?? ''
          : savedUrl;
      _dirty = false;
    });
  }

  Future<void> _checkApiKeyStatus() async {
    final userKey = await api_key_dialog.getApiKey();
    final sharedKey = await AIModelsService.getApiKey(_provider);
    if (!mounted) return;
    setState(() {
      _userKeyConfigured = userKey != null && userKey.trim().isNotEmpty;
      _sharedKeyAvailable = sharedKey.trim().isNotEmpty;
    });
  }

  Future<void> _fetchModels() async {
    if (!mounted) return;
    setState(() => _modelsLoading = true);
    final models = await AIModelsService.fetchModels(forceRefresh: true);
    if (!mounted) return;

    final urls = <String, String>{};
    for (final provider in _providers) {
      final url = AIModelsService.getBaseUrlSync(provider.id);
      if (url.isNotEmpty) urls[provider.id] = url;
    }

    setState(() {
      _allModels = models;
      _googleModels = models.where((m) => m.provider == 'google').toList();
      _openRouterModels =
          models.where((m) => m.provider == 'openrouter').toList();
      _openAIModels = models.where((m) => m.provider == 'openai').toList();
      _providerBaseUrls
        ..clear()
        ..addAll(urls);
      _modelsError = AIModelsService.lastError;
      _modelsLoading = false;
      _lastSynced = DateTime.now();

      // Keep a custom URL, but follow the registry/default when the field is
      // empty or still holding a stock URL from another provider.
      final current = _baseUrlController.text.trim();
      if (current.isEmpty || _isKnownBaseUrl(current)) {
        _baseUrlController.text = _resolvedBaseUrl(_provider);
      }
    });
    await _checkApiKeyStatus();
    if (mounted && !_entryController.isCompleted) _entryController.forward();
  }

  List<AIModel> get _currentProviderModels {
    switch (_provider) {
      case 'openrouter':
        return _openRouterModels.isNotEmpty ? _openRouterModels : _allModels;
      case 'openai':
        return _openAIModels.isNotEmpty ? _openAIModels : _allModels;
      default:
        return _googleModels.isNotEmpty ? _googleModels : _allModels;
    }
  }

  _ProviderOption get _currentProvider =>
      _providers.firstWhere((p) => p.id == _provider,
          orElse: () => _providers.first);

  bool get _hasKey {
    if (_provider == 'google') {
      return _userKeyConfigured || _sharedKeyAvailable;
    }
    return _sharedKeyAvailable;
  }

  String? get _urlError {
    final url = _baseUrlController.text.trim();
    final uri = Uri.tryParse(url);
    if (url.isEmpty) return 'A base URL is required';
    if (uri == null ||
        !uri.hasScheme ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      return 'Enter a full http(s) URL';
    }
    return null;
  }

  String _resolvedBaseUrl(String provider) =>
      _providerBaseUrls[provider] ??
      _fallbackBaseUrls[provider] ??
      _baseUrlController.text.trim();

  bool _isKnownBaseUrl(String url) =>
      _providerBaseUrls.values.contains(url) ||
      _fallbackBaseUrls.values.contains(url);

  void _markDirty() {
    if (!mounted || _dirty) return;
    setState(() => _dirty = true);
  }

  void _selectProvider(String value) {
    if (value == _provider) return;
    setState(() {
      _provider = value;
      final current = _baseUrlController.text.trim();
      if (current.isEmpty || _isKnownBaseUrl(current)) {
        _baseUrlController.text = _resolvedBaseUrl(value);
      }
      final models = _currentProviderModels;
      final textModels = models.where((m) => m.supportsTextInput).toList();
      final imageModels = models.where((m) => m.supportsImageInput).toList();
      if (textModels.isNotEmpty && !textModels.any((m) => m.id == _textModel)) {
        _textModel = _preferredModel(textModels).id;
      }
      if (imageModels.isNotEmpty &&
          !imageModels.any((m) => m.id == _imageModel)) {
        _imageModel = _preferredModel(imageModels).id;
      }
      _dirty = true;
    });
    _checkApiKeyStatus();
  }

  AIModel _preferredModel(List<AIModel> models) =>
      models.firstWhere((m) => m.id == _defaultModel,
          orElse: () => models.first);

  Future<void> _saveSettings({bool close = false}) async {
    final error = _urlError;
    if (error != null) {
      _snack(error,
          icon: Icons.error_outline_rounded, color: Colors.red.shade600);
      return;
    }
    FocusScope.of(context).unfocus();
    final url = _baseUrlController.text.trim();
    final textModel = _textModel ?? _defaultModel;
    final imageModel = _imageModel ?? _defaultModel;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('global_text_model', textModel);
    await prefs.setString('global_image_model', imageModel);
    await prefs.setString('global_ai_base_url', url);
    await prefs.setStringList('custom_ai_models', _customModels);
    await prefs.setString('global_ai_provider', _provider);
    await prefs.setString('global_selected_model', textModel);
    await prefs.setString('selected_model', textModel);
    if (!mounted) return;
    setState(() => _dirty = false);
    _snack('AI settings saved — new chats will use them',
        icon: Icons.check_circle_rounded, color: const Color(0xFF059669));
    if (close) Navigator.of(context).pop(true);
  }

  Future<void> _resetToDefault() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Reset AI settings?'),
        content: const Text(
          'Provider, models and base URL return to Google defaults. '
          'Your API key and custom models are kept.',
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
    if (confirmed != true || !mounted) return;
    setState(() {
      _provider = 'google';
      _textModel = _defaultModel;
      _imageModel = _defaultModel;
      _baseUrlController.text = _resolvedBaseUrl('google');
      _dirty = true;
    });
    _checkApiKeyStatus();
    _snack('Defaults restored — tap Save to apply', icon: Icons.restart_alt_rounded);
  }

  void _showAddCustomModelDialog() {
    final controller = TextEditingController();
    String? error;

    showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Add custom model'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 48,
            onChanged: (_) => setDialogState(() => error = null),
            decoration: InputDecoration(
              labelText: 'Model ID',
              hintText: 'e.g. gpt-4, claude-3-opus',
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
                final id = controller.text.trim();
                if (id.isEmpty) {
                  setDialogState(() => error = 'Enter a model ID');
                  return;
                }
                if (_customModels.any(
                    (m) => m.toLowerCase() == id.toLowerCase())) {
                  setDialogState(() => error = 'This model is already added');
                  return;
                }
                setState(() => _customModels.add(id));
                _markDirty();
                Navigator.pop(ctx, true);
                _snack('"$id" added to custom models',
                    icon: Icons.add_circle_outline_rounded, color: _violet);
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    ).whenComplete(controller.dispose);
  }

  List<AIModel> _candidateModels({required bool image}) {
    final list = <AIModel>[
      ..._currentProviderModels.where(
        (m) => image ? m.supportsImageInput : m.supportsTextInput,
      ),
    ];
    if (list.isEmpty) list.addAll(_currentProviderModels);

    for (final custom in _customModels) {
      if (!list.any((m) => m.id == custom)) {
        list.add(AIModel(
          id: custom,
          provider: _provider,
          type: 'text',
          displayName: custom,
          description: 'Custom model',
        ));
      }
    }

    final currentId = image ? _imageModel : _textModel;
    if (currentId != null &&
        currentId.isNotEmpty &&
        !list.any((m) => m.id == currentId)) {
      list.insert(
        0,
        AIModel(
          id: currentId,
          provider: _provider,
          type: 'text',
          displayName: currentId,
          description: 'Current selection',
        ),
      );
    }
    return list;
  }

  void _showModelPicker({required bool image}) {
    final searchController = TextEditingController();
    final candidates = _candidateModels(image: image);
    final selectedId = image ? _imageModel : _textModel;

    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final query = searchController.text.trim().toLowerCase();
          final shown = query.isEmpty
              ? candidates
              : candidates
                  .where((m) =>
                      m.id.toLowerCase().contains(query) ||
                      m.displayName.toLowerCase().contains(query) ||
                      m.description.toLowerCase().contains(query))
                  .toList();

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.72,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: TextField(
                      controller: searchController,
                      autofocus: true,
                      onChanged: (_) => setSheetState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Search models…',
                        prefixIcon: const Icon(Icons.search_rounded, size: 19),
                        suffixIcon: searchController.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  searchController.clear();
                                  setSheetState(() {});
                                },
                              ),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: _border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: _border),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: shown.isEmpty
                        ? const Center(
                            child: Text(
                              'No models match your search',
                              style: TextStyle(color: _muted, fontSize: 12.5),
                            ),
                          )
                        : ListView.separated(
                            itemCount: shown.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (_, index) {
                              final model = shown[index];
                              final active = model.id == selectedId;
                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: (active ? _indigo : _muted)
                                      .withAlpha(24),
                                  child: Icon(
                                    image
                                        ? Icons.image_outlined
                                        : Icons.text_fields_rounded,
                                    size: 17,
                                    color: active ? _indigo : _muted,
                                  ),
                                ),
                                title: Text(
                                  model.displayName.isNotEmpty
                                      ? model.displayName
                                      : model.id,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  model.description.isNotEmpty
                                      ? '${model.id} · ${model.description}'
                                      : model.id,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                trailing: active
                                    ? const Icon(Icons.check_circle_rounded,
                                        color: _indigo, size: 20)
                                    : null,
                                onTap: () => Navigator.pop(ctx, model.id),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).then((selected) {
      if (selected != null && mounted) {
        setState(() {
          if (image) {
            _imageModel = selected;
          } else {
            _textModel = selected;
          }
          _dirty = true;
        });
      }
    }).whenComplete(searchController.dispose);
  }

  void _copyBaseUrl() async {
    await Clipboard.setData(
      ClipboardData(text: _baseUrlController.text.trim()),
    );
    if (mounted) {
      _snack('Base URL copied', icon: Icons.copy_rounded, color: _indigo);
    }
  }

  void _snack(
    String message, {
    IconData icon = Icons.check_circle_rounded,
    Color? color,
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
                    fontSize: 12.5,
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
              const Text('About AI settings',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              _helpRow(Icons.hub_rounded, 'Provider',
                  'Google uses the Generative API. OpenRouter and OpenAI use the chat-completions format.'),
              _helpRow(Icons.memory_rounded, 'Models',
                  'Text and image models can differ. Only models that support an input type are listed.'),
              _helpRow(Icons.key_rounded, 'API access',
                  'Your Google key is used for Google. Other providers use shared keys from the registry.'),
              _helpRow(Icons.schedule_rounded, 'When it applies',
                  'Saved settings affect new messages. Current conversations are unchanged.'),
              const SizedBox(height: 16),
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
      padding: const EdgeInsets.only(bottom: 12),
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
                        fontSize: 13, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(body,
                    style: const TextStyle(
                        fontSize: 11.5, color: _muted, height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _entryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _canvas,
      appBar: CustomAppBar(
        title: 'AI & API Settings',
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
            tooltip: 'Reset to defaults',
            onPressed: _resetToDefault,
          ),
        ],
      ),
      body: PopScope<void>(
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
            Expanded(
              child: FadeTransition(
                opacity: _fade,
                child: SlideTransition(
                  position: _slide,
                  child: SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildHero(),
                        const SizedBox(height: 12),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final provider = _buildProviderSection();
                            final api = _buildApiSection();
                            final models = _buildModelsSection();
                            final custom = _buildCustomModelsSection();

                            if (constraints.maxWidth >= 940) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      children: [
                                        provider,
                                        const SizedBox(height: 12),
                                        api,
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      children: [
                                        models,
                                        const SizedBox(height: 12),
                                        custom,
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }

                            return Column(
                              children: [
                                provider,
                                const SizedBox(height: 12),
                                models,
                                const SizedBox(height: 12),
                                api,
                                const SizedBox(height: 12),
                                custom,
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            _buildActionBar(),
          ],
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
                    child: const Icon(Icons.tune_rounded,
                        color: Colors.white, size: 18),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'AI SETTINGS',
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
                'Models & connections',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Pick a provider, choose models and manage access.',
                style: TextStyle(
                    color: Colors.white70, fontSize: 11.5, height: 1.35),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _heroChip(_currentProvider.icon, _currentProvider.label),
                  _heroChip(
                    _hasKey ? Icons.key_rounded : Icons.key_off_rounded,
                    _hasKey ? 'API key ready' : 'No API key',
                    color: _hasKey ? Colors.white : const Color(0xFFFBBF24),
                  ),
                  if (_dirty)
                    const _HeroChip(
                      icon: Icons.edit_rounded,
                      label: 'Unsaved changes',
                      color: Color(0xFFFBBF24),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroChip(IconData icon, String label, {Color color = Colors.white}) {
    return _HeroChip(icon: icon, label: label, color: color);
  }

  Widget _buildProviderSection() {
    return _sectionCard(
      step: 1,
      title: 'AI provider',
      subtitle: 'Choose which service answers new messages.',
      icon: Icons.hub_rounded,
      color: _indigo,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in _providers) _providerChip(option),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _border),
          ),
          child: Row(
            children: [
              Icon(Icons.link_rounded, size: 15, color: _currentProvider.color),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Endpoint for this provider',
                      style: TextStyle(fontSize: 10, color: _muted),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _resolvedBaseUrl(_provider),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                  ],
                ),
              ),
              InkWell(
                onTap: _copyBaseUrl,
                borderRadius: BorderRadius.circular(8),
                child: const Padding(
                  padding: EdgeInsets.all(5),
                  child: Icon(Icons.copy_rounded, size: 15, color: _muted),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _providerChip(_ProviderOption option) {
    final selected = _provider == option.id;
    return ChoiceChip(
      avatar: Icon(option.icon,
          size: 16, color: selected ? Colors.white : option.color),
      label: Text(option.label,
          style: TextStyle(
            fontSize: 11.5,
            color: selected ? Colors.white : _ink,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          )),
      selected: selected,
      selectedColor: option.color,
      backgroundColor: const Color(0xFFF8FAFC),
      side: BorderSide(color: _border),
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      onSelected: (_) => _selectProvider(option.id),
    );
  }

  Widget _buildApiSection() {
    return _sectionCard(
      step: 2,
      title: 'API access',
      subtitle: 'Endpoint and credentials used for requests.',
      icon: Icons.key_rounded,
      color: const Color(0xFFF59E0B),
      children: [
        TextField(
          controller: _baseUrlController,
          onChanged: (_) => _markDirty(),
          decoration: InputDecoration(
            labelText: 'Base URL',
            hintText: 'https://…',
            helperText: 'Requests are sent relative to this URL',
            helperStyle: const TextStyle(fontSize: 10, color: _muted),
            errorText: _urlError,
            prefixIcon: const Icon(Icons.link_rounded,
                color: _indigo, size: 17),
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
              borderSide: const BorderSide(color: _indigo, width: 1.5),
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () {
              setState(() => _baseUrlController.text = _resolvedBaseUrl(_provider));
              _markDirty();
            },
            icon: const Icon(Icons.restart_alt_rounded, size: 15),
            label: const Text('Use default URL',
                style: TextStyle(fontSize: 11.5)),
            style: TextButton.styleFrom(foregroundColor: _indigo),
          ),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _hasKey
                ? const Color(0xFF059669).withAlpha(18)
                : const Color(0xFFF59E0B).withAlpha(20),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _hasKey
                  ? const Color(0xFF059669).withAlpha(70)
                  : const Color(0xFFF59E0B).withAlpha(90),
            ),
          ),
          child: Row(
            children: [
              Icon(
                _hasKey ? Icons.key_rounded : Icons.key_off_rounded,
                size: 20,
                color: _hasKey
                    ? const Color(0xFF059669)
                    : const Color(0xFFB45309),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _hasKey ? 'API key ready' : 'No API key configured',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _provider == 'google'
                          ? 'Your Google key or the shared key will be used.'
                          : 'The shared key for this provider will be used.',
                      style: const TextStyle(fontSize: 10.5, color: _muted),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _manageApiKey,
                style: TextButton.styleFrom(
                    foregroundColor: _indigo,
                    padding: const EdgeInsets.symmetric(horizontal: 8)),
                child: const Text('Manage',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _manageApiKey() {
    api_key_dialog.showApiKeyDialog(context);
    // The dialog saves asynchronously; refresh the status shortly after.
    Future.delayed(const Duration(milliseconds: 700), _checkApiKeyStatus);
  }

  Widget _buildModelsSection() {
    return _sectionCard(
      step: 3,
      title: 'Models',
      subtitle: 'Text and image can use different models.',
      icon: Icons.memory_rounded,
      color: const Color(0xFF0EA5E9),
      children: [
        Row(
          children: [
            const Text('Model registry',
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700, color: _ink)),
            const Spacer(),
            if (_lastSynced != null && !_modelsLoading)
              Text(
                'Synced ${_timeLabel(_lastSynced!)}',
                style: const TextStyle(fontSize: 10, color: _muted),
              ),
            IconButton(
              tooltip: 'Refresh models',
              icon: const Icon(Icons.refresh_rounded, size: 18),
              color: _indigo,
              visualDensity: VisualDensity.compact,
              onPressed: _fetchModels,
            ),
          ],
        ),
        if (_modelsLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text('Loading models…',
                      style: TextStyle(fontSize: 11.5, color: _muted)),
                ],
              ),
            ),
          )
        else ...[
          if (_modelsError != null)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withAlpha(22),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline_rounded,
                      size: 16, color: Color(0xFFB45309)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _modelsError!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5, color: Color(0xFFB45309)),
                    ),
                  ),
                ],
              ),
            ),
          Text(
            '${_currentProviderModels.length} models for ${_currentProvider.label}',
            style: const TextStyle(fontSize: 10.5, color: _muted),
          ),
          const SizedBox(height: 8),
          _modelTile(
            label: 'Text model',
            icon: Icons.text_fields_rounded,
            id: _textModel,
            onTap: () => _showModelPicker(image: false),
            color: _indigo,
          ),
          const SizedBox(height: 8),
          _modelTile(
            label: 'Image model',
            icon: Icons.image_outlined,
            id: _imageModel,
            onTap: () => _showModelPicker(image: true),
            color: const Color(0xFF0EA5E9),
          ),
        ],
      ],
    );
  }

  String _timeLabel(DateTime time) {
    final minutes = DateTime.now().difference(time).inMinutes;
    if (minutes < 1) return 'just now';
    if (minutes < 60) return '$minutes min ago';
    return '${minutes ~/ 60} h ago';
  }

  String _modelLabel(String? id) {
    if (id == null || id.isEmpty) return 'Not selected';
    for (final model in _allModels) {
      if (model.id == id && model.displayName.isNotEmpty) {
        return model.displayName;
      }
    }
    return id;
  }

  Widget _modelTile({
    required String label,
    required IconData icon,
    required String? id,
    required VoidCallback onTap,
    required Color color,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _border),
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: color.withAlpha(26),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: color, size: 17),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: const TextStyle(fontSize: 10, color: _muted)),
                  const SizedBox(height: 2),
                  Text(
                    _modelLabel(id),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  if (id != null && id.isNotEmpty && id != _modelLabel(id))
                    Text(
                      id,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10, color: _muted),
                    ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: _muted, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomModelsSection() {
    return _sectionCard(
      step: 4,
      title: 'Custom models',
      subtitle: 'Extra model IDs you can select from the picker.',
      icon: Icons.add_circle_outline_rounded,
      color: _violet,
      children: [
        if (_customModels.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _border),
            ),
            child: const Text(
              'No custom models yet — add one if your provider supports a model '
              'that is not in the registry.',
              style: TextStyle(fontSize: 11, color: _muted),
            ),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final model in _customModels)
                InkWell(
                  onTap: () {
                    setState(() => _textModel = model);
                    _markDirty();
                    _snack('"$model" selected as text model',
                        icon: Icons.check_rounded, color: _violet);
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Chip(
                    label: Text(model,
                        style: const TextStyle(fontSize: 11)),
                    backgroundColor: const Color(0xFFF1F5F9),
                    side: BorderSide.none,
                    visualDensity: VisualDensity.compact,
                    onDeleted: () {
                      setState(() => _customModels.remove(model));
                      _markDirty();
                    },
                  ),
                ),
            ],
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _showAddCustomModelDialog,
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('Add model', style: TextStyle(fontSize: 11.5)),
            style: TextButton.styleFrom(foregroundColor: _indigo),
          ),
        ),
      ],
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
                label: Text(
                    constraints.maxWidth < 460 ? 'Save' : 'Save settings'),
                style: FilledButton.styleFrom(
                  backgroundColor: _indigo,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              );
              final close = OutlinedButton.icon(
                onPressed: () => _saveSettings(close: true),
                icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                label: Text(
                    constraints.maxWidth < 460 ? 'Save & close' : 'Save & close'),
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
                    SizedBox(width: double.infinity, child: close),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: save),
                  const SizedBox(width: 8),
                  Expanded(child: close),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _HeroChip extends StatelessWidget {
  const _HeroChip({
    required this.icon,
    required this.label,
    this.color = Colors.white,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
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
          Text(label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              )),
        ],
      ),
    );
  }
}
