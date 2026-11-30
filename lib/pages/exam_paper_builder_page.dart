import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'dart:io';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import 'package:pi_qbank/widgets/api_key_dialog.dart';
import '../widgets/custom_app_bar.dart';
import '../bijoy_helper/bijoy_helper.dart' as bh; // Using local bijoy_helper
import '../models/srojonshil_question.dart';
import '../models/highschool_question.dart';
import 'question_paper_preview_page.dart';
import 'highschool_qpaper_generator_page.dart';
import '../services/highschool_export_service.dart';
import '../services/highschool_file_export_service.dart';

class ExamPaperBuilderPage extends StatefulWidget {
  const ExamPaperBuilderPage({super.key});

  @override
  State<ExamPaperBuilderPage> createState() => _ExamPaperBuilderPageState();
}

class _ExamPaperBuilderPageState extends State<ExamPaperBuilderPage>
    with TickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final ImagePicker _picker = ImagePicker();
  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;

  // Form controllers
  final TextEditingController _examTimeController = TextEditingController();
  final TextEditingController _subjectController = TextEditingController();
  final TextEditingController _instituteController = TextEditingController();
  final TextEditingController _totalMarksController = TextEditingController();
  final TextEditingController _directionsController = TextEditingController();

  // Question count controllers
  final TextEditingController _creativeSrojonshilCountController =
      TextEditingController();
  final TextEditingController _shortSangkhiptoCountController =
      TextEditingController();
  final TextEditingController _mcqCountController = TextEditingController();

  // Question type checkboxes
  bool _creativeSrojonshil = false;
  bool _shortSangkhipto = false;
  bool _mcqMultipleChoice = false;

  // Image lists for each question type
  final List<File> _creativeSrojonshilImages = [];
  final List<File> _shortSangkhiptoImages = [];
  final List<File> _mcqImages = [];

  // Generated questions
  List<SrojonshilQuestion> _creativeSrojonshilQuestions = [];
  List<String> _shortSangkhiptoQuestions = [];
  List<String> _mcqQuestions = [];

  // Generated answers
  List<String> _shortSangkhiptoAnswers = [];
  List<String> _mcqAnswers = [];

  bool _isGenerating = false;

  /// 0 = paper details, 1 = question types + generation.
  int _currentStep = 0;

  // Helper function for Bijoy conversion
  String unicodeToBijoy(String unicodeText) {
    return bh.unicodeToBijoy(unicodeText);
  }

  // Color scheme
  static const Color primaryColor = Color(0xFF4285F4); // Google Blue
  static const Color secondaryColor = Color(0xFF0F9D58); // Google Green
  static const Color accentColor = Color(0xFFDB4437); // Google Red
  static const Color successColor = Color(0xFF0F9D58); // Google Green
  static const Color backgroundColor = Color(0xFFF8F9FA);
  static const Color cardColor = Colors.white;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );
    _fadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeInOut,
    ));
    _animationController.forward();

    // Set default values
    _examTimeController.text = '৩ ঘন্টা';
    _directionsController.text =
        'নির্দেশনা: সব প্রশ্নের উত্তর দিতে হবে। প্রতিটি প্রশ্নের উত্তর আলাদা খাতায় লিখতে হবে।';

    // Set default question counts
    _creativeSrojonshilCountController.text = '1';
    _shortSangkhiptoCountController.text = '1';
    _mcqCountController.text = '1';
  }

  Future<void> _pickImages(String questionType) async {
    try {
      final List<XFile> images = await _picker.pickMultiImage(
        imageQuality: 80,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (images.isNotEmpty) {
        setState(() {
          List<File> imageFiles =
              images.map((image) => File(image.path)).toList();
          switch (questionType) {
            case 'creative':
              _creativeSrojonshilImages.addAll(imageFiles);
              break;
            case 'short':
              _shortSangkhiptoImages.addAll(imageFiles);
              break;
            case 'mcq':
              _mcqImages.addAll(imageFiles);
              break;
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      _showErrorSnackBar('ছবি নির্বাচন করা যায়নি: $e');
    }
  }

  void _removeImage(String questionType, int index) {
    setState(() {
      switch (questionType) {
        case 'creative':
          _creativeSrojonshilImages.removeAt(index);
          break;
        case 'short':
          _shortSangkhiptoImages.removeAt(index);
          break;
        case 'mcq':
          _mcqImages.removeAt(index);
          break;
      }
    });
  }

  static const int _maxImageBytes = 15 * 1024 * 1024;

  String _mimeTypeForPath(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.heic') || lower.endsWith('.heif')) {
      return 'image/heic';
    }
    return 'image/jpeg';
  }

  Future<List<Map<String, String>>> _encodeImages(List<File> images) async {
    final encoded = <Map<String, String>>[];
    for (final image in images) {
      final bytes = await image.readAsBytes();
      if (bytes.length > _maxImageBytes) {
        final sizeMb = (bytes.length / (1024 * 1024)).toStringAsFixed(1);
        throw Exception(
            'ছবিটি অনেক বড় ($sizeMb MB)। সর্বোচ্চ ১৫ MB আকারের ছবি ব্যবহার করুন।');
      }
      encoded.add({
        'mime': _mimeTypeForPath(image.path),
        'data': base64Encode(bytes),
      });
    }
    return encoded;
  }

  Future<String> _resolveApiKey(String provider) async {
    var apiKey = await getEffectiveApiKey(provider);
    if (apiKey.isEmpty) {
      switch (provider) {
        case 'openrouter':
          apiKey = AppConfig.openRouterApiKey;
          break;
        case 'google':
          apiKey = AppConfig.geminiApiKey;
          break;
        default:
          apiKey = '';
      }
    }
    return apiKey;
  }

  String _defaultBaseUrl(String provider) {
    switch (provider) {
      case 'openrouter':
        return AppConfig.openRouterBaseUrl;
      case 'openai':
        return 'https://api.openai.com/v1';
      default:
        return 'https://generativelanguage.googleapis.com/v1beta';
    }
  }

  String _resolveBaseUrl(SharedPreferences prefs, String provider) {
    var baseUrl = prefs.getString('global_ai_base_url')?.trim() ?? '';
    if (baseUrl.isEmpty) return _defaultBaseUrl(provider);

    final isGoogleUrl = baseUrl.contains('generativelanguage.googleapis.com');
    final isOpenRouterUrl = baseUrl.contains('openrouter.ai');
    final isOpenAiUrl = baseUrl.contains('api.openai.com');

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

    while (baseUrl.endsWith('/')) {
      baseUrl = baseUrl.substring(0, baseUrl.length - 1);
    }
    return baseUrl;
  }

  String _resolveImageModel(SharedPreferences prefs, String provider) {
    var selectedModel = prefs.getString('global_image_model') ??
        prefs.getString('global_selected_model') ??
        prefs.getString('selected_model') ??
        'gemini-2.0-flash-001';

    if (provider == 'openrouter' && !selectedModel.contains('/')) {
      selectedModel = AppConfig.openRouterModelId;
    }
    if (selectedModel.startsWith('gemma') || selectedModel.contains('image')) {
      if (provider == 'google') {
        selectedModel = 'gemini-2.0-flash-001';
      } else if (provider == 'openrouter') {
        selectedModel = AppConfig.openRouterModelId;
      }
    }
    return selectedModel;
  }

  Uri _buildApiUri(
      String baseUrl, String provider, String model, String apiKey) {
    if (provider == 'google') {
      return Uri.parse('$baseUrl/models/$model:generateContent?key=$apiKey');
    }
    return Uri.parse(baseUrl.endsWith('/chat/completions')
        ? baseUrl
        : '$baseUrl/chat/completions');
  }

  Map<String, String> _buildHeaders({
    required bool isGoogle,
    required String provider,
    required String apiKey,
  }) {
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

  String _buildQuestionPrompt(String questionType, int count) {
    switch (questionType) {
      case 'creative':
        return '''এই ছবি থেকে বাংলায় ঠিক $count টি সৃজনশীল প্রশ্ন তৈরি করুন। প্রতিটি প্রশ্ন নিম্নলিখিত JSON ফরম্যাটে হবে:
[
  {
    "question_number": 1,
    "stem": "(একটি ছোট অনুচ্ছেদ বা তথ্য)",
    "sub_questions": [
      {
        "label": "ক",
        "text": "জ্ঞানমূলক প্রশ্ন",
        "marks": 1
      },
      {
        "label": "খ",
        "text": "অনুধাবনমূলক প্রশ্ন",
        "marks": 2
      },
      {
        "label": "গ",
        "text": "প্রয়োগমূলক প্রশ্ন",
        "marks": 3
      },
      {
        "label": "ঘ",
        "text": "উচ্চতর দক্ষতামূলক প্রশ্ন",
        "marks": 4
      }
    ]
  }
]
শুধুমাত্র JSON অ্যারে আউটপুট করুন, অন্য কোন টেক্সট বা ব্যাখ্যা নয়।''';
      case 'short':
        return '''এই ছবিগুলো থেকে বাংলায় ঠিক $count টি সংক্ষিপ্ত প্রশ্ন এবং তার উত্তর তৈরি করুন। প্রতিটি প্রশ্ন ২-৫ নম্বরের হবে এবং উত্তর ৫০-১০০ শব্দের মধ্যে হওয়া উচিত।
 ফরম্যাট:
 প্রশ্ন: [প্রশ্ন]
 উত্তর: [উত্তর]
 
 প্রতিটি প্রশ্ন ও উত্তর আলাদাভাবে ক্রমিক নম্বর দিয়ে শুরু করুন (যেমন: ১. প্রশ্ন: [প্রশ্ন]\nউত্তর: [উত্তর], ২. প্রশ্ন: [প্রশ্ন]\nউত্তর: [উত্তর])। প্রশ্ন ও উত্তর বাংলায় লিখুন।''';
      case 'mcq':
        return '''এই ছবিগুলো থেকে বাংলায় ঠিক $count টি বহুনির্বাচনি প্রশ্ন (MCQ) তৈরি করুন। প্রতিটি প্রশ্নে:
১. প্রশ্ন
২. চারটি অপশন (ক, খ, গ, ঘ)
৩. সঠিক উত্তর নির্দেশ করুন

ফরম্যাট:
প্রশ্ন: [প্রশ্ন]
ক) [অপশন ক]
খ) [অপশন খ]
গ) [অপশন গ]
ঘ) [অপশন ঘ]
সঠিক উত্তর: [সঠিক অপশন, যেমন ক)]

প্রতিটি প্রশ্ন আলাদাভাবে ক্রমিক নম্বর দিয়ে শুরু করুন (যেমন: ১. প্রশ্ন: [প্রশ্ন]..., ২. প্রশ্ন: [প্রশ্ন]...)। প্রশ্ন, অপশন এবং সঠিক উত্তর সব বাংলায় লিখুন।''';
      default:
        return '';
    }
  }

  String _extractReplyText(Map<String, dynamic> jsonResponse) {
    final candidates = jsonResponse['candidates'];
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

    final choices = jsonResponse['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        final message = first['message'];
        if (message is Map && message['content'] != null) {
          return message['content'].toString();
        }
      }
    }
    return '';
  }

  Future<String> _requestQuestionsFromImages({
    required List<Map<String, String>> images,
    required String prompt,
    required Uri url,
    required Map<String, String> headers,
    required bool isGoogle,
    required String selectedModel,
  }) async {
    dynamic requestBody;
    if (isGoogle) {
      requestBody = {
        "contents": [
          {
            "role": "user",
            "parts": [
              for (final image in images)
                {
                  "inline_data": {
                    "mime_type": image['mime'],
                    "data": image['data'],
                  }
                },
              {"text": prompt},
            ]
          }
        ]
      };
    } else {
      requestBody = {
        "model": selectedModel,
        "messages": [
          {
            "role": "user",
            "content": [
              {"type": "text", "text": prompt},
              for (final image in images)
                {
                  "type": "image_url",
                  "image_url": {
                    "url": "data:${image['mime']};base64,${image['data']}"
                  }
                },
            ]
          }
        ]
      };
    }

    final response = await http.post(
      url,
      headers: headers,
      body: json.encode(requestBody),
    );

    if (response.statusCode != 200) {
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      final snippet = body.length > 300 ? body.substring(0, 300) : body;
      throw Exception('AI API ত্রুটি (${response.statusCode}): $snippet');
    }

    final decoded = json.decode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) {
      throw Exception('AI API থেকে অপ্রত্যাশিত উত্তর পাওয়া গেছে।');
    }
    final reply = _extractReplyText(Map<String, dynamic>.from(decoded));
    if (reply.trim().isEmpty) {
      throw Exception('AI API থেকে খালি উত্তর পাওয়া গেছে।');
    }
    debugPrint('Raw API Reply (Diagnostic): $reply');
    return reply;
  }

  List<String> _splitQuestionBlocks(String reply) {
    final trimmed = reply.trim();
    if (trimmed.isEmpty) return const [];

    var starts = RegExp(
      r'^[ \t]*(?:[০-৯]+|[0-9]+)[.)][ \t]*',
      multiLine: true,
    ).allMatches(trimmed).toList();

    if (starts.isEmpty) {
      starts = RegExp(
        r'^[ \t]*(?:প্রশ্ন|Question)\s*[:.]\s*',
        multiLine: true,
        caseSensitive: false,
      ).allMatches(trimmed).toList();
    }

    if (starts.isEmpty) return [trimmed];

    final blocks = <String>[];
    for (var i = 0; i < starts.length; i++) {
      final start = starts[i].start;
      final end = i + 1 < starts.length ? starts[i + 1].start : trimmed.length;
      final block = trimmed.substring(start, end).trim();
      if (block.isNotEmpty) blocks.add(block);
    }
    return blocks;
  }

  String _stripQuestionPrefix(String text) {
    var cleaned = text.trim();
    cleaned = cleaned.replaceFirst(
      RegExp(r'^[ \t]*(?:[০-৯]+|[0-9]+)[.)][ \t]*'),
      '',
    );
    cleaned = cleaned.replaceFirst(
      RegExp(r'^(?:প্রশ্ন|Question)\s*[:.]\s*', caseSensitive: false),
      '',
    );
    return cleaned.trim();
  }

  void _parseCreativeQuestions(String reply) {
    var jsonString = reply.trim();
    final fenceMatch = RegExp(
      r'```(?:json)?\s*([\s\S]*?)```',
      caseSensitive: false,
    ).firstMatch(jsonString);
    if (fenceMatch != null) {
      jsonString = fenceMatch.group(1)!.trim();
    }

    final arrayStart = jsonString.indexOf('[');
    final arrayEnd = jsonString.lastIndexOf(']');
    if (arrayStart < 0 || arrayEnd <= arrayStart) {
      throw Exception('সৃজনশীল প্রশ্নের JSON পাওয়া যায়নি।');
    }
    jsonString = jsonString.substring(arrayStart, arrayEnd + 1);

    final decoded = json.decode(jsonString);
    if (decoded is! List) {
      throw Exception('সৃজনশীল প্রশ্নের ফরম্যাট সঠিক নয়।');
    }

    final parsed = <SrojonshilQuestion>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      try {
        parsed
            .add(SrojonshilQuestion.fromJson(Map<String, dynamic>.from(item)));
      } catch (error) {
        debugPrint('Skipping malformed creative question: $error');
      }
    }
    if (parsed.isEmpty) {
      throw Exception('কোনো সৃজনশীল প্রশ্ন পাওয়া যায়নি।');
    }
    _creativeSrojonshilQuestions.addAll(parsed);
  }

  void _parseShortQuestionsAndAnswers(
    String reply,
    List<String> questions,
    List<String> answers,
  ) {
    for (final qText in _splitQuestionBlocks(reply)) {
      final match = RegExp(
        r'প্রশ্ন\s*:\s*(.*?)\r?\n\s*(?:উত্তর|উঃ)\s*:\s*(.*)',
        dotAll: true,
        caseSensitive: false,
      ).firstMatch(qText);

      if (match != null) {
        questions.add(match.group(1)!.trim());
        answers.add(match.group(2)!.trim());
      } else {
        questions.add(_stripQuestionPrefix(qText));
        answers.add('উত্তর পাওয়া যায়নি');
      }
    }
  }

  void _parseMcqQuestionsAndAnswers(
    String reply,
    List<String> questions,
    List<String> answers,
  ) {
    for (final qText in _splitQuestionBlocks(reply)) {
      final match = RegExp(
        r'প্রশ্ন\s*:\s*(.*?)\r?\n(.*?)\r?\n\s*(?:সঠিক\s*উত্তর(?:টি)?|Correct\s*answer)\s*:\s*(.*)',
        dotAll: true,
        caseSensitive: false,
      ).firstMatch(qText);

      if (match != null) {
        questions.add('${match.group(1)!.trim()}\n${match.group(2)!.trim()}');
        answers.add(match.group(3)!.trim());
      } else {
        questions.add(_stripQuestionPrefix(qText));
        answers.add('সঠিক উত্তর পাওয়া যায়নি');
      }
    }
  }

  Future<Map<String, dynamic>> _generateQuestionsAndAnswersFromImages(
      List<File> images, String questionType, int count) async {
    final prefs = await SharedPreferences.getInstance();
    final provider = prefs.getString('global_ai_provider') ?? 'google';

    final apiKey = await _resolveApiKey(provider);
    if (apiKey.isEmpty) {
      throw Exception('API Key সেট করা নেই। অনুগ্রহ করে API Key সেটআপ করুন।');
    }

    final selectedModel = _resolveImageModel(prefs, provider);
    final baseUrl = _resolveBaseUrl(prefs, provider);
    final isGoogle = provider == 'google';
    final url = _buildApiUri(baseUrl, provider, selectedModel, apiKey);
    final headers = _buildHeaders(
      isGoogle: isGoogle,
      provider: provider,
      apiKey: apiKey,
    );

    final encodedImages = await _encodeImages(images);
    final prompt = _buildQuestionPrompt(questionType, count);
    final reply = await _requestQuestionsFromImages(
      images: encodedImages,
      prompt: prompt,
      url: url,
      headers: headers,
      isGoogle: isGoogle,
      selectedModel: selectedModel,
    );

    final questions = <String>[];
    final answers = <String>[];
    switch (questionType) {
      case 'creative':
        _parseCreativeQuestions(reply);
        break;
      case 'short':
        _parseShortQuestionsAndAnswers(reply, questions, answers);
        break;
      case 'mcq':
        _parseMcqQuestionsAndAnswers(reply, questions, answers);
        break;
      default:
        throw Exception('অসমর্থিত প্রশ্নের ধরন: $questionType');
    }

    return {'questions': questions, 'answers': answers};
  }

  bool _validatePaperDetails() {
    final valid = _formKey.currentState?.validate() ?? false;
    if (!valid) {
      _showErrorSnackBar(
          'অনুগ্রহ করে প্রয়োজনীয় তথ্যগুলো সঠিকভাবে পূরণ করুন।');
    }
    return valid;
  }

  Future<void> _generateQuestions() async {
    if (!_validatePaperDetails()) return;

    setState(() {
      _isGenerating = true;
      _creativeSrojonshilQuestions = []; // Clear previous creative questions
      _shortSangkhiptoQuestions = []; // Clear previous short questions
      _shortSangkhiptoAnswers = []; // Clear previous short answers
      _mcqQuestions = []; // Clear previous MCQ questions
      _mcqAnswers = []; // Clear previous MCQ answers
    });

    final errors = <String>[];
    try {
      if (_creativeSrojonshil && _creativeSrojonshilImages.isNotEmpty) {
        final int count =
            int.tryParse(_creativeSrojonshilCountController.text) ?? 1;
        try {
          await _generateQuestionsAndAnswersFromImages(
              _creativeSrojonshilImages, 'creative', count);
        } catch (e) {
          errors.add('সৃজনশীল: $e');
        }
      }

      if (_shortSangkhipto && _shortSangkhiptoImages.isNotEmpty) {
        final int count =
            int.tryParse(_shortSangkhiptoCountController.text) ?? 1;
        try {
          final result = await _generateQuestionsAndAnswersFromImages(
              _shortSangkhiptoImages, 'short', count);
          _shortSangkhiptoQuestions = result['questions']!;
          _shortSangkhiptoAnswers = result['answers']!;
        } catch (e) {
          errors.add('সংক্ষিপ্ত: $e');
        }
      } else {
        _shortSangkhiptoQuestions = [];
        _shortSangkhiptoAnswers = [];
      }

      if (_mcqMultipleChoice && _mcqImages.isNotEmpty) {
        final int count = int.tryParse(_mcqCountController.text) ?? 1;
        try {
          final result = await _generateQuestionsAndAnswersFromImages(
              _mcqImages, 'mcq', count);
          _mcqQuestions = result['questions']!;
          _mcqAnswers = result['answers']!;
        } catch (e) {
          errors.add('MCQ: $e');
        }
      } else {
        _mcqQuestions = [];
        _mcqAnswers = [];
      }

      if (!mounted) return;
      if (_hasGeneratedQuestions()) {
        if (errors.isEmpty) {
          _showSuccessSnackBar('প্রশ্ন সফলভাবে তৈরি হয়েছে!');
        } else {
          _showWarningSnackBar('কিছু প্রশ্ন তৈরি হয়নি: ${errors.first}');
        }
        await _openGeneratedPreview();
      } else {
        _showErrorSnackBar(
            errors.isNotEmpty ? errors.first : 'প্রশ্ন তৈরি করা যায়নি।');
      }
      debugPrint('Creative Questions: ${_creativeSrojonshilQuestions.length}');
      debugPrint('Short Questions: ${_shortSangkhiptoQuestions.length}');
      debugPrint('MCQ Questions: ${_mcqQuestions.length}');
      debugPrint('Has Generated Questions: ${_hasGeneratedQuestions()}');
    } catch (e) {
      if (!mounted) return;
      _showErrorSnackBar('ত্রুটি: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isGenerating = false;
        });
      }
    }
  }

  Future<void> _generateQuestionPDF() async {
    if (!_validatePaperDetails()) return;

    final pdf = pw.Document();

    final fontData =
        await rootBundle.load('assets/fonts/SutonnyMJ Regular.ttf');
    final font = pw.Font.ttf(fontData);
    final boldFont = font;

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.copyWith(
          marginBottom: 0.2 * PdfPageFormat.cm,
        ),
        theme: pw.ThemeData.withFont(
          base: font,
          bold: boldFont,
        ),
        build: (pw.Context context) {
          return [
            // Header
            pw.Center(
              child: pw.Column(
                children: [
                  pw.Text(
                    unicodeToBijoy(_instituteController.text),
                    style: pw.TextStyle(
                        fontSize: 18,
                        fontWeight: pw.FontWeight.bold,
                        font: boldFont),
                  ),
                  pw.SizedBox(height: 10),
                  pw.Text(
                    unicodeToBijoy('বিষয়: ${_subjectController.text}'),
                    style: pw.TextStyle(
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                        font: boldFont),
                  ),
                  pw.SizedBox(height: 5),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                          unicodeToBijoy('সময়: ${_examTimeController.text}'),
                          style: pw.TextStyle(font: font)),
                      pw.Text(
                          unicodeToBijoy(
                              'পূর্ণমান: ${_totalMarksController.text}'),
                          style: pw.TextStyle(font: font)),
                    ],
                  ),
                  pw.SizedBox(height: 20),
                ],
              ),
            ),

            // Directions
            if (_directionsController.text.isNotEmpty) ...[
              pw.Center(
                child: pw.Text(
                  unicodeToBijoy(_directionsController.text),
                  style: pw.TextStyle(
                      fontSize: 12, fontStyle: pw.FontStyle.italic, font: font),
                ),
              ),
              pw.SizedBox(height: 20),
            ],

            // Creative Questions
            if (_creativeSrojonshil &&
                _creativeSrojonshilQuestions.isNotEmpty) ...[
              pw.Center(
                child: pw.Text(
                  unicodeToBijoy('সৃজনশীল প্রশ্ন'),
                  style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      font: boldFont),
                ),
              ),
              pw.SizedBox(height: 10),
              ...List.generate(
                _creativeSrojonshilQuestions.length,
                (index) {
                  final question = _creativeSrojonshilQuestions[index];
                  return pw.Container(
                    margin: const pw.EdgeInsets.only(bottom: 12),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          unicodeToBijoy(
                              '${question.questionNumber}. ${question.stem}'),
                          style: pw.TextStyle(fontSize: 12, font: boldFont),
                        ),
                        pw.SizedBox(height: 5),
                        ...question.subQuestions.map(
                          (subQ) => pw.Padding(
                            padding: const pw.EdgeInsets.symmetric(vertical: 2),
                            child: pw.Row(
                              mainAxisAlignment:
                                  pw.MainAxisAlignment.spaceBetween,
                              children: [
                                pw.Expanded(
                                  child: pw.Text(
                                    unicodeToBijoy(
                                        '${subQ.label}) ${subQ.text}'),
                                    style:
                                        pw.TextStyle(fontSize: 12, font: font),
                                  ),
                                ),
                                pw.Text(
                                  unicodeToBijoy('(${subQ.marks})'),
                                  style: pw.TextStyle(fontSize: 12, font: font),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],

            // Short Questions
            if (_shortSangkhipto && _shortSangkhiptoQuestions.isNotEmpty) ...[
              pw.Center(
                child: pw.Text(
                  unicodeToBijoy('সংক্ষিপ্ত প্রশ্ন'),
                  style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      font: boldFont),
                ),
              ),
              pw.SizedBox(height: 10),
              ...List.generate(
                _shortSangkhiptoQuestions.length,
                (index) => pw.Container(
                  margin:
                      pw.EdgeInsets.only(bottom: 6), // Decreased from 15 to 8
                  child: pw.Text(
                    unicodeToBijoy(
                        '${index + 1}. ${_shortSangkhiptoQuestions[index]}'),
                    style: pw.TextStyle(fontSize: 12, font: font),
                  ),
                ),
              ),
            ],

            // MCQ Questions
            if (_mcqMultipleChoice && _mcqQuestions.isNotEmpty) ...[
              pw.SizedBox(height: 20),
              pw.Center(
                child: pw.Text(
                  unicodeToBijoy('বহুনির্বাচনি প্রশ্ন'),
                  style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      font: boldFont),
                ),
              ),
              pw.SizedBox(height: 10),
              ...List.generate(
                (_mcqQuestions.length / 2).ceil(),
                (index) {
                  final int firstIndex = index * 2;
                  final int? secondIndex =
                      (firstIndex + 1) < _mcqQuestions.length
                          ? (firstIndex + 1)
                          : null;
                  final firstLines = _mcqLines(_mcqQuestions[firstIndex]);
                  final firstOptions = firstLines.length > 1
                      ? firstLines.sublist(1)
                      : const <String>[];
                  final secondLines = secondIndex == null
                      ? const <String>[]
                      : _mcqLines(_mcqQuestions[secondIndex]);
                  final secondOptions = secondLines.length > 1
                      ? secondLines.sublist(1)
                      : const <String>[];
                  return pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Expanded(
                        child: pw.Padding(
                          padding:
                              const pw.EdgeInsets.only(bottom: 10, right: 10),
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                unicodeToBijoy(
                                    '${firstIndex + 1}. ${firstLines.isEmpty ? '' : firstLines.first}'),
                                style: pw.TextStyle(fontSize: 12, font: font),
                              ),
                              pw.SizedBox(height: 3),
                              pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.start,
                                children: firstOptions
                                    .map(
                                      (option) => pw.Padding(
                                        padding:
                                            const pw.EdgeInsets.only(top: 3),
                                        child: pw.Text(
                                          unicodeToBijoy(option),
                                          style: pw.TextStyle(
                                              fontSize: 12, font: font),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (secondIndex != null)
                        pw.Expanded(
                          child: pw.Padding(
                            padding:
                                const pw.EdgeInsets.only(bottom: 10, left: 10),
                            child: pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.start,
                              children: [
                                pw.Text(
                                  unicodeToBijoy(
                                      '${secondIndex + 1}. ${secondLines.isEmpty ? '' : secondLines.first}'),
                                  style: pw.TextStyle(fontSize: 12, font: font),
                                ),
                                pw.SizedBox(height: 5),
                                pw.Column(
                                  crossAxisAlignment:
                                      pw.CrossAxisAlignment.start,
                                  children: secondOptions
                                      .map(
                                        (option) => pw.Padding(
                                          padding:
                                              const pw.EdgeInsets.only(top: 3),
                                          child: pw.Text(
                                            unicodeToBijoy(option),
                                            style: pw.TextStyle(
                                                fontSize: 12, font: font),
                                          ),
                                        ),
                                      )
                                      .toList(),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (secondIndex == null)
                        pw.Expanded(
                          child: pw.Container(),
                        ),
                    ],
                  );
                },
              ),
            ],
          ];
        },
      ),
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
    );
  }

  Future<void> _generateAnswerPDF() async {
    if (!_validatePaperDetails()) return;

    final answersPdf = pw.Document();

    final fontData =
        await rootBundle.load('assets/fonts/SutonnyMJ Regular.ttf');
    final font = pw.Font.ttf(fontData);
    final boldFont = font;

    answersPdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.copyWith(
          marginBottom: 0.2 * PdfPageFormat.cm,
        ),
        theme: pw.ThemeData.withFont(
          base: font,
          bold: boldFont,
        ),
        build: (pw.Context context) {
          return [
            pw.Center(
              child: pw.Column(
                children: [
                  pw.Text(
                    unicodeToBijoy(_instituteController.text),
                    style: pw.TextStyle(
                        fontSize: 18,
                        fontWeight: pw.FontWeight.bold,
                        font: boldFont),
                  ),
                  pw.SizedBox(height: 10),
                  pw.Text(
                    unicodeToBijoy('বিষয়: ${_subjectController.text}'),
                    style: pw.TextStyle(
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                        font: boldFont),
                  ),
                  pw.SizedBox(height: 20),
                  pw.Text(
                    unicodeToBijoy('উত্তরপত্র'),
                    style: pw.TextStyle(
                        fontSize: 20,
                        fontWeight: pw.FontWeight.bold,
                        font: boldFont),
                  ),
                  pw.SizedBox(height: 20),
                ],
              ),
            ),
            if (_shortSangkhipto && _shortSangkhiptoAnswers.isNotEmpty) ...[
              pw.Center(
                child: pw.Text(
                  unicodeToBijoy('সংক্ষিপ্ত প্রশ্নের উত্তর'),
                  style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      font: boldFont),
                ),
              ),
              pw.SizedBox(height: 10),
              ...List.generate(
                _shortSangkhiptoAnswers.length,
                (index) => pw.Container(
                  margin: pw.EdgeInsets.only(bottom: 15),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        unicodeToBijoy('প্রশ্ন ${index + 1}.'),
                        style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            font: font),
                      ),
                      pw.Text(
                        unicodeToBijoy(_shortSangkhiptoAnswers[index]),
                        style: pw.TextStyle(fontSize: 12, font: font),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_mcqMultipleChoice && _mcqAnswers.isNotEmpty) ...[
              pw.SizedBox(height: 20),
              pw.Text(
                unicodeToBijoy('বহুনির্বাচনি প্রশ্নের উত্তর'),
                style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    font: boldFont),
              ),
              pw.SizedBox(height: 10),
              ...List.generate(
                _mcqAnswers.length,
                (index) => pw.Container(
                  margin: pw.EdgeInsets.only(bottom: 15),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        unicodeToBijoy('প্রশ্ন ${index + 1}.'),
                        style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            font: font),
                      ),
                      pw.Text(
                        unicodeToBijoy(_mcqAnswers[index]),
                        style: pw.TextStyle(fontSize: 12, font: font),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ];
        },
      ),
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => answersPdf.save(),
    );
  }

  void _showSuccessSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: successColor,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.error, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: accentColor,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  void _showWarningSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: Colors.orange.shade800,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  Widget _buildGradientCard({required Widget child, List<Color>? colors}) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors ?? [cardColor, cardColor],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.1),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _buildCustomTextField({
    required TextEditingController controller,
    required String labelText,
    required IconData icon,
    String? Function(String?)? validator,
    TextInputType keyboardType = TextInputType.text,
    int maxLines = 1,
    bool required = false,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        controller: controller,
        decoration: InputDecoration(
          labelText: '$labelText${required ? ' *' : ''}',
          prefixIcon: Icon(icon, color: primaryColor),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide(color: Colors.grey.shade300),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide(color: Colors.grey.shade300),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: const BorderSide(color: primaryColor, width: 2),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: const BorderSide(color: accentColor, width: 2),
          ),
          filled: true,
          fillColor: Colors.grey.shade50,
          labelStyle: TextStyle(color: Colors.grey.shade700),
        ),
        validator: validator,
        keyboardType: keyboardType,
        maxLines: maxLines,
      ),
    );
  }

  Widget _buildQuestionTypeCard({
    required String title,
    required String subtitle,
    required bool value,
    required Function(bool?) onChanged,
    required String questionType,
    required List<File> images,
    required IconData icon,
    required Color color,
    required TextEditingController countController,
  }) {
    return _buildGradientCard(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: color, size: 24),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                ),
                Transform.scale(
                  scale: 1.2,
                  child: Checkbox(
                    value: value,
                    onChanged: onChanged,
                    activeColor: color,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ],
            ),
            if (value) ...[
              const SizedBox(height: 20),
              _buildCustomTextField(
                controller: countController,
                labelText: 'প্রশ্নের সংখ্যা',
                icon: Icons.numbers,
                keyboardType: TextInputType.number,
                required: true,
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'প্রশ্নের সংখ্যা প্রয়োজন';
                  }
                  if (int.tryParse(value) == null || int.parse(value) <= 0) {
                    return 'একটি বৈধ সংখ্যা লিখুন';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => _pickImages(questionType),
                  icon: const Icon(Icons.add_photo_alternate),
                  label: const Text('ছবি যোগ করুন'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: color,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (images.isNotEmpty)
                SizedBox(
                  height: 120,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: images.length,
                    itemBuilder: (context, index) {
                      return Container(
                        margin: const EdgeInsets.only(right: 12),
                        child: Stack(
                          children: [
                            Container(
                              width: 100,
                              height: 100,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                image: DecorationImage(
                                  image: FileImage(images[index]),
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                            Positioned(
                              top: -8,
                              right: -8,
                              child: GestureDetector(
                                onTap: () => _removeImage(questionType, index),
                                child: Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: const BoxDecoration(
                                    color: accentColor,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.close,
                                    color: Colors.white,
                                    size: 16,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAnimatedButton({
    required String text,
    required VoidCallback? onPressed,
    required Color backgroundColor,
    required IconData icon,
    bool isLoading = false,
    double width = double.infinity,
  }) {
    return SizedBox(
      width: width,
      height: 56,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: isLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2,
                ),
              )
            : Icon(icon),
        label: Text(
          text,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: backgroundColor,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          elevation: 0,
          shadowColor: backgroundColor.withOpacity(0.3),
        ),
      ),
    );
  }

  Widget _buildStepSelector() {
    Widget tab({
      required int step,
      required String number,
      required IconData icon,
      required String label,
    }) {
      final active = _currentStep == step;
      return Expanded(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              if (step == 1 && _currentStep == 0 && !_validatePaperDetails()) {
                return;
              }
              setState(() => _currentStep = step);
            },
            borderRadius: BorderRadius.circular(11),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                color: active
                    ? primaryColor.withOpacity(0.08)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: active
                      ? primaryColor.withOpacity(0.35)
                      : Colors.transparent,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: active ? primaryColor : Colors.grey.shade200,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        number,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: active ? Colors.white : Colors.grey.shade600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          icon,
                          size: 15,
                          color: active ? primaryColor : Colors.grey.shade500,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight:
                                  active ? FontWeight.w700 : FontWeight.w500,
                              color:
                                  active ? primaryColor : Colors.grey.shade600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          tab(
            step: 0,
            number: '১',
            icon: Icons.info_outline,
            label: 'তথ্য পূরণ',
          ),
          const SizedBox(width: 6),
          tab(
            step: 1,
            number: '২',
            icon: Icons.quiz_outlined,
            label: 'প্রশ্ন তৈরি',
          ),
        ],
      ),
    );
  }

  Widget _buildStepSummary() {
    final subject = _subjectController.text.trim();
    final institute = _instituteController.text.trim();
    final details = <String>[
      if (institute.isNotEmpty) institute,
      if (_totalMarksController.text.trim().isNotEmpty)
        '${_totalMarksController.text.trim()} নম্বর',
      if (_examTimeController.text.trim().isNotEmpty)
        _examTimeController.text.trim(),
    ];

    return _buildGradientCard(
      colors: [const Color(0xFFEEF2FF), const Color(0xFFF0FDFA)],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.description_outlined, color: primaryColor, size: 19),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    subject.isEmpty ? 'প্রশ্নপত্র' : '$subject প্রশ্নপত্র',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    details.isEmpty
                        ? 'কোনো তথ্য দেওয়া হয়নি'
                        : details.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _currentStep = 0),
              child: const Text('বদলান'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: CustomAppBar(
        title: 'পরীক্ষার প্রশ্নপত্র তৈরি করুন',
        actions: [
          IconButton(
            onPressed: () => showApiKeyDialog(context),
            tooltip: 'API Key সেট করুন',
            icon: const Icon(Icons.vpn_key_rounded, color: primaryColor),
          ),
        ],
      ),
      body: FadeTransition(
        opacity: _fadeAnimation,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildStepSelector(),
                const SizedBox(height: 12),
                if (_currentStep == 0) ...[
                  // The single Exam Paper Builder entry also exposes the
                  // question-bank paper workflow, so it is no longer a separate
                  // tool on the Tools page.
                  _buildGradientCard(
                    colors: [
                      const Color(0xFFEDE9FE),
                      const Color(0xFFE0F2FE),
                    ],
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 8),
                      leading: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF5C35E3).withOpacity(0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.menu_book_rounded,
                            color: Color(0xFF5C35E3)),
                      ),
                      title: const Text(
                        'Cloud Question Bank',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: const Text(
                        'গুগল শিটের প্রশ্ন নিয়ে একই লাইভ প্রিভিউতে প্রশ্নপত্র তৈরি করুন',
                      ),
                      trailing: const Icon(Icons.arrow_forward_ios,
                          size: 18, color: Color(0xFF5C35E3)),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                const HighSchoolQPaperGeneratorPage(),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Basic Information
                  _buildGradientCard(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: primaryColor.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(Icons.info_outline,
                                    color: primaryColor),
                              ),
                              const SizedBox(width: 12),
                              const Text(
                                'মৌলিক তথ্য',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          _buildCustomTextField(
                            controller: _instituteController,
                            labelText: 'প্রতিষ্ঠানের নাম',
                            icon: Icons.school,
                            required: true,
                            validator: (value) {
                              if (value == null || value.isEmpty) {
                                return 'প্রতিষ্ঠানের নাম প্রয়োজন';
                              }
                              return null;
                            },
                          ),
                          _buildCustomTextField(
                            controller: _subjectController,
                            labelText: 'বিষয়ের নাম',
                            icon: Icons.subject,
                            required: true,
                            validator: (value) {
                              if (value == null || value.isEmpty) {
                                return 'বিষয়ের নাম প্রয়োজন';
                              }
                              return null;
                            },
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: _buildCustomTextField(
                                  controller: _totalMarksController,
                                  labelText: 'মোট নম্বর',
                                  icon: Icons.grade,
                                  keyboardType: TextInputType.number,
                                  required: true,
                                  validator: (value) {
                                    if (value == null || value.isEmpty) {
                                      return 'মোট নম্বর প্রয়োজন';
                                    }
                                    return null;
                                  },
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: _buildCustomTextField(
                                  controller: _examTimeController,
                                  labelText: 'পরীক্ষার সময়',
                                  icon: Icons.access_time,
                                ),
                              ),
                            ],
                          ),
                          _buildCustomTextField(
                            controller: _directionsController,
                            labelText: 'পরীক্ষার্থীদের জন্য নির্দেশনা',
                            icon: Icons.description,
                            maxLines: 3,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        if (_validatePaperDetails()) {
                          setState(() => _currentStep = 1);
                        }
                      },
                      icon: const Icon(Icons.arrow_forward_rounded),
                      label: const Text(
                        'পরবর্তী ধাপ',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
                if (_currentStep == 1) ...[
                  _buildStepSummary(),
                  const SizedBox(height: 12),

                  // Question Types Header
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: secondaryColor.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.quiz, color: secondaryColor),
                      ),
                      const SizedBox(width: 12),
                      const Text(
                        'প্রশ্নের ধরন নির্বাচন করুন',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Question Types
                  _buildQuestionTypeCard(
                    title: 'সৃজনশীল প্রশ্ন',
                    subtitle: 'উদ্দীপক সহ ৪ ধাপের প্রশ্ন',
                    value: _creativeSrojonshil,
                    onChanged: (value) {
                      setState(() {
                        _creativeSrojonshil = value!;
                      });
                    },
                    questionType: 'creative',
                    images: _creativeSrojonshilImages,
                    icon: Icons.create,
                    color: primaryColor,
                    countController: _creativeSrojonshilCountController,
                  ),
                  const SizedBox(height: 16),

                  _buildQuestionTypeCard(
                    title: 'সংক্ষিপ্ত প্রশ্ন',
                    subtitle: '২-৫ নম্বরের সংক্ষিপ্ত প্রশ্ন',
                    value: _shortSangkhipto,
                    onChanged: (value) {
                      setState(() {
                        _shortSangkhipto = value!;
                      });
                    },
                    questionType: 'short',
                    images: _shortSangkhiptoImages,
                    icon: Icons.short_text,
                    color: secondaryColor,
                    countController: _shortSangkhiptoCountController,
                  ),
                  const SizedBox(height: 16),

                  _buildQuestionTypeCard(
                    title: 'বহুনির্বাচনি প্রশ্ন (MCQ)',
                    subtitle: '৪টি অপশন সহ MCQ প্রশ্ন',
                    value: _mcqMultipleChoice,
                    onChanged: (value) {
                      setState(() {
                        _mcqMultipleChoice = value!;
                      });
                    },
                    questionType: 'mcq',
                    images: _mcqImages,
                    icon: Icons.radio_button_checked,
                    color: accentColor,
                    countController: _mcqCountController,
                  ),
                  const SizedBox(height: 24),

                  // Action Buttons
                  _buildAnimatedButton(
                    text: 'প্রশ্ন তৈরি করুন',
                    onPressed: (_isGenerating || !_hasSelectedTypeWithImages())
                        ? null
                        : _generateQuestions,
                    backgroundColor: Color(0xFF6C63FF), //set color to violet
                    icon: Icons.auto_awesome,
                    isLoading: _isGenerating,
                  ),
                  if (_hasGeneratedQuestions()) ...[
                    const SizedBox(height: 16),
                    _buildAnimatedButton(
                      text: 'প্রশ্নপত্র PDF তৈরি করুন',
                      onPressed: (_hasGeneratedQuestions())
                          ? _generateQuestionPDF
                          : null,
                      backgroundColor: primaryColor,
                      icon: Icons.picture_as_pdf,
                    ),
                    const SizedBox(height: 16),
                    _buildAnimatedButton(
                      text: 'উত্তরপত্র PDF তৈরি করুন',
                      onPressed: (_hasGeneratedQuestions() &&
                              (_shortSangkhiptoAnswers.isNotEmpty ||
                                  _mcqAnswers.isNotEmpty))
                          ? _generateAnswerPDF
                          : null,
                      backgroundColor: secondaryColor,
                      icon: Icons.assignment_turned_in,
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _showGeneratedQuestions,
                            icon: const Icon(Icons.preview),
                            label: const Text('লাইভ প্রিভিউ দেখুন'),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              foregroundColor: Color(0xFF6C63FF),
                              side: const BorderSide(color: Color(0xFF6C63FF)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _currentStep = 0),
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: const Text('তথ্য সম্পাদনা করুন'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      foregroundColor: primaryColor,
                      side: const BorderSide(color: Color(0xFFB8C0F5)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _hasSelectedTypeWithImages() {
    return (_creativeSrojonshil && _creativeSrojonshilImages.isNotEmpty) ||
        (_shortSangkhipto && _shortSangkhiptoImages.isNotEmpty) ||
        (_mcqMultipleChoice && _mcqImages.isNotEmpty);
  }

  bool _hasGeneratedQuestions() {
    return _creativeSrojonshilQuestions.isNotEmpty ||
        _shortSangkhiptoQuestions.isNotEmpty ||
        _mcqQuestions.isNotEmpty;
  }

  List<String> _mcqLines(String rawQuestion) {
    return rawQuestion
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }

  /// Convert this page's generated payloads to the shared high-school paper
  /// model. That lets the builder use the same HTML/live-preview pipeline as
  /// the question-bank paper generator.
  List<HighSchoolQuestion> _generatedHighSchoolQuestions() {
    final subject = _subjectController.text.trim();
    final questions = <HighSchoolQuestion>[];

    for (var index = 0; index < _creativeSrojonshilQuestions.length; index++) {
      final question = _creativeSrojonshilQuestions[index];
      questions.add(
        HighSchoolQuestion(
          id: 'generated-cq-${index + 1}',
          className: '',
          subject: subject,
          chapterNumber: '',
          chapterName: '',
          questionType: 'CQ',
          stemText: question.stem,
          stemImageUrl: '',
          subQuestionsData: [
            for (final subQuestion in question.subQuestions)
              CqSubQuestion(
                label: subQuestion.label,
                mark: subQuestion.marks,
                text: subQuestion.text,
              ),
          ],
          boardYearTag: '',
          isSelected: true,
        ),
      );
    }

    for (var index = 0; index < _shortSangkhiptoQuestions.length; index++) {
      questions.add(
        HighSchoolQuestion.manual(
          className: '',
          subject: subject,
          chapterNumber: '',
          chapterName: '',
          questionType: 'RQ',
          text: _shortSangkhiptoQuestions[index],
        ),
      );
    }

    for (var index = 0; index < _mcqQuestions.length; index++) {
      final parsed = _parseGeneratedMcq(_mcqQuestions[index]);
      final correctAnswer = index < _mcqAnswers.length
          ? _mcqAnswers[index]
          : parsed.correctAnswer;
      questions.add(
        HighSchoolQuestion.manual(
          className: '',
          subject: subject,
          chapterNumber: '',
          chapterName: '',
          questionType: 'MCQ',
          text: parsed.question,
          options: parsed.options,
          correctAnswer: correctAnswer,
        ),
      );
    }

    return questions;
  }

  _GeneratedMcq _parseGeneratedMcq(String rawQuestion) {
    final lines = rawQuestion
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.isEmpty) {
      return const _GeneratedMcq(question: '', options: [], correctAnswer: '');
    }

    var question = lines.first.replaceFirst(
      RegExp(r'^\s*[0-9০-৯]+[.)]\s*'),
      '',
    );
    question = question.replaceFirst(
      RegExp(r'^(প্রশ্ন|Question)\s*:\s*', caseSensitive: false),
      '',
    );

    final options = <String>[];
    var correctAnswer = '';
    for (final line in lines.skip(1)) {
      final optionMatch = RegExp(
        r'^([কখগঘABCD])\s*[).:\-]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(line);
      if (optionMatch != null) {
        options.add(optionMatch.group(2)!.trim());
        continue;
      }

      final answerMatch = RegExp(
        r'^(সঠিক উত্তর|সঠিক উত্তরটি|Correct answer)\s*:\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(line);
      if (answerMatch != null) {
        correctAnswer = answerMatch.group(2)!.trim();
      }
    }

    return _GeneratedMcq(
      question: question.trim(),
      options: options,
      correctAnswer: correctAnswer,
    );
  }

  Future<void> _openGeneratedPreview() async {
    final questions = _generatedHighSchoolQuestions();
    if (questions.isEmpty) {
      _showErrorSnackBar('প্রিভিউ করার জন্য আগে প্রশ্ন তৈরি করুন।');
      return;
    }

    final subject = _subjectController.text.trim();
    final examName = subject.isEmpty ? 'প্রশ্নপত্র' : '$subject প্রশ্নপত্র';
    if (!QuestionPaperPreviewPage.supportsWebView) {
      await _openGeneratedPreviewExternally(
        questions,
        examName: examName,
      );
      return;
    }

    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => QuestionPaperPreviewPage(
          schoolName: _instituteController.text,
          examName: examName,
          subject: subject,
          className: '',
          time: _examTimeController.text,
          totalMarks: _totalMarksController.text,
          questions: questions,
          cqInstruction: _directionsController.text,
        ),
      ),
    );
  }

  Future<void> _openGeneratedPreviewExternally(
    List<HighSchoolQuestion> questions, {
    required String examName,
  }) async {
    await HighSchoolExportService.preloadPaperFonts();
    final html = HighSchoolExportService.generateHtml(
      schoolName: _instituteController.text,
      examName: examName,
      subject: _subjectController.text,
      className: '',
      time: _examTimeController.text,
      totalMarks: _totalMarksController.text,
      questions: questions,
      cqInstruction: _directionsController.text,
      desktopMode: true,
    );
    final file = await HighSchoolFileExportService.saveFile(
      content: html,
      fileName: 'exam_paper_preview.html',
    );
    if (!mounted) return;
    await HighSchoolFileExportService.openExportedFile(context, file);
  }

  void _showGeneratedQuestions() {
    _openGeneratedPreview();
  }

  @override
  void dispose() {
    _animationController.dispose();
    _examTimeController.dispose();
    _subjectController.dispose();
    _instituteController.dispose();
    _totalMarksController.dispose();
    _directionsController.dispose();
    _creativeSrojonshilCountController.dispose();
    _shortSangkhiptoCountController.dispose();
    _mcqCountController.dispose();
    super.dispose();
  }
}

class _GeneratedMcq {
  final String question;
  final List<String> options;
  final String correctAnswer;

  const _GeneratedMcq({
    required this.question,
    required this.options,
    required this.correctAnswer,
  });
}
