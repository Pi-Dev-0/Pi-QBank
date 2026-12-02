import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:pi_qbank/models/chat_message_model.dart';
import 'package:pi_qbank/services/ai_models_service.dart';
import 'package:pi_qbank/services/chat_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/math_rich_text.dart';
import '../widgets/api_key_dialog.dart';
import '../widgets/app_drawer.dart';
import '../widgets/image_generation_loader.dart';
import 'ai_model_settings_page.dart';
import 'full_screen_image_page.dart';
import 'personal_tone_setting_page.dart';

class AIPage extends StatefulWidget {
  const AIPage({super.key});

  @override
  State<AIPage> createState() => _AIPageState();
}

class _AIPageState extends State<AIPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const String _defaultVisionModel = 'gemini-3.8-flash';
  static const Color _primaryIndigo = Color(0xFF4F46E5);
  static const Color _primaryViolet = Color(0xFF7C3AED);

  final TextEditingController _controller = TextEditingController();
  final TextEditingController _historySearchController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  final List<_ChatEntry> _messages = [];
  int _nextMessageId = 0;

  bool _isLoading = false;
  int _activeRequestId = 0;
  bool _showScrollToBottom = false;

  late FlutterTts flutterTts;
  bool _ttsAvailable = false;

  bool get _ttsSupported =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows;

  XFile? _selectedImage;
  int? _speakingMessageIndex;
  late AnimationController _animationController;
  final ChatHistoryService _chatHistoryService = ChatHistoryService();
  List<List<ChatMessageModel>> _chatHistory = [];
  bool _isShowingHistory = false;
  int? _currentChatIndex;
  bool _isHistoryLoaded = false;

  // Personal Tone Settings
  String _toneName = '';
  String _toneGender = '';
  String _toneRelationship = '';
  String _toneLanguage = '';
  String _tonePurpose = '';
  List<Map<String, String>> _customTraits = [];
  String _textModel = '';
  String _imageModel = '';
  String _baseUrl = '';
  String _provider = 'google';
  String? _googlePreviousInteractionId;

  // Available models from Apps Script
  List<AIModel> _availableModels = [];
  bool _modelsLoading = true;
  String? _modelsError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_handleScroll);
    _controller.addListener(_handleComposerTextChanged);
    _startNewChatOnLaunch();
    flutterTts = FlutterTts();
    _loadPersonalToneSettings().then((_) {
      if (mounted) _initTts();
    });
    _fetchModels(forceRefresh: true);

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  void _handleComposerTextChanged() {
    if (mounted) setState(() {});
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    final offset = _scrollController.offset;
    final shouldShow = (maxExtent - offset) > 180;
    if (shouldShow != _showScrollToBottom && mounted) {
      setState(() => _showScrollToBottom = shouldShow);
    }
  }

  Future<void> _initTts() async {
    if (!_ttsSupported) {
      _ttsAvailable = false;
      return;
    }

    try {
      final languageCode =
          _toneLanguage.isNotEmpty ? _getLanguageCode(_toneLanguage) : 'en-US';
      final isLanguageAvailable =
          await flutterTts.isLanguageAvailable(languageCode);

      if (isLanguageAvailable) {
        await flutterTts.setLanguage(languageCode);
      } else {
        await flutterTts.setLanguage('en-US');
      }

      await flutterTts.setSpeechRate(0.5);
      await flutterTts.setVolume(1.0);
      await flutterTts.setPitch(1.0);
      if (mounted) {
        setState(() => _ttsAvailable = true);
      }
    } catch (e) {
      debugPrint('TTS is unavailable: $e');
      _ttsAvailable = false;
    }
  }

  String _getLanguageCode(String languageName) {
    switch (languageName.toLowerCase()) {
      case 'bengali':
        return 'bn-BD';
      case 'english':
        return 'en-US';
      default:
        return 'en-US';
    }
  }

  Future<void> _speak(String text) async {
    if (!_ttsAvailable) return;
    try {
      if (text.isNotEmpty) {
        await flutterTts.speak(text);
      }
      flutterTts.setCompletionHandler(() {
        if (mounted) {
          setState(() => _speakingMessageIndex = null);
        }
      });
    } catch (e) {
      debugPrint('TTS speak failed: $e');
      if (mounted) {
        setState(() => _speakingMessageIndex = null);
      }
    }
  }

  Future<void> _stop() async {
    await _stopTts();
    if (mounted) {
      setState(() => _speakingMessageIndex = null);
    }
  }

  Future<void> _stopTts() async {
    if (!_ttsAvailable) return;
    try {
      await flutterTts.stop();
    } catch (e) {
      debugPrint('TTS stop failed: $e');
    }
  }

  Future<void> _loadChatHistory() async {
    _chatHistory = await _chatHistoryService.loadChatHistory();
    if (!mounted) return;
    setState(() => _isHistoryLoaded = true);
  }

  void _startNewChatOnLaunch() {
    setState(() {
      _messages.clear();
      _selectedImage = null;
      _isLoading = false;
      _speakingMessageIndex = null;
      _isShowingHistory = false;
      _currentChatIndex = null;
      _isHistoryLoaded = false;
      _googlePreviousInteractionId = null;
    });
    _loadChatHistory();
  }

  Future<void> _saveCurrentChat() async {
    if (_messages.isEmpty) return;
    final chatMessageModels = _messages
        .map((msg) => ChatMessageModel(
              text: msg.text,
              isUser: msg.isUser,
              imagePath: msg.imagePath,
              base64Image: msg.base64Image,
              userImageBase64: msg.userImageBase64,
              userImageMimeType: msg.userImageMimeType,
            ))
        .toList();

    if (_currentChatIndex != null) {
      await _chatHistoryService.updateChat(
          _currentChatIndex!, chatMessageModels);
    } else {
      final newChatIndex =
          await _chatHistoryService.saveChat(chatMessageModels);
      if (!mounted) return;
      setState(() => _currentChatIndex = newChatIndex);
    }
    await _loadChatHistory();
  }

  Future<void> _startNewChat() async {
    _activeRequestId++;
    await _stop();
    await _saveCurrentChat();
    if (!mounted) return;
    setState(() {
      _messages.clear();
      _selectedImage = null;
      _isLoading = false;
      _speakingMessageIndex = null;
      _isShowingHistory = false;
      _currentChatIndex = null;
      _googlePreviousInteractionId = null;
      _showScrollToBottom = false;
    });
    _scrollToBottom();
  }

  Future<void> _viewChatHistory(int index) async {
    _activeRequestId++;
    await _stop();
    await _saveCurrentChat();
    if (!mounted) return;
    setState(() {
      _currentChatIndex = index;
      _messages.clear();
      _googlePreviousInteractionId = null;
      _isLoading = false;
      _messages.addAll(_chatHistory[index].map((model) => _ChatEntry(
            id: _nextMessageId++,
            text: model.text,
            isUser: model.isUser,
            imagePath: model.imagePath,
            base64Image: model.base64Image,
            userImageBase64: model.userImageBase64,
            userImageMimeType: model.userImageMimeType,
          )));
      _isShowingHistory = false;
    });
    _scrollToBottom();
  }

  Future<void> _loadPersonalToneSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _toneName = prefs.getString('tone_name') ?? '';
      _toneGender = prefs.getString('tone_gender') ?? '';
      _toneRelationship = prefs.getString('tone_relationship') ?? '';
      _toneLanguage = prefs.getString('tone_language') ?? '';
      _tonePurpose = prefs.getString('tone_purpose') ?? '';

      final customTraitsJson = prefs.getStringList('tone_customTraits');
      if (customTraitsJson != null) {
        _customTraits = customTraitsJson
            .map((jsonString) =>
                Map<String, String>.from(jsonDecode(jsonString)))
            .toList();
      } else {
        _customTraits = [];
      }
      _textModel = prefs.getString('global_text_model') ?? '';
      final savedImageModel = prefs.getString('global_image_model');
      _imageModel = savedImageModel == null ||
              savedImageModel == 'gemini-2.5-flash' ||
              savedImageModel == 'gemini-2.5-flash-lite' ||
              savedImageModel == 'gemma-4-27b-it'
          ? _defaultVisionModel
          : savedImageModel;
      _baseUrl = prefs.getString('global_ai_base_url') ?? '';
      _provider = prefs.getString('global_ai_provider') ?? 'google';
    });
  }

  Future<void> _fetchModels({bool forceRefresh = false}) async {
    final models =
        await AIModelsService.fetchModels(forceRefresh: forceRefresh);
    if (!mounted) return;
    setState(() {
      _availableModels = models;
      _modelsLoading = false;
      _modelsError = AIModelsService.lastError;
      if (models.isNotEmpty) {
        if (_textModel.isEmpty ||
            !models.any((m) => m.id == _textModel && m.supportsTextInput)) {
          final textModels = models.where((m) => m.supportsTextInput).toList();
          if (textModels.isNotEmpty) {
            _textModel = textModels.first.id;
            _provider = textModels.first.provider;
          }
        }
        if (_imageModel.isEmpty ||
            !models.any((m) => m.id == _imageModel && m.supportsImageInput)) {
          final imageModels =
              models.where((m) => m.supportsImageInput).toList();
          if (imageModels.isNotEmpty) _imageModel = imageModels.first.id;
        }
        if (_baseUrl.isEmpty) {
          _baseUrl = AIModelsService.getBaseUrlSync(_provider);
        }
      }
    });
  }

  String get _activeModelId {
    final raw = _selectedImage != null ? _imageModel : _textModel;
    return raw.trim().isEmpty ? _defaultVisionModel : raw.trim();
  }

  String get _activeModelDisplayName {
    final activeId = _activeModelId;
    for (final m in _availableModels) {
      if (m.id == activeId) return m.displayName;
    }
    return activeId;
  }

  void _showModelSelector() {
    final isImage = _selectedImage != null;
    final currentModel = _activeModelId;
    final requestedType = isImage ? 'image' : 'text';
    final typedModels = requestedType == 'image'
        ? _availableModels.where((model) => model.supportsImageInput).toList()
        : _availableModels.where((model) => model.supportsTextInput).toList();
    final availableModels = typedModels.isNotEmpty
        ? typedModels
        : [
            AIModel(
              id: currentModel,
              provider: _provider,
              type: requestedType,
              displayName: currentModel,
              description: 'Active configured model',
            ),
          ];

    var searchQuery = '';

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final filtered = searchQuery.trim().isEmpty
              ? availableModels
              : availableModels.where((m) {
                  final q = searchQuery.toLowerCase();
                  return m.displayName.toLowerCase().contains(q) ||
                      m.id.toLowerCase().contains(q) ||
                      m.provider.toLowerCase().contains(q);
                }).toList();

          return DraggableScrollableSheet(
            initialChildSize: 0.72,
            minChildSize: 0.45,
            maxChildSize: 0.92,
            expand: false,
            builder: (ctx, scrollCtrl) {
              return Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: Column(
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 10, bottom: 6),
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 6, 12, 8),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: _primaryIndigo.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.auto_awesome_rounded,
                              color: _primaryIndigo,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Select AI Model',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                Text(
                                  isImage
                                      ? 'Vision models for image questions'
                                      : 'Text & reasoning models',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'AI Model Settings',
                            icon: const Icon(Icons.settings_outlined),
                            onPressed: () {
                              Navigator.pop(ctx);
                              _openModelSettings();
                            },
                          ),
                          IconButton(
                            tooltip: 'Refresh models',
                            icon: const Icon(Icons.refresh_rounded),
                            onPressed: () async {
                              setState(() => _modelsLoading = true);
                              setSheetState(() {});
                              await _fetchModels(forceRefresh: true);
                              if (ctx.mounted) setSheetState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: TextField(
                        onChanged: (v) => setSheetState(() => searchQuery = v),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Filter models by name or provider…',
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                          filled: true,
                          fillColor: const Color(0xFFF1F5F9),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    if (_modelsLoading)
                      const Expanded(
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else
                      Expanded(
                        child: ListView.builder(
                          controller: scrollCtrl,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                          itemCount: filtered.length,
                          itemBuilder: (_, i) {
                            final model = filtered[i];
                            final isSelected = model.id == currentModel;
                            final provColor = _providerColor(model.provider);
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? _primaryIndigo.withOpacity(0.08)
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isSelected
                                      ? _primaryIndigo
                                      : const Color(0xFFE2E8F0),
                                  width: isSelected ? 1.6 : 1,
                                ),
                              ),
                              child: ListTile(
                                onTap: () {
                                  setState(() {
                                    if (model.id != currentModel) {
                                      _googlePreviousInteractionId = null;
                                    }
                                    if (isImage) {
                                      _imageModel = model.id;
                                    } else {
                                      _textModel = model.id;
                                    }
                                    _provider = model.provider;
                                  });
                                  Navigator.pop(ctx);
                                },
                                leading: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: provColor.withOpacity(0.14),
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Icon(
                                    model.supportsImageInput
                                        ? Icons.visibility_rounded
                                        : Icons.psychology_rounded,
                                    color: provColor,
                                    size: 20,
                                  ),
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        model.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14.5,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: provColor.withOpacity(0.12),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        model.provider.toUpperCase(),
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: provColor,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: model.description.isEmpty
                                    ? null
                                    : Text(
                                        model.description,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                trailing: isSelected
                                    ? const Icon(
                                        Icons.check_circle_rounded,
                                        color: _primaryIndigo,
                                      )
                                    : null,
                              ),
                            );
                          },
                        ),
                      ),
                    if (!_modelsLoading &&
                        _availableModels.isEmpty &&
                        _modelsError != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                        child: Text(
                          _modelsError!,
                          style: TextStyle(
                            color: Theme.of(ctx).colorScheme.error,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Color _providerColor(String provider) {
    switch (provider) {
      case 'google':
        return const Color(0xFF2563EB);
      case 'openrouter':
        return const Color(0xFF7C3AED);
      case 'openai':
        return const Color(0xFF059669);
      default:
        return const Color(0xFF64748B);
    }
  }

  static const Map<String, String> _defaultBaseUrls = {
    'google': 'https://generativelanguage.googleapis.com/v1beta',
    'openrouter': 'https://openrouter.ai/api/v1/chat/completions',
    'openai': 'https://api.openai.com/v1/chat/completions',
  };

  String _baseUrlFor(String provider) {
    final cached = AIModelsService.getBaseUrlSync(provider).trim();
    if (cached.isNotEmpty) return cached;
    if (provider == _provider && _baseUrl.trim().isNotEmpty) {
      return _baseUrl.trim();
    }
    return _defaultBaseUrls[provider] ?? '';
  }

  void _rememberUsedModel(String? model, String? provider) {
    if (model == null) return;
    if (_selectedImage != null) {
      _imageModel = model;
    } else {
      _textModel = model;
    }
    if (provider == null) return;
    _provider = provider;
    final cached = AIModelsService.getBaseUrlSync(provider).trim();
    _baseUrl =
        cached.isNotEmpty ? cached : (_defaultBaseUrls[provider] ?? _baseUrl);
  }

  Future<bool> _offerTextAsDefault(
    BuildContext context,
    String model,
    String provider,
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
          '$provider · $model সফলভাবে উত্তর দিয়েছে। এটিকে ভবিষ্যতের জন্য ডিফল্ট হিসেবে সেট করবেন?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('না'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: _primaryIndigo,
              foregroundColor: Colors.white,
            ),
            child: const Text('হ্যাঁ, সেট করুন'),
          ),
        ],
      ),
    );

    if (use != true) return false;

    final prefs = await SharedPreferences.getInstance();
    final baseUrl = _baseUrlFor(provider);
    await prefs.setString('global_ai_provider', provider);
    await prefs.setString('global_text_model', model);
    await prefs.setString('global_selected_model', model);
    await prefs.setString('selected_model', model);
    await prefs.setString('global_ai_base_url', baseUrl);

    if (mounted) {
      setState(() {
        _provider = provider;
        _textModel = model;
        _baseUrl = baseUrl;
      });
    }
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.removeListener(_handleScroll);
    _controller.removeListener(_handleComposerTextChanged);
    _focusNode.unfocus();
    _focusNode.dispose();
    _scrollController.dispose();
    _controller.dispose();
    _historySearchController.dispose();
    _stopTts();
    _animationController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _pickImage({ImageSource source = ImageSource.gallery}) async {
    try {
      final picker = ImagePicker();
      final XFile? image = await picker.pickImage(source: source);
      if (image != null && mounted) {
        setState(() => _selectedImage = image);
      }
    } catch (_) {
      if (mounted) {
        _showToast('Could not pick image on this device.');
      }
    }
  }

  Future<void> _showImageSourcePicker() async {
    if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
      await _pickImage(source: ImageSource.gallery);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Attach Question Image',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _AttachmentSourceTile(
                      icon: Icons.photo_library_rounded,
                      label: 'Gallery',
                      subtitle: 'Choose saved image',
                      color: _primaryIndigo,
                      onTap: () {
                        Navigator.pop(ctx);
                        _pickImage(source: ImageSource.gallery);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _AttachmentSourceTile(
                      icon: Icons.camera_alt_rounded,
                      label: 'Camera',
                      subtitle: 'Snap a question',
                      color: const Color(0xFF0EA5E9),
                      onTap: () {
                        Navigator.pop(ctx);
                        _pickImage(source: ImageSource.camera);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _mimeTypeForPath(String path) {
    final extension = path.split('?').first.split('.').last.toLowerCase();
    switch (extension) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'bmp':
        return 'image/bmp';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      case 'jpg':
      case 'jpeg':
      default:
        return 'image/jpeg';
    }
  }

  String _mimeTypeForMessage(_ChatEntry message) {
    return message.userImageMimeType ??
        _mimeTypeForPath(message.imagePath ?? '');
  }

  String? _interactionText(dynamic response) {
    if (response is! Map<String, dynamic>) return null;
    final outputText = response['output_text'];
    if (outputText is String && outputText.trim().isNotEmpty) {
      return outputText.trim();
    }

    final steps = response['steps'];
    if (steps is! List) return null;
    final text = StringBuffer();
    for (final step in steps) {
      if (step is! Map<String, dynamic> || step['type'] != 'model_output') {
        continue;
      }
      final content = step['content'];
      if (content is List) {
        for (final part in content) {
          if (part is Map<String, dynamic> && part['text'] is String) {
            text.write(part['text']);
          }
        }
      }
    }
    final result = text.toString().trim();
    return result.isEmpty ? null : result;
  }

  void _cancelActiveGeneration() {
    if (!_isLoading) return;
    setState(() {
      _activeRequestId++;
      _isLoading = false;
    });
    _showToast('Generation stopped.');
  }

  Future<void> _retryLastMessage() async {
    if (_isLoading) return;

    final errorIndex = _messages.lastIndexWhere((message) => message.isError);
    if (errorIndex < 0 || errorIndex != _messages.length - 1) return;

    _ChatEntry? userMessage;
    for (var index = errorIndex - 1; index >= 0; index--) {
      if (_messages[index].isUser) {
        userMessage = _messages[index];
        break;
      }
    }
    if (userMessage == null) return;

    setState(() {
      _messages.removeRange(errorIndex, _messages.length);
    });
    await _sendMessage(retryMessage: userMessage);
  }

  Future<void> _regenerateMessageAt(int aiIndex) async {
    if (_isLoading || aiIndex <= 0 || aiIndex >= _messages.length) return;
    _ChatEntry? userMessage;
    for (var i = aiIndex - 1; i >= 0; i--) {
      if (_messages[i].isUser) {
        userMessage = _messages[i];
        break;
      }
    }
    if (userMessage == null) return;

    setState(() {
      _messages.removeRange(aiIndex, _messages.length);
      _googlePreviousInteractionId = null;
    });
    await _sendMessage(retryMessage: userMessage);
  }

  String _buildPersonaPrompt() {
    final buffer = StringBuffer('You are a helpful AI assistant.');
    if (_toneName.isNotEmpty) buffer.write(' Your name is $_toneName.');
    if (_toneGender.isNotEmpty) buffer.write(' You identify as $_toneGender.');
    if (_toneRelationship.isNotEmpty) {
      buffer.write(' Your role is $_toneRelationship.');
    }
    if (_toneLanguage.isNotEmpty) {
      buffer.write(' Always respond strictly in $_toneLanguage.');
    }
    if (_tonePurpose.isNotEmpty) {
      buffer.write(' Your main purpose is $_tonePurpose.');
    }
    if (_customTraits.isNotEmpty) {
      buffer.write(' Additionally, consider these traits:');
      for (final trait in _customTraits) {
        if (trait['trait']?.isNotEmpty == true &&
            trait['value']?.isNotEmpty == true) {
          buffer.write(' ${trait['trait']}: ${trait['value']}.');
        }
      }
    }
    return buffer.toString();
  }

  Future<void> _sendMessage({
    _ChatEntry? retryMessage,
    String? overridePrompt,
  }) async {
    if (_isLoading) return;
    final isRetry = retryMessage != null;
    final rawText = overridePrompt ??
        (isRetry ? retryMessage.text.trim() : _controller.text.trim());
    final selectedImage = isRetry ? null : _selectedImage;
    if (!isRetry && rawText.isEmpty && selectedImage == null) return;

    final requestId = ++_activeRequestId;

    final imageBase64 = isRetry
        ? retryMessage.userImageBase64
        : selectedImage == null
            ? null
            : base64Encode(await selectedImage.readAsBytes());
    final imageMimeType = isRetry
        ? retryMessage.userImageMimeType ??
            (retryMessage.imagePath == null
                ? null
                : _mimeTypeForPath(retryMessage.imagePath!))
        : selectedImage == null
            ? null
            : selectedImage.mimeType ?? _mimeTypeForPath(selectedImage.path);
    final prompt = !isRetry && selectedImage != null && rawText.isEmpty
        ? 'Describe this image and solve or explain the important details.'
        : rawText;

    if (!isRetry && overridePrompt == null) _controller.clear();
    setState(() {
      if (!isRetry) {
        _messages.add(_ChatEntry(
          id: _nextMessageId++,
          text: prompt,
          isUser: true,
          imagePath: selectedImage?.path,
          userImageBase64: imageBase64,
          userImageMimeType: imageMimeType,
        ));
        _selectedImage = null;
      }
      _isLoading = true;
    });

    _scrollToBottom();

    try {
      final bool wantsImage = isRetry
          ? retryMessage.userImageBase64 != null ||
              retryMessage.imagePath != null
          : selectedImage != null;
      final String configuredModel = wantsImage ? _imageModel : _textModel;
      final String primaryId = configuredModel.trim().isEmpty
          ? _defaultVisionModel
          : configuredModel;
      final String primaryType = wantsImage ? 'image' : 'text';

      final primary = _availableModels.firstWhere(
        (m) => m.id == primaryId,
        orElse: () => AIModel(
          id: primaryId,
          provider: _provider,
          type: primaryType,
          displayName: primaryId,
          description: '',
        ),
      );
      final candidates = <AIModel>[];
      final seenModels = <String>{};
      void addCandidate(AIModel model) {
        if (model.id.trim().isEmpty) return;
        if (seenModels.add(model.id)) candidates.add(model);
      }

      addCandidate(primary);
      for (final model in _availableModels) {
        if ((wantsImage && model.supportsImageInput) ||
            (!wantsImage && model.supportsTextInput)) {
          addCandidate(model);
        }
      }
      if (candidates.isEmpty) {
        throw Exception(
            'No AI model is configured. Open AI Model Settings and choose a model.');
      }

      http.Response? finalResponse;
      String? usedModel;
      String? usedProvider;
      String? usedDisplayName;
      var usedFallback = false;
      var sawMissingKey = false;
      var sawAuthFailure = false;
      var sawRateLimit = false;
      var sawTimeout = false;
      String? lastProviderError;

      final personaPrompt = _buildPersonaPrompt();

      for (var candidateIndex = 0;
          candidateIndex < candidates.length;
          candidateIndex++) {
        if (!mounted || requestId != _activeRequestId) return;

        final candidate = candidates[candidateIndex];
        final model = candidate.id;
        final provider = candidate.provider;
        try {
          debugPrint('Trying model: $model ($provider)');
          final apiKey = await getEffectiveApiKey(provider);
          if (apiKey.isEmpty) {
            sawMissingKey = true;
            continue;
          }

          final baseUrl = _baseUrlFor(provider);
          if (baseUrl.isEmpty) continue;

          var cleanUrl = baseUrl;
          if (cleanUrl.endsWith('/')) {
            cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
          }

          final bool isGoogle = provider == 'google';
          final normalizedModel = model.replaceFirst(RegExp(r'^models/'), '');
          final url = isGoogle
              ? Uri.parse('$cleanUrl/interactions')
              : (cleanUrl.endsWith('/chat/completions')
                  ? Uri.parse(cleanUrl)
                  : Uri.parse('$cleanUrl/chat/completions'));

          final headers = <String, String>{'Content-Type': 'application/json'};
          if (isGoogle) {
            headers['x-goog-api-key'] = apiKey;
            headers['Api-Revision'] = '2026-05-20';
          } else {
            headers['Authorization'] = 'Bearer $apiKey';
            if (provider == 'openrouter') {
              headers['HTTP-Referer'] =
                  'https://github.com/rashidsahriar/Pi-QBank';
              headers['X-Title'] = 'Pi-QBank';
            }
          }

          dynamic body;
          if (isGoogle) {
            final latestUserMessage =
                _messages.lastWhere((message) => message.isUser);
            final input = <Map<String, dynamic>>[
              {'type': 'text', 'text': latestUserMessage.text},
            ];
            if (latestUserMessage.userImageBase64 != null) {
              input.add({
                'type': 'image',
                'data': latestUserMessage.userImageBase64,
                'mime_type': _mimeTypeForMessage(latestUserMessage),
              });
            } else if (latestUserMessage.imagePath != null) {
              final bytes =
                  await File(latestUserMessage.imagePath!).readAsBytes();
              input.add({
                'type': 'image',
                'data': base64Encode(bytes),
                'mime_type': _mimeTypeForMessage(latestUserMessage),
              });
            }
            body = {
              'model': normalizedModel,
              'input': input,
              'system_instruction': personaPrompt,
              'store': true,
            };
            if (_googlePreviousInteractionId != null) {
              body['previous_interaction_id'] = _googlePreviousInteractionId;
            }
          } else {
            final messages = <Map<String, dynamic>>[
              {'role': 'system', 'content': personaPrompt},
            ];

            for (final msg in _messages) {
              if (msg.userImageBase64 != null || msg.imagePath != null) {
                String? b64;
                if (msg.userImageBase64 != null) {
                  b64 = msg.userImageBase64;
                } else {
                  final bytes = await File(msg.imagePath!).readAsBytes();
                  b64 = base64Encode(bytes);
                }
                messages.add({
                  'role': msg.isUser ? 'user' : 'assistant',
                  'content': [
                    {'type': 'text', 'text': msg.text},
                    {
                      'type': 'image_url',
                      'image_url': {
                        'url': 'data:${_mimeTypeForMessage(msg)};base64,$b64'
                      },
                    },
                  ],
                });
              } else {
                messages.add({
                  'role': msg.isUser ? 'user' : 'assistant',
                  'content': msg.text,
                });
              }
            }
            body = {'model': model, 'messages': messages};
          }

          final response = await http
              .post(
                url,
                headers: headers,
                body: json.encode(body),
              )
              .timeout(const Duration(seconds: 60));

          if (!mounted || requestId != _activeRequestId) return;

          if (response.statusCode == 200) {
            finalResponse = response;
            usedModel = model;
            usedProvider = provider;
            usedDisplayName = candidate.displayName;
            usedFallback = candidateIndex > 0;
            break;
          } else {
            if (response.statusCode == 401 || response.statusCode == 403) {
              sawAuthFailure = true;
            } else if (response.statusCode == 429) {
              sawRateLimit = true;
            }
            try {
              final errorJson = json.decode(response.body);
              final message = errorJson['error']?['message'];
              if (message is String && message.trim().isNotEmpty) {
                lastProviderError = message.trim();
              }
            } catch (_) {}
          }
        } on TimeoutException {
          sawTimeout = true;
        } catch (e) {
          debugPrint('Model $model ($provider) threw exception: $e');
        }
      }

      if (!mounted || requestId != _activeRequestId) return;

      if (finalResponse != null && finalResponse.statusCode == 200) {
        final decodedBody = utf8.decode(finalResponse.bodyBytes);
        final jsonResponse = json.decode(decodedBody);
        String? reply;
        String? nextInteractionId;

        if (usedProvider == 'google') {
          reply = _interactionText(jsonResponse);
          nextInteractionId = jsonResponse['id'] as String?;
          if (reply == null) throw Exception('Google returned no text output.');
        } else if (jsonResponse['candidates'] != null &&
            jsonResponse['candidates'].isNotEmpty) {
          reply = jsonResponse['candidates'][0]['content']['parts'][0]['text']
              as String?;
        } else if (jsonResponse['choices'] != null &&
            jsonResponse['choices'].isNotEmpty) {
          reply =
              jsonResponse['choices'][0]['message']['content'] as String?;
        } else {
          throw Exception('Invalid response format');
        }

        if (reply == null || reply.trim().isEmpty) {
          throw Exception('Empty response from AI model.');
        }

        if (!mounted || requestId != _activeRequestId) return;
        setState(() {
          _messages.add(_ChatEntry(
            id: _nextMessageId++,
            text: reply!,
            isUser: false,
            modelLabel: usedDisplayName ?? usedModel,
          ));
          if (nextInteractionId != null) {
            _googlePreviousInteractionId = nextInteractionId;
          }
        });
        await _saveCurrentChat();

        if (usedFallback &&
            usedModel != null &&
            usedProvider != null &&
            mounted) {
          await _offerTextAsDefault(context, usedModel, usedProvider);
        }
        _rememberUsedModel(usedModel, usedProvider);
      } else {
        if (sawAuthFailure) {
          throw Exception(
              'API key is invalid or expired. Open AI Model Settings and update your API key.');
        }
        if (sawRateLimit) {
          throw Exception(
              'All models are busy (Quota Exceeded). Please try again later.');
        }
        if (sawTimeout) {
          throw Exception(
              'The AI model took too long to respond. Please try again or switch models.');
        }
        if (sawMissingKey) {
          throw Exception(
              'No API key is configured. Open AI Model Settings and add your API key.');
        }
        if (lastProviderError != null) {
          throw Exception(lastProviderError);
        }
        throw Exception(
            'Failed to get a response from any model. Please check your connection or API key.');
      }
    } catch (e) {
      if (!mounted || requestId != _activeRequestId) return;
      final rawError = e.toString();
      final errorText = rawError.contains('Exception:')
          ? rawError.replaceAll('Exception: ', '')
          : 'Something went wrong! $e';
      setState(() {
        _messages.add(_ChatEntry(
          id: _nextMessageId++,
          text: errorText,
          isUser: false,
          isError: true,
        ));
      });
      if (errorText.contains('API key')) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('The AI provider rejected the API key.'),
            action: SnackBarAction(
              label: 'Update',
              onPressed: () {
                if (mounted) showApiKeyDialog(context);
              },
            ),
          ),
        );
      }
    } finally {
      if (mounted && requestId == _activeRequestId) {
        setState(() => _isLoading = false);
        _scrollToBottom();
      }
    }
  }

  Future<void> _openPersonalTone() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const PersonalToneSettingPage(),
      ),
    );
    await _loadPersonalToneSettings();
    if (mounted) _initTts();
  }

  Future<void> _openModelSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AIModelSettingsPage(),
      ),
    );
    await _loadPersonalToneSettings();
    await _fetchModels(forceRefresh: true);
  }

  Future<void> _copyFullConversation() async {
    if (_messages.isEmpty) return;
    final buffer = StringBuffer();
    for (final msg in _messages) {
      final speaker = msg.isUser
          ? 'You'
          : (_toneName.isNotEmpty ? _toneName : 'Pi AI');
      buffer.writeln('$speaker:');
      buffer.writeln(msg.text.trim());
      buffer.writeln();
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString().trim()));
    _showToast('Conversation copied to clipboard.');
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void _prefillPrompt(String prefix) {
    _controller.text = prefix;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: _controller.text.length),
    );
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final titleText = _toneName.isNotEmpty ? _toneName : 'Pi AI';
    final subtitleText = _isShowingHistory
        ? 'Saved Conversations'
        : _isLoading
            ? 'Generating response…'
            : _modelsLoading
                ? 'Loading models…'
                : _activeModelDisplayName;

    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FB),
      appBar: _ChatTopBar(
        title: titleText,
        subtitle: subtitleText,
        isLoading: _isLoading || _modelsLoading,
        isShowingHistory: _isShowingHistory,
        hasMessages: _messages.isNotEmpty,
        onSubtitleTap: _isShowingHistory ? null : _showModelSelector,
        onNewChat: _startNewChat,
        onToggleHistory: () async {
          if (!_isShowingHistory) {
            await _saveCurrentChat();
          }
          if (!mounted) return;
          setState(() {
            _isShowingHistory = !_isShowingHistory;
          });
        },
        onActionSelected: (value) {
          switch (value) {
            case 'tone':
              _openPersonalTone();
            case 'models':
              _openModelSettings();
            case 'api-key':
              showApiKeyDialog(context);
            case 'copy-chat':
              _copyFullConversation();
            case 'clear-chat':
              _startNewChat();
          }
        },
      ),
      drawer: const AppDrawer(),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                if (_isShowingHistory)
                  _buildHistoryView()
                else if (_messages.isEmpty && !_isLoading)
                  _buildEmptyWelcome()
                else
                  _buildMessagesList(),
                if (!_isShowingHistory &&
                    _messages.isNotEmpty &&
                    _showScrollToBottom)
                  Positioned(
                    right: 16,
                    bottom: 14,
                    child: Material(
                      elevation: 6,
                      shadowColor: _primaryIndigo.withOpacity(0.28),
                      color: Colors.white,
                      shape: const CircleBorder(
                        side: BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _scrollToBottom,
                        child: const SizedBox(
                          width: 40,
                          height: 40,
                          child: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: _primaryIndigo,
                            size: 24,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (!_isShowingHistory) _buildComposer(),
        ],
      ),
    );
  }

  Widget _buildEmptyWelcome() {
    final greeting = _toneName.isNotEmpty
        ? 'Hi! I\'m $_toneName'
        : 'Pi AI Study Assistant';
    final purpose = _tonePurpose.isNotEmpty
        ? _tonePurpose
        : 'Ask math, science, or exam questions — or attach a photo to solve step by step.';

    const starterCards = [
      (
        icon: Icons.calculate_rounded,
        title: 'Step-by-step math',
        prompt:
            'Solve x² - 5x + 6 = 0 step-by-step and explain how factoring works.',
        color: Color(0xFF4F46E5),
      ),
      (
        icon: Icons.quiz_rounded,
        title: 'Practice MCQs',
        prompt:
            'Create 5 HSC Physics MCQs on Newton\'s Laws of Motion with short explanations.',
        color: Color(0xFF0EA5E9),
      ),
      (
        icon: Icons.menu_book_rounded,
        title: 'Formula cheat sheet',
        prompt:
            'Summarize the most important Trigonometry identities and formulas cleanly.',
        color: Color(0xFF10B981),
      ),
      (
        icon: Icons.translate_rounded,
        title: 'Explain in Bangla',
        prompt:
            'Explain Photosynthesis clearly in simple Bangla and English key terms.',
        color: Color(0xFFF59E0B),
      ),
    ];

    const quickTemplates = [
      ('Explain concept', 'Explain this concept simply: '),
      ('Solve problem', 'Solve step-by-step: '),
      ('Check my answer', 'Check if my solution is correct and why: '),
      ('Summarize notes', 'Summarize these study notes into bullet points:\n'),
    ];

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [_primaryIndigo, _primaryViolet, Color(0xFF06B6D4)],
                  ),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: _primaryIndigo.withOpacity(0.28),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  color: Colors.white,
                  size: 28,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                greeting,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                purpose,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  _StatusPill(
                    icon: Icons.smart_toy_rounded,
                    label: _modelsLoading
                        ? 'Syncing models…'
                        : _activeModelDisplayName,
                    color: _providerColor(_provider),
                    onTap: _showModelSelector,
                  ),
                  _StatusPill(
                    icon: Icons.face_retouching_natural_rounded,
                    label: _toneName.isNotEmpty
                        ? 'Tone: $_toneName'
                        : 'Customize tone',
                    color: const Color(0xFF7C3AED),
                    onTap: _openPersonalTone,
                  ),
                  _StatusPill(
                    icon: Icons.add_a_photo_rounded,
                    label: 'Solve from photo',
                    color: const Color(0xFF0EA5E9),
                    onTap: _showImageSourcePicker,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final twoCols = constraints.maxWidth >= 420;
                  final cardWidth = twoCols
                      ? (constraints.maxWidth - 10) / 2
                      : constraints.maxWidth;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final card in starterCards)
                        SizedBox(
                          width: cardWidth,
                          child: _StarterPromptCard(
                            icon: card.icon,
                            title: card.title,
                            prompt: card.prompt,
                            color: card.color,
                            onTap: () =>
                                _sendMessage(overridePrompt: card.prompt),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final tpl in quickTemplates)
                    ActionChip(
                      avatar: const Icon(
                        Icons.bolt_rounded,
                        size: 15,
                        color: _primaryIndigo,
                      ),
                      label: Text(
                        tpl.$1,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF334155),
                        ),
                      ),
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFFE2E8F0)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      onPressed: () => _prefillPrompt(tpl.$2),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessagesList() {
    final itemCount = _messages.length + (_isLoading ? 1 : 0);

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 18),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        if (_isLoading && index == _messages.length) {
          return _ThinkingBubble(
            animation: _animationController,
            modelName: _activeModelDisplayName,
            onStop: _cancelActiveGeneration,
          );
        }

        final entry = _messages[index];
        final canRetry = entry.isError && index == _messages.length - 1;
        return ChatMessage(
          key: ValueKey<int>(entry.id),
          text: entry.text,
          isUser: entry.isUser,
          imagePath: entry.imagePath,
          base64Image: entry.base64Image,
          isError: entry.isError,
          modelLabel: entry.modelLabel,
          onRetry: canRetry ? _retryLastMessage : null,
          onRegenerate: (!entry.isUser && !entry.isError && !_isLoading)
              ? () => _regenerateMessageAt(index)
              : null,
          canSpeak: _ttsAvailable,
          onSpeak: (text) async {
            if (_speakingMessageIndex == index) {
              await _stop();
            } else {
              await _stop();
              setState(() => _speakingMessageIndex = index);
              await _speak(text);
            }
          },
          onStop: _stop,
          isSpeaking: _speakingMessageIndex == index,
        );
      },
    );
  }

  Widget _buildHistoryView() {
    if (!_isHistoryLoaded) {
      return const Center(child: CircularProgressIndicator());
    }

    final query = _historySearchController.text.trim().toLowerCase();
    final filteredIndices = <int>[];
    for (var i = 0; i < _chatHistory.length; i++) {
      final chat = _chatHistory[i];
      if (chat.isEmpty) continue;
      if (query.isEmpty ||
          chat.any((m) => m.text.toLowerCase().contains(query))) {
        filteredIndices.add(i);
      }
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            children: [
              InkWell(
                onTap: _startNewChat,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [_primaryIndigo, _primaryViolet],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: _primaryIndigo.withOpacity(0.25),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.add_comment_rounded, color: Colors.white),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Start a new conversation',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.arrow_forward_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
              if (_chatHistory.isNotEmpty) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _historySearchController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Search saved chats…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _historySearchController.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear_rounded, size: 18),
                            onPressed: () {
                              _historySearchController.clear();
                              setState(() {});
                            },
                          ),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: filteredIndices.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.forum_outlined,
                          size: 46,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _chatHistory.isEmpty
                              ? 'No saved chats yet'
                              : 'No matching conversations',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF334155),
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Your recent conversations are saved here automatically.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  itemCount: filteredIndices.length,
                  itemBuilder: (context, listIndex) {
                    final actualIndex = filteredIndices[listIndex];
                    final chat = _chatHistory[actualIndex];
                    final firstText = chat.first.text.trim();
                    final hasImage = chat.any(
                      (m) =>
                          m.imagePath != null ||
                          m.userImageBase64 != null ||
                          m.base64Image != null,
                    );
                    final isCurrent = _currentChatIndex == actualIndex;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isCurrent
                              ? _primaryIndigo
                              : const Color(0xFFE2E8F0),
                          width: isCurrent ? 1.5 : 1,
                        ),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        leading: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: _primaryIndigo.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            hasImage
                                ? Icons.image_search_rounded
                                : Icons.chat_bubble_outline_rounded,
                            color: _primaryIndigo,
                            size: 20,
                          ),
                        ),
                        title: Text(
                          firstText.isEmpty ? 'Image conversation' : firstText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            children: [
                              Text(
                                '${chat.length} messages',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                              if (isCurrent) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _primaryIndigo.withOpacity(0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'Active',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: _primaryIndigo,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        onTap: () => _viewChatHistory(actualIndex),
                        trailing: IconButton(
                          tooltip: 'Delete chat',
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            color: Colors.red.shade400,
                          ),
                          onPressed: () async {
                            await _chatHistoryService
                                .deleteChatAtIndex(actualIndex);
                            if (_currentChatIndex == actualIndex) {
                              _currentChatIndex = null;
                            }
                            await _loadChatHistory();
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildComposer() {
    final canSend =
        !_isLoading && (_controller.text.trim().isNotEmpty || _selectedImage != null);
    final isDesktop =
        Platform.isLinux || Platform.isWindows || Platform.isMacOS;
    final bottomPadding = MediaQuery.viewPaddingOf(context).bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(12, 8, 12, 10 + bottomPadding),
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(top: BorderSide(color: Color(0xFFE2E8F0))),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 14,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Flexible(
                child: InkWell(
                  onTap: _showModelSelector,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: _modelsLoading
                                ? Colors.amber
                                : _modelsError != null &&
                                        _availableModels.isEmpty
                                    ? Colors.redAccent
                                    : _providerColor(_provider),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            _modelsLoading
                                ? 'Loading models…'
                                : _activeModelDisplayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ),
                        const SizedBox(width: 3),
                        const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 16,
                          color: Color(0xFF64748B),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: _openPersonalTone,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: _toneName.isNotEmpty
                        ? _primaryViolet.withOpacity(0.09)
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _toneName.isNotEmpty
                          ? _primaryViolet.withOpacity(0.28)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.tune_rounded,
                        size: 13,
                        color: _toneName.isNotEmpty
                            ? _primaryViolet
                            : const Color(0xFF64748B),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _toneName.isNotEmpty ? _toneName : 'Tone',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _toneName.isNotEmpty
                              ? _primaryViolet
                              : const Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (_selectedImage != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FullScreenImagePage(
                            imagePath: _selectedImage!.path,
                          ),
                        ),
                      );
                    },
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        File(_selectedImage!.path),
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _selectedImage!.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Attached image • Using vision model',
                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove image',
                    icon: const Icon(Icons.close_rounded, size: 19),
                    onPressed: () => setState(() => _selectedImage = null),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                tooltip: 'Attach image',
                onPressed: _isLoading ? null : _showImageSourcePicker,
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFF1F5F9),
                  foregroundColor: const Color(0xFF334155),
                  minimumSize: const Size(44, 44),
                ),
                icon: const Icon(Icons.add_photo_alternate_rounded, size: 22),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: _focusNode.hasFocus
                          ? _primaryIndigo.withOpacity(0.55)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: TextField(
                    focusNode: _focusNode,
                    controller: _controller,
                    minLines: 1,
                    maxLines: 5,
                    textInputAction: isDesktop
                        ? TextInputAction.send
                        : TextInputAction.newline,
                    style: const TextStyle(
                      fontSize: 15,
                      color: Color(0xFF0F172A),
                    ),
                    decoration: InputDecoration(
                      hintText: _selectedImage != null
                          ? 'Ask something about this image…'
                          : 'Ask anything…',
                      hintStyle: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 14.5,
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 11,
                      ),
                    ),
                    onSubmitted: isDesktop ? (_) => _sendMessage() : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: _isLoading
                      ? const LinearGradient(
                          colors: [Color(0xFFEF4444), Color(0xFFDC2626)],
                        )
                      : canSend
                          ? const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [_primaryIndigo, _primaryViolet],
                            )
                          : null,
                  color: (!_isLoading && !canSend)
                      ? const Color(0xFFE2E8F0)
                      : null,
                  boxShadow: (_isLoading || canSend)
                      ? [
                          BoxShadow(
                            color: (_isLoading
                                    ? const Color(0xFFEF4444)
                                    : _primaryIndigo)
                                .withOpacity(0.32),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : null,
                ),
                child: Material(
                  color: Colors.transparent,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _isLoading
                        ? _cancelActiveGeneration
                        : canSend
                            ? () => _sendMessage()
                            : null,
                    child: Icon(
                      _isLoading ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                      color: (_isLoading || canSend)
                          ? Colors.white
                          : const Color(0xFF94A3B8),
                      size: 22,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChatEntry {
  final int id;
  final String text;
  final bool isUser;
  final String? imagePath;
  final String? base64Image;
  final String? userImageBase64;
  final String? userImageMimeType;
  final bool isError;
  final String? modelLabel;

  const _ChatEntry({
    required this.id,
    required this.text,
    required this.isUser,
    this.imagePath,
    this.base64Image,
    this.userImageBase64,
    this.userImageMimeType,
    this.isError = false,
    this.modelLabel,
  });
}

class _ChatTopBar extends StatelessWidget implements PreferredSizeWidget {
  const _ChatTopBar({
    required this.title,
    required this.subtitle,
    required this.isLoading,
    required this.isShowingHistory,
    required this.hasMessages,
    required this.onSubtitleTap,
    required this.onNewChat,
    required this.onToggleHistory,
    required this.onActionSelected,
  });

  final String title;
  final String subtitle;
  final bool isLoading;
  final bool isShowingHistory;
  final bool hasMessages;
  final VoidCallback? onSubtitleTap;
  final VoidCallback onNewChat;
  final VoidCallback onToggleHistory;
  final ValueChanged<String> onActionSelected;

  @override
  Size get preferredSize => const Size.fromHeight(60);

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;

    return Container(
      height: preferredSize.height + topPad,
      padding: EdgeInsets.only(top: topPad),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Row(
        children: [
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Menu',
            icon: const Icon(Icons.menu_rounded, color: Color(0xFF0F172A)),
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)],
              ),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(
              Icons.auto_awesome_rounded,
              color: Colors.white,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: InkWell(
              onTap: onSubtitleTap,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        letterSpacing: -0.2,
                      ),
                    ),
                    Row(
                      children: [
                        if (isLoading)
                          const Padding(
                            padding: EdgeInsets.only(right: 5),
                            child: SizedBox(
                              width: 10,
                              height: 10,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: Color(0xFF4F46E5),
                              ),
                            ),
                          ),
                        Flexible(
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (hasMessages || isShowingHistory)
            IconButton(
              tooltip: 'New Chat',
              icon: const Icon(
                Icons.edit_note_rounded,
                color: Color(0xFF0F172A),
                size: 25,
              ),
              onPressed: onNewChat,
            ),
          IconButton(
            tooltip: isShowingHistory ? 'Back to Chat' : 'Chat History',
            icon: Icon(
              isShowingHistory
                  ? Icons.chat_bubble_rounded
                  : Icons.history_rounded,
              color: isShowingHistory
                  ? const Color(0xFF4F46E5)
                  : const Color(0xFF0F172A),
            ),
            onPressed: onToggleHistory,
          ),
          PopupMenuButton<String>(
            tooltip: 'AI Options',
            icon: const Icon(
              Icons.more_vert_rounded,
              color: Color(0xFF0F172A),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            onSelected: onActionSelected,
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'tone',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.face_retouching_natural_rounded),
                  title: Text('Personal Tone & Persona'),
                ),
              ),
              const PopupMenuItem(
                value: 'models',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.tune_rounded),
                  title: Text('AI Model Settings'),
                ),
              ),
              const PopupMenuItem(
                value: 'api-key',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.key_rounded),
                  title: Text('API Key Configuration'),
                ),
              ),
              if (hasMessages) ...[
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: 'copy-chat',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.copy_all_rounded),
                    title: Text('Copy Conversation'),
                  ),
                ),
                const PopupMenuItem(
                  value: 'clear-chat',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.delete_sweep_outlined, color: Colors.red),
                    title: Text('Clear Chat', style: TextStyle(color: Colors.red)),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF334155),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StarterPromptCard extends StatelessWidget {
  const _StarterPromptCard({
    required this.icon,
    required this.title,
    required this.prompt,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String prompt;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: color.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 17, color: color),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                prompt,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AttachmentSourceTile extends StatelessWidget {
  const _AttachmentSourceTile({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withOpacity(0.25)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(height: 8),
            Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThinkingBubble extends StatelessWidget {
  const _ThinkingBubble({
    required this.animation,
    required this.modelName,
    required this.onStop,
  });

  final Animation<double> animation;
  final String modelName;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomRight: Radius.circular(18),
            bottomLeft: Radius.circular(6),
          ),
          border: Border.all(color: const Color(0xFFE2E8F0)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)],
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.auto_awesome_rounded,
                color: Colors.white,
                size: 14,
              ),
            ),
            const SizedBox(width: 10),
            AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(3, (i) {
                    final phase = (animation.value + i * 0.22) % 1.0;
                    final scale = phase < 0.5 ? 0.7 + phase * 0.8 : 1.1 - (phase - 0.5) * 0.8;
                    return Container(
                      width: 7,
                      height: 7,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      transform: Matrix4.identity()..scale(scale),
                      decoration: BoxDecoration(
                        color: const Color(0xFF4F46E5)
                            .withOpacity(0.45 + (scale - 0.7) * 1.1),
                        shape: BoxShape.circle,
                      ),
                    );
                  }),
                );
              },
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                'Thinking with $modelName…',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              onTap: onStop,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  'Stop',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFDC2626),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ChatMessage extends StatelessWidget {
  final String text;
  final bool isUser;
  final String? imagePath;
  final List<String>? generatedImageUrls;
  final String? base64Image;
  final bool showLoader;
  final Function(String text)? onSpeak;
  final Function()? onStop;
  final bool isSpeaking;
  final String? userImageBase64;
  final String? userImageMimeType;
  final bool isError;
  final VoidCallback? onRetry;
  final VoidCallback? onRegenerate;
  final bool canSpeak;
  final String? modelLabel;

  const ChatMessage({
    super.key,
    required this.text,
    required this.isUser,
    this.imagePath,
    this.generatedImageUrls,
    this.base64Image,
    this.showLoader = false,
    this.onSpeak,
    this.onStop,
    this.isSpeaking = false,
    this.userImageBase64,
    this.userImageMimeType,
    this.isError = false,
    this.onRetry,
    this.onRegenerate,
    this.canSpeak = true,
    this.modelLabel,
  });

  List<Widget> _buildFormattedBlocks(BuildContext context, String raw) {
    final blocks = <Widget>[];
    final lines = raw.split('\n');
    final textBuffer = <String>[];
    var inCodeBlock = false;
    var codeLang = '';
    final codeBuffer = <String>[];

    void flushTextBuffer() {
      if (textBuffer.isEmpty) return;
      final chunk = textBuffer.join('\n').trimRight();
      textBuffer.clear();
      if (chunk.isEmpty) return;
      blocks.add(
        SelectableText.rich(
          TextSpan(
            children: _formatMarkdownSpans(chunk, context),
            style: TextStyle(
              color: isError ? Colors.red.shade900 : const Color(0xFF0F172A),
              fontSize: 15,
              height: 1.5,
            ),
          ),
        ),
      );
    }

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.startsWith('```')) {
        if (inCodeBlock) {
          blocks.add(_CodeBlockCard(
            code: codeBuffer.join('\n'),
            language: codeLang,
          ));
          codeBuffer.clear();
          codeLang = '';
          inCodeBlock = false;
        } else {
          flushTextBuffer();
          inCodeBlock = true;
          codeLang = trimmed.substring(3).trim();
        }
        continue;
      }

      if (inCodeBlock) {
        codeBuffer.add(line);
      } else {
        textBuffer.add(line);
      }
    }

    if (inCodeBlock && codeBuffer.isNotEmpty) {
      blocks.add(_CodeBlockCard(
        code: codeBuffer.join('\n'),
        language: codeLang,
      ));
    }
    flushTextBuffer();
    return blocks;
  }

  List<InlineSpan> _formatMarkdownSpans(String text, BuildContext context) {
    final spans = <InlineSpan>[];
    final baseStyle = TextStyle(
      color: isError ? Colors.red.shade900 : const Color(0xFF0F172A),
      fontSize: 15,
      height: 1.5,
    );

    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      var lineStyle = baseStyle;

      final trimmed = line.trimLeft();
      if (trimmed.startsWith('### ')) {
        line = trimmed.substring(4);
        lineStyle = baseStyle.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w800,
          color: const Color(0xFF1E293B),
        );
      } else if (trimmed.startsWith('## ')) {
        line = trimmed.substring(3);
        lineStyle = baseStyle.copyWith(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: const Color(0xFF0F172A),
        );
      } else if (trimmed.startsWith('# ')) {
        line = trimmed.substring(2);
        lineStyle = baseStyle.copyWith(
          fontSize: 18.5,
          fontWeight: FontWeight.w800,
          color: const Color(0xFF0F172A),
        );
      } else if ((trimmed.startsWith('* ') && !trimmed.endsWith('*')) ||
          trimmed.startsWith('- ')) {
        spans.add(TextSpan(
          text: '• ',
          style: baseStyle.copyWith(
            fontSize: 17,
            fontWeight: FontWeight.w900,
            color: const Color(0xFF4F46E5),
          ),
        ));
        line = trimmed.substring(2);
      } else if (trimmed.startsWith('> ')) {
        spans.add(TextSpan(
          text: '│ ',
          style: baseStyle.copyWith(
            fontWeight: FontWeight.w900,
            color: const Color(0xFF4F46E5),
          ),
        ));
        line = trimmed.substring(2);
        lineStyle = baseStyle.copyWith(
          fontStyle: FontStyle.italic,
          color: const Color(0xFF475569),
        );
      } else {
        final numbered = RegExp(r'^(\d+\.)\s+(.*)$').firstMatch(trimmed);
        if (numbered != null) {
          spans.add(TextSpan(
            text: '${numbered.group(1)} ',
            style: baseStyle.copyWith(
              fontWeight: FontWeight.w800,
              color: const Color(0xFF4F46E5),
            ),
          ));
          line = numbered.group(2)!;
        }
      }

      spans.addAll(_formatInlineTokens(line, lineStyle));

      if (i < lines.length - 1) {
        spans.add(const TextSpan(text: '\n'));
      }
    }
    return spans;
  }

  List<InlineSpan> _formatInlineTokens(String line, TextStyle style) {
    final spans = <InlineSpan>[];
    final tokenRegex = RegExp(
      r'(`[^`]+`|\*\*\*[^*]+\*\*\*|\*\*[^*]+\*\*|\*[^*\n]+\*)',
    );
    var cursor = 0;

    for (final match in tokenRegex.allMatches(line)) {
      if (match.start > cursor) {
        spans.addAll(
          mathInlineSpans(line.substring(cursor, match.start), style: style),
        );
      }
      final token = match.group(0)!;
      if (token.startsWith('`') && token.endsWith('`') && token.length > 2) {
        spans.add(TextSpan(
          text: ' ${token.substring(1, token.length - 1)} ',
          style: style.copyWith(
            fontFamily: 'monospace',
            fontSize: (style.fontSize ?? 15) - 1,
            backgroundColor: const Color(0xFFE2E8F0),
            color: const Color(0xFF1E293B),
          ),
        ));
      } else if (token.startsWith('***') &&
          token.endsWith('***') &&
          token.length > 6) {
        spans.addAll(
          mathInlineSpans(
            token.substring(3, token.length - 3),
            style: style.copyWith(
              fontWeight: FontWeight.w800,
              fontStyle: FontStyle.italic,
              color: const Color(0xFF4F46E5),
            ),
          ),
        );
      } else if (token.startsWith('**') &&
          token.endsWith('**') &&
          token.length > 4) {
        spans.addAll(
          mathInlineSpans(
            token.substring(2, token.length - 2),
            style: style.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else if (token.startsWith('*') &&
          token.endsWith('*') &&
          token.length > 2) {
        spans.addAll(
          mathInlineSpans(
            token.substring(1, token.length - 1),
            style: style.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      }
      cursor = match.end;
    }

    if (cursor < line.length) {
      spans.addAll(mathInlineSpans(line.substring(cursor), style: style));
    }
    return spans;
  }

  Future<void> _copyText(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('Copied message'),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          duration: const Duration(seconds: 1),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final maxBubbleWidth = MediaQuery.of(context).size.width * 0.86;

    if (isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          constraints: BoxConstraints(maxWidth: maxBubbleWidth),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF4F46E5), Color(0xFF2563EB)],
            ),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
              bottomLeft: Radius.circular(20),
              bottomRight: Radius.circular(6),
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF4F46E5).withOpacity(0.24),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (imagePath != null || userImageBase64 != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FullScreenImagePage(
                            imagePath: imagePath,
                            base64Image: userImageBase64,
                          ),
                        ),
                      );
                    },
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: imagePath != null
                          ? Image.file(
                              File(imagePath!),
                              height: 160,
                              fit: BoxFit.cover,
                            )
                          : Image.memory(
                              base64Decode(userImageBase64!),
                              height: 160,
                              fit: BoxFit.cover,
                            ),
                    ),
                  ),
                ),
              mathText(
                text,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        constraints: BoxConstraints(maxWidth: maxBubbleWidth),
        decoration: BoxDecoration(
          color: isError ? const Color(0xFFFEF2F2) : Colors.white,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomRight: Radius.circular(20),
            bottomLeft: Radius.circular(6),
          ),
          border: Border.all(
            color: isError
                ? const Color(0xFFFECACA)
                : const Color(0xFFE2E8F0),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    gradient: isError
                        ? const LinearGradient(
                            colors: [Color(0xFFEF4444), Color(0xFFDC2626)],
                          )
                        : const LinearGradient(
                            colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)],
                          ),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(
                    isError
                        ? Icons.error_outline_rounded
                        : Icons.auto_awesome_rounded,
                    color: Colors.white,
                    size: 13,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  isError ? 'Error' : 'Pi AI',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: isError
                        ? Colors.red.shade800
                        : const Color(0xFF334155),
                  ),
                ),
                if (modelLabel != null && modelLabel!.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        modelLabel!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            if (showLoader)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ImageGenerationLoader(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            if (base64Image != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GestureDetector(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FullScreenImagePage(
                          base64Image: base64Image,
                        ),
                      ),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      base64Decode(base64Image!),
                      height: 200,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              ),
            if (generatedImageUrls != null)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: generatedImageUrls!
                    .map(
                      (url) => ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.network(
                          url,
                          height: 150,
                          fit: BoxFit.cover,
                          loadingBuilder: (context, child, progress) {
                            if (progress == null) return child;
                            return const SizedBox(
                              height: 150,
                              width: 150,
                              child: Center(child: CircularProgressIndicator()),
                            );
                          },
                        ),
                      ),
                    )
                    .toList(),
              ),
            ..._buildFormattedBlocks(context, text),
            if (!showLoader && text.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _MessageActionButton(
                    icon: Icons.content_copy_rounded,
                    label: 'Copy',
                    onTap: () => _copyText(context),
                  ),
                  if (canSpeak)
                    _MessageActionButton(
                      icon: isSpeaking
                          ? Icons.stop_circle_outlined
                          : Icons.volume_up_rounded,
                      label: isSpeaking ? 'Stop' : 'Speak',
                      active: isSpeaking,
                      onTap: () {
                        if (isSpeaking) {
                          onStop?.call();
                        } else {
                          onSpeak?.call(text);
                        }
                      },
                    ),
                  if (!isError && onRegenerate != null)
                    _MessageActionButton(
                      icon: Icons.refresh_rounded,
                      label: 'Regenerate',
                      onTap: onRegenerate!,
                    ),
                  if (isError && onRetry != null)
                    _MessageActionButton(
                      icon: Icons.refresh_rounded,
                      label: 'Try again',
                      color: Colors.red.shade700,
                      onTap: onRetry!,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MessageActionButton extends StatelessWidget {
  const _MessageActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ??
        (active ? const Color(0xFF4F46E5) : const Color(0xFF64748B));
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: active
              ? const Color(0xFF4F46E5).withOpacity(0.1)
              : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active
                ? const Color(0xFF4F46E5).withOpacity(0.35)
                : const Color(0xFFE2E8F0),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: effectiveColor),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: effectiveColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CodeBlockCard extends StatelessWidget {
  const _CodeBlockCard({
    required this.code,
    required this.language,
  });

  final String code;
  final String language;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            decoration: const BoxDecoration(
              color: Color(0xFF1E293B),
              borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
            ),
            child: Row(
              children: [
                Text(
                  language.isEmpty ? 'code' : language,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF94A3B8),
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text('Code copied'),
                          duration: Duration(seconds: 1),
                        ),
                      );
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.content_copy_rounded,
                          size: 13,
                          color: Color(0xFFCBD5E1),
                        ),
                        SizedBox(width: 4),
                        Text(
                          'Copy',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              code,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.45,
                color: Color(0xFFE2E8F0),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
