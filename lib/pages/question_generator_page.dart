import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pi_qbank/widgets/api_key_dialog.dart';
import 'package:pi_qbank/widgets/custom_app_bar.dart';
import 'package:pi_qbank/services/ai_image_fallback_service.dart';
import 'package:pi_qbank/services/question_generator_google_sheet_service.dart';
import 'package:pi_qbank/services/shared_test_share_service.dart';
import 'package:pi_qbank/services/test_share_service.dart';
import 'package:pi_qbank/utils/test_json.dart';
import 'package:pi_qbank/pages/fill_in_the_blanks_test_page.dart';
import 'package:pi_qbank/pages/mcq_test_page.dart';
import 'package:pi_qbank/pages/short_question_page.dart';
import 'package:pi_qbank/pages/short_question_analytics_page.dart';
import 'package:pi_qbank/pages/saved_tests_page.dart';
import 'package:pi_qbank/services/test_result_service.dart';
import 'package:pi_qbank/services/saved_test_helper.dart';
import 'package:pi_qbank/widgets/view_and_edit_questions_dialog.dart';

class QuestionGeneratorPage extends StatefulWidget {
  const QuestionGeneratorPage({super.key, this.embedded = false});

  /// When true the page is hosted inside the combined question hub. Its app
  /// bar and back interception are handled by the parent in that case.
  final bool embedded;

  @override
  State<QuestionGeneratorPage> createState() => _QuestionGeneratorPageState();
}

class _QuestionGeneratorPageState extends State<QuestionGeneratorPage>
    with TickerProviderStateMixin {
  String? _selectedQuestionType;
  String _selectedMode = 'Read';
  int? _numberOfQuestions;
  int? _testTimeInMinutes = 10;
  final List<XFile> _selectedImages = [];
  final List<String> _selectedImageMimeTypes = [];
  String _aiResponse = '';
  bool _isProcessingImage = false;
  bool _isSharing = false;
  String _selectedLanguage = 'বাংলা';
  final TextEditingController _customCommandController =
      TextEditingController();
  final TextEditingController _testTimeController =
      TextEditingController(text: '10');
  bool _showAdvancedSettings = false;
  final List<Map<String, String>> _generatedQuestions = [];
  String _generatedTopic = ''; // New state for the generated topic
  String? _selectedClass; // New state for selected class

  // MCQ state
  List<Map<String, dynamic>> _generatedMcqs = [];
  final Map<int, bool> _answerVisibility = {};

  late ScrollController _scrollController; // Declare ScrollController

  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;

  // One quiet palette for the whole screen: indigo action, soft surfaces,
  // hairline borders and readable secondary text.
  static const Color _brand = Color(0xFF5B4FE9);
  static const Color _brandDeep = Color(0xFF3E32A8);
  static const Color _canvas = Color(0xFFF6F7FB);
  static const Color _line = Color(0xFFE7EAF3);
  static const Color _ink = Color(0xFF0F172A);
  static const Color _muted = Color(0xFF64748B);

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController(); // Initialize ScrollController
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(CurvedAnimation(
        parent: _animationController, curve: Curves.easeOutBack));

    _animationController.forward();
  }

  @override
  void dispose() {
    _animationController.dispose();
    _scrollController.dispose(); // Dispose ScrollController
    _customCommandController.dispose();
    _testTimeController.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    try {
      final ImagePicker picker = ImagePicker();
      final List<XFile> images = await picker.pickMultiImage(
        imageQuality: 80,
        maxWidth: 1200,
        maxHeight: 1200,
      );

      if (images.isNotEmpty) {
        List<XFile> validImages = [];
        List<String> validMimeTypes = [];
        for (XFile image in images) {
          final File file = File(image.path);
          if (await file.exists()) {
            validImages.add(image);
            validMimeTypes.add(image.mimeType ?? 'image/jpeg');
          }
        }
        setState(() {
          _selectedImages.addAll(validImages);
          _selectedImageMimeTypes.addAll(validMimeTypes);
          _aiResponse = '';
          _generatedTopic = ''; // Reset topic
          _generatedQuestions.clear();
          _generatedMcqs.clear();
          _answerVisibility.clear();
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error selecting images: ${e.toString()}'),
          backgroundColor: Colors.red.shade600,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
    }
  }

  Future<void> _takePhoto() async {
    try {
      final ImagePicker picker = ImagePicker();
      final XFile? photo = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 80,
        maxWidth: 1200,
        maxHeight: 1200,
      );

      if (photo != null) {
        final File file = File(photo.path);
        if (await file.exists()) {
          setState(() {
            _selectedImages.add(photo);
            _selectedImageMimeTypes.add(photo.mimeType ?? 'image/jpeg');
            _aiResponse = '';
            _generatedTopic = '';
            _generatedQuestions.clear();
            _generatedMcqs.clear();
            _answerVisibility.clear();
          });
        }
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      String message = 'Camera unavailable.';
      if (e.code == 'camera_access_denied') {
        message =
            'Camera permission denied. Please allow camera access in Settings.';
      } else if (e.message != null && e.message!.contains('startPreview')) {
        message =
            'Camera failed to start. Try closing other apps using the camera and restart.';
      } else {
        message = 'Camera error: ${e.message ?? e.code}';
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: Colors.orange.shade700,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          action: SnackBarAction(
            label: 'Use Gallery',
            textColor: Colors.white,
            onPressed: _pickImage,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error taking photo: ${e.toString()}'),
          backgroundColor: Colors.red.shade600,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
    }
  }

  String _getAIInstructions(String questionType) {
    final int questionsCount = _numberOfQuestions ?? 4;
    final String languageInstruction = _selectedLanguage == 'বাংলা'
        ? 'Generate questions and answers strictly in Bengali (Bangla) language. '
        : 'Generate questions and answers strictly in English language. ';
    final String imageContext =
        _selectedImages.length > 1 ? 'these images' : 'this image';
    final String customCommand = _customCommandController.text.trim();
    final String customInstruction =
        customCommand.isNotEmpty ? '$customCommand. ' : '';

    final String qualityRules = _selectedLanguage == 'বাংলা'
        ? 'গুরুত্বপূর্ণ নির্দেশনা: ছবিটি একটি প্রশ্নপত্র/পাঠ্যবস্তু। ছবির বিন্যাস, পৃষ্ঠা, প্রশ্ন নম্বর, "(ক)/(খ)" অংশ, বা "কতটি বাক্য/শূন্যস্থান" নিয়ে প্রশ্ন করবেন না। '
            'বদলে ছবির আসল বিষয়বস্তু (ব্যাকরণের বাক্য, শব্দ, নিয়ম, গণিতের সমস্যা, তথ্য) পড়ে সেই বিষয়ের নতুন পরীক্ষার প্রশ্ন তৈরি করুন। '
            'প্রতিটি প্রশ্ন নিজেই সম্পূর্ণ হতে হবে—প্রশ্নটি বুঝতে ছবি দেখতে হবে না; প্রয়োজনীয় বাক্য/শব্দ/সমস্যাটি প্রশ্নের ভেতরেই উদ্ধৃত করুন। '
            'খারাপ উদাহরণ (কখনো লিখবেন না): "১ নং প্রশ্নের প্রথম অংশে মোট কতটি বাক্য দেওয়া আছে?", "২ নং প্রশ্নের (ক) অংশে Water শব্দটি কোন parts of speech?", "ডান পাশের পৃষ্ঠায় কোন বিষয়ের প্রশ্ন দেখা যাচ্ছে?"। '
            'ভালো উদাহরণ: "‘Water the plants.’ বাক্যে ‘Water’ শব্দটি কোন parts of speech হিসেবে ব্যবহৃত হয়েছে?"। '
            'বিকল্পগুলো একই ধরনের ও বিশ্বাসযোগ্য হতে হবে এবং কেবল একটি সঠিক উত্তর থাকবে। সঠিক উত্তর যাচাই করুন। '
        : 'CRITICAL QUALITY RULES: The image is a question paper / study material. NEVER ask about the image itself, the page, question numbers, parts like "(a)/(b)", or counts such as "how many sentences/blanks are shown". '
            'Instead, read the actual SUBJECT CONTENT in the image (grammar sentences, words, rules, math problems, facts) and create NEW exam questions that test that knowledge. '
            'Every question must be fully self-contained—understandable without seeing the image; quote the sentence, word, or full problem inside the question. '
            'BAD examples (never write these): "How many sentences are in part 1 of question 1?", "In part (a) of question 2, what part of speech is Water?", "Which subject is shown on the right page?". '
            'GOOD example: "In the sentence \'Water the plants.\', what part of speech is the word \'Water\'?". '
            'All distractors must be plausible and of the same category, with exactly one correct answer. Always verify the correct answer. ';

    String topicInstruction = _selectedLanguage == 'বাংলা'
        ? '$qualityRulesএই $imageContext উপর ভিত্তি করে একটি উপযুক্ত বিষয় বা শিরোনাম তৈরি করুন এবং আপনার প্রতিক্রিয়ার শুরুতে "বিষয়:" দিয়ে শুরু করুন। তারপর, '
        : '${qualityRules}Generate a suitable topic or title based on $imageContext and start your response with "Topic: [Your Topic]". Then, ';

    switch (questionType) {
      case 'Short Question':
        if (_selectedLanguage == 'বাংলা') {
          return '$topicInstruction$languageInstruction$customInstructionএই $imageContext সম্পর্কে $questionsCount টি সংক্ষিপ্ত উত্তর প্রশ্ন তৈরি করুন যার জন্য সংক্ষিপ্ত ব্যাখ্যার প্রয়োজন। প্রতিটি উত্তর ১-৩ শব্দের মধ্যে হওয়া উচিত। প্রতিটি প্রশ্নের উত্তর একটি নতুন লাইনে "উত্তর:" দিয়ে শুরু হবে।';
        }
        return '$topicInstruction$languageInstruction$customInstruction Generate $questionsCount short answer questions about $imageContext that require brief explanations. Each answer should be 1-3 words. Each answer must start on a new line with "Answer:".';
      case 'Broad Question':
        if (_selectedLanguage == 'বাংলা') {
          return '$topicInstruction$languageInstruction$customInstructionএই $imageContext সম্পর্কে $questionsCount টি বিস্তারিত উত্তর প্রশ্ন তৈরি করুন যার জন্য বিস্তারিত ব্যাখ্যার প্রয়োজন। প্রতিটি উত্তর ৫-২০ বাক্যের মধ্যে হওয়া উচিত। প্রতিটি প্রশ্নের উত্তর একটি নতুন লাইনে "উত্তর:" দিয়ে শুরু হবে।';
        }
        return '$topicInstruction$languageInstruction$customInstruction Generate $questionsCount broad answer questions about $imageContext that require detailed explanations. Each answer should be 5-20 sentences. Each answer must start on a new line with "Answer:".';
      case 'Quiz Test':
        if (_selectedLanguage == 'বাংলা') {
          return '$topicInstruction$languageInstruction$customInstructionএই $imageContext সম্পর্কে $questionsCount টি কুইজ প্রশ্ন তৈরি করুন। প্রতিটি প্রশ্নের উত্তর অবশ্যই মাত্র একটি বা দুটি শব্দের মধ্যে হতে হবে। প্রতিটি প্রশ্নের উত্তর একটি নতুন লাইনে "উত্তর:" দিয়ে শুরু হবে।';
        }
        return '$topicInstruction$languageInstruction$customInstruction Generate $questionsCount quiz questions about $imageContext. Each answer MUST be only one or two words long. Each answer must start on a new line with "Answer:".';
      case 'Fill In the Blanks':
        if (_selectedLanguage == 'বাংলা') {
          return '$topicInstruction$languageInstruction$customInstructionএই $imageContext সম্পর্কে $questionsCount টি শূন্যস্থান পূরণ প্রশ্ন তৈরি করুন। প্রতিটি প্রশ্নে _____ থাকবে এবং তার পরের লাইনে "উত্তর:" দিয়ে সঠিক উত্তর লিখুন।';
        }
        return '$topicInstruction$languageInstruction$customInstruction Generate $questionsCount fill-in-the-blank questions about $imageContext. Each question must contain _____ and the next line must start with "Answer:" followed by the correct answer.';
      case 'MCQ':
        if (_selectedLanguage == 'বাংলা') {
          return '''
$qualityRulesআপনি একজন অভিজ্ঞ মাধ্যমিক পরীক্ষার প্রশ্ন প্রণেতা। সংযুক্ত ছবি(গুলি) প্রশ্নপত্রের পৃষ্ঠা; সেখানকার আসল বিষয়বস্তু (ব্যাকরণ, শব্দভাণ্ডার, গণিত ইত্যাদি) পড়ে $questionsCount টি উচ্চমানের MCQ তৈরি করুন।

অতিরিক্ত নিয়ম:
- কোনো প্রশ্নেই "ছবি", "পৃষ্ঠা", "প্রশ্ন নম্বর", "(ক)/(খ) অংশ" বা "কতটি বাক্য/শূন্যস্থান" এর উল্লেখ থাকবে না।
- বাংলা প্রশ্ন লিখুন, কিন্তু ইংরেজি বাক্য/শব্দ মূল ইংরেজি রূপেই উদ্ধৃত করুন (যেমন 'Water the plants.')।
- ৪টি বিকল্প (1-4) একই শ্রেণির ও বিশ্বাসযোগ্য; কেবল একটি সঠিক। হিসাব/ব্যাকরণ যাচাই করুন।

অনুকরণীয় উদাহরণ (কপি করবেন না):
{
  "topic": "ব্যাকরণ ও গণিত",
  "questions": [
    {
      "question": "'Water the plants.' বাক্যে 'Water' শব্দটি কোন parts of speech হিসেবে ব্যবহৃত হয়েছে?",
      "options": {"1": "Noun", "2": "Verb", "3": "Adjective", "4": "Adverb"},
      "correct_answer": "2"
    }
  ]
}

$customInstructionএখন কেবল নিচের JSON-এ $questionsCount টি প্রশ্ন দিন (markdown বা ব্যাখ্যা ছাড়া):
{
  "topic": "বিষয়ের সংক্ষিপ্ত শিরোনাম",
  "questions": [
    {"question": "...", "options": {"1": "...", "2": "...", "3": "...", "4": "..."}, "correct_answer": "1"}
  ]
}
''';
        }
        return '''
${qualityRules}You are an expert exam question setter. The attached image(s) are pages of a question paper; study their actual SUBJECT CONTENT (grammar sentences, vocabulary, rules, math problems, facts) and create $questionsCount high-quality multiple-choice questions.

Additional rules:
- Never mention the image, page, question numbers, parts (a)/(b), or how many sentences/blanks are shown.
- Each question must quote the exact sentence, word, or complete problem so it stands alone.
- Provide 4 plausible options of the same category, with exactly one correct answer. Verify the answer yourself.

Example to imitate (do not copy):
{
  "topic": "Grammar and Mathematics",
  "questions": [
    {
      "question": "In the sentence 'Water the plants.', what part of speech is the word 'Water'?",
      "options": {"1": "Noun", "2": "Verb", "3": "Adjective", "4": "Adverb"},
      "correct_answer": "2"
    }
  ]
}

${customInstruction}Now return ONLY the following JSON with $questionsCount questions (no markdown, no explanation):
{
  "topic": "Short subject title",
  "questions": [
    {"question": "...", "options": {"1": "...", "2": "...", "3": "...", "4": "..."}, "correct_answer": "1"}
  ]
}
''';
      default:
        return '$topicInstruction${languageInstruction}Generate questions about $imageContext.';
    }
  }

  Future<void> _sendImageToGemini() async {
    if (_selectedImages.isEmpty || _selectedQuestionType == null) return;

    setState(() {
      _isProcessingImage = true;
      _aiResponse = 'Processing images...';
      _generatedTopic = ''; // Clear topic on new generation
      _generatedQuestions.clear();
      _generatedMcqs.clear();
      _answerVisibility.clear();
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      final prompt = _getAIInstructions(_selectedQuestionType!);

      const int maxImageSize = 15 * 1024 * 1024;
      final images = <AiImagePart>[];
      for (var i = 0; i < _selectedImages.length; i++) {
        final bytes = await _selectedImages[i].readAsBytes();
        if (bytes.length > maxImageSize) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Image ${i + 1} is too large. Please choose smaller images (max 15MB each).',
              ),
              backgroundColor: Colors.orange.shade600,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          );
          setState(() {
            _isProcessingImage = false;
          });
          return;
        }
        images.add(
          AiImagePart(
            mime: _selectedImageMimeTypes[i],
            data: base64Encode(bytes),
          ),
        );
      }

      final candidates = await AiImageFallbackService.candidates(prefs);
      if (candidates.isEmpty) {
        if (!mounted) return;
        showApiKeyDialog(context);
        setState(() {
          _isProcessingImage = false;
          _aiResponse = 'API Key not set. Please enter your API key.';
        });
        return;
      }

      Object? lastError;
      for (var i = 0; i < candidates.length; i++) {
        final candidate = candidates[i];
        try {
          debugPrint('AI attempt: ${candidate.label}');
          final reply = await AiImageFallbackService.ask(
            candidate: candidate,
            prompt: prompt,
            images: images,
          );

          setState(() {
            _aiResponse = reply;
          });
          if (_selectedQuestionType == 'MCQ') {
            _parseGeneratedMcqs(reply);
          } else {
            _parseGeneratedQuestions();
          }

          if (i > 0 && mounted) {
            await AiImageFallbackService.offerAsDefault(context, candidate);
          }

          _scrollController.animateTo(
            0.0,
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeInOut,
          );
          return;
        } catch (error) {
          lastError = error;
          debugPrint('AI attempt failed: ${candidate.label}: $error');
        }
      }

      throw lastError ??
          Exception('No available AI provider could generate questions.');
    } catch (e, stackTrace) {
      debugPrint('API Error Detail: $e');
      debugPrint('Stack Trace: $stackTrace');
      setState(() {
        _aiResponse = 'Error: ${e.toString()}';
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().replaceAll('Exception: ', ''),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          backgroundColor: Colors.red.shade600,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isProcessingImage = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    bool showInputForm =
        (_generatedQuestions.isEmpty && _generatedMcqs.isEmpty) ||
            _isProcessingImage ||
            _aiResponse.contains('Error');

    return PopScope(
      canPop: widget.embedded || showInputForm,
      onPopInvokedWithResult: widget.embedded
          ? (_, __) {}
          : (didPop, result) {
              if (didPop) return;
              setState(() {
                _generatedQuestions.clear();
                _generatedMcqs.clear();
                _aiResponse = '';
                _generatedTopic = '';
                _answerVisibility.clear();
              });
            },
      child: Scaffold(
        backgroundColor: _canvas,
        appBar: widget.embedded
            ? null
            : const CustomAppBar(
                title: 'Question Generator & Test',
                centerTitle: true,
              ),
        body: AnimatedBuilder(
          animation: _animationController,
          builder: (context, child) {
            return FadeTransition(
              opacity: _fadeAnimation,
              child: SlideTransition(
                position: _slideAnimation,
                child: SingleChildScrollView(
                  controller: _scrollController, // Assign ScrollController
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (showInputForm) ...[
                        _buildUtilityActions(),
                        const SizedBox(height: 12),

                        // Configuration Section
                        _buildConfigurationSection(),
                        const SizedBox(height: 12),

                        // Image Section
                        _buildImageSection(),
                        const SizedBox(height: 12),

                        // Question Settings Section
                        _buildQuestionSettingsSection(),
                        const SizedBox(height: 14),

                        // Action Buttons Section
                        _buildActionButtonsSection(),
                      ],

                      // AI Response Display
                      if (!showInputForm) ...[
                        _buildModeSelector(),
                        const SizedBox(height: 12),
                        if (_selectedQuestionType == 'MCQ')
                          _selectedMode == 'Read'
                              ? _buildMCQResponseSection()
                              : _buildTestReadySection()
                        else if (_selectedMode == 'Read')
                          _buildAIResponseSection()
                        else
                          _buildTestReadySection(),
                        const SizedBox(height: 12),
                        _buildResultActionButtons(),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _softCard({
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(16),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
        boxShadow: [
          BoxShadow(
            color: const Color(0x0A0F172A),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _sectionHeader(
    IconData icon,
    String title, {
    String? subtitle,
  }) {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: _brand.withOpacity(0.08),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, color: _brand, size: 17),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: _muted),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _quickAction({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      height: 42,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 17),
        label: Text(
          label,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          backgroundColor: color.withOpacity(0.05),
          side: BorderSide(color: color.withOpacity(0.25)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
      ),
    );
  }

  Widget _buildUtilityActions() {
    // Inside the hub these live in the app bar, available on every tab.
    if (widget.embedded) return const SizedBox.shrink();

    return Row(
      children: [
        Expanded(
          child: _quickAction(
            icon: Icons.analytics_outlined,
            label: 'Analytics',
            color: Colors.deepOrange.shade700,
            onPressed: () async {
              final results = await TestResultService.loadTestResults();
              if (!mounted) return;
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ShortQuestionAnalyticsPage(
                    testResults: results,
                  ),
                ),
              );
            },
          ),
        ),
        if (!widget.embedded) ...[
          const SizedBox(width: 10),
          Expanded(
            child: _quickAction(
              icon: Icons.save_alt_outlined,
              label: 'Saved Tests',
              color: Colors.teal.shade700,
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SavedTestsPage()),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildConfigurationSection() {
    return _softCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(Icons.tune_rounded, 'Question Configuration'),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _buildStylishDropdown(
                  label: 'Question Type',
                  icon: Icons.assignment_outlined,
                  value: _selectedQuestionType,
                  items: const [
                    'Short Question',
                    'Quiz Test',
                    'Broad Question',
                    'MCQ',
                    'Fill In the Blanks',
                  ],
                  onChanged: (String? newValue) {
                    setState(() => _selectedQuestionType = newValue);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildStylishDropdown(
                  label: 'Select Language',
                  icon: Icons.language_outlined,
                  value: _selectedLanguage,
                  items: const ['English', 'বাংলা'],
                  onChanged: (String? newValue) {
                    if (newValue != null) {
                      setState(() => _selectedLanguage = newValue);
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildModeSelector(),
        ],
      ),
    );
  }

  Widget _buildModeSelector() {
    Widget modeChip({
      required IconData icon,
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) {
      return SizedBox(
        height: 32,
        child: ChoiceChip(
          avatar: Icon(
            icon,
            size: 15,
            color: selected ? _brand : _muted,
          ),
          label: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? _brand : _muted,
            ),
          ),
          selected: selected,
          onSelected: (_) => onTap(),
          selectedColor: Colors.white,
          backgroundColor: Colors.transparent,
          side: BorderSide(
            color: selected ? _brand.withOpacity(0.35) : Colors.transparent,
          ),
          showCheckmark: false,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F3FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE9E2FF)),
      ),
      child: Row(
        children: [
          const Text(
            'After generation',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: _brandDeep,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: modeChip(
              icon: Icons.menu_book_outlined,
              label: 'Read',
              selected: _selectedMode == 'Read',
              onTap: () => setState(() => _selectedMode = 'Read'),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: modeChip(
              icon: Icons.play_arrow_outlined,
              label: 'Take Test',
              selected: _selectedMode == 'Take Test',
              onTap: () => setState(() => _selectedMode = 'Take Test'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStylishDropdown({
    required String label,
    required IconData icon,
    required String? value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line),
        color: const Color(0xFFFAFBFF),
      ),
      child: DropdownButtonFormField<String>(
        isDense: true,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontSize: 12, color: _muted),
          prefixIcon: Icon(icon, color: _brand, size: 18),
          border: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        value: value,
        items: items
            .map(
              (item) => DropdownMenuItem<String>(
                value: item,
                child: Text(item, style: const TextStyle(fontSize: 13.5)),
              ),
            )
            .toList(),
        onChanged: onChanged,
        dropdownColor: Colors.white,
        borderRadius: BorderRadius.circular(14),
        icon: const Icon(
          Icons.keyboard_arrow_down_rounded,
          color: _brand,
          size: 18,
        ),
      ),
    );
  }

  Widget _buildImageSection() {
    return _softCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            Icons.image_outlined,
            'Upload Images',
            subtitle: 'Add a photo or take one',
          ),
          const SizedBox(height: 10),
          _buildImagePickerCard(),
          if (_selectedImages.isNotEmpty) ...[
            const SizedBox(height: 10),
            if (_isProcessingImage)
              _buildProcessingIndicator()
            else if (_aiResponse.isNotEmpty)
              _buildStatusIndicator(),
          ],
        ],
      ),
    );
  }

  Widget _buildProcessingIndicator() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.blue.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.blue.shade100),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              valueColor: AlwaysStoppedAnimation<Color>(Colors.blue.shade600),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Processing Image...',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1E40AF),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  'AI is analyzing your image to generate questions',
                  style: TextStyle(fontSize: 11, color: Colors.blue.shade700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusIndicator() {
    final bool isError = _aiResponse.contains('Error');
    final Color statusColor = isError ? Colors.red : Colors.green;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: statusColor.withOpacity(0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: statusColor.withOpacity(0.35)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.check_circle_outline,
            color: statusColor.withOpacity(0.75),
            size: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isError ? 'Generation Failed' : 'Successfully Generated',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: statusColor.withOpacity(0.85),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  isError
                      ? 'Please try again with a different image'
                      : 'Questions are ready! Expand each question to reveal its answer.',
                  style: TextStyle(
                    fontSize: 11,
                    color: statusColor.withOpacity(0.65),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuestionSettingsSection() {
    return _softCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(Icons.tune_rounded, 'Question Settings'),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildStylishTextField(
                  label: 'Number of Questions',
                  icon: Icons.quiz_outlined,
                  keyboardType: TextInputType.number,
                  onChanged: (value) {
                    setState(() {
                      _numberOfQuestions = int.tryParse(value);
                    });
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildStylishTextField(
                  label: 'Test Time',
                  icon: Icons.timer_outlined,
                  keyboardType: TextInputType.number,
                  controller: _testTimeController,
                  onChanged: (value) {
                    setState(() {
                      _testTimeInMinutes = int.tryParse(value);
                    });
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 2),
              collapsedBackgroundColor: Colors.transparent,
              backgroundColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              title: const Text(
                'Advanced settings',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: _muted,
                ),
              ),
              leading: Icon(Icons.tune_rounded, size: 18, color: _brand),
              trailing: Icon(
                _showAdvancedSettings
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: _brand,
              ),
              onExpansionChanged: (expanded) {
                setState(() => _showAdvancedSettings = expanded);
              },
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 0, 2, 4),
                  child: _buildStylishTextField(
                    label: 'Custom AI Instruction',
                    icon: Icons.text_snippet_outlined,
                    keyboardType: TextInputType.text,
                    controller: _customCommandController,
                    maxLines: 3,
                    onChanged: (_) {},
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStylishTextField({
    required String label,
    required IconData icon,
    required TextInputType keyboardType,
    required ValueChanged<String> onChanged,
    TextEditingController? controller,
    int? maxLines,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line),
        color: const Color(0xFFFAFBFF),
      ),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontSize: 12, color: _muted),
          prefixIcon: Icon(icon, color: _brand, size: 18),
          border: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        keyboardType: keyboardType,
        onChanged: onChanged,
      ),
    );
  }

  Widget _buildActionButtonsSection() {
    final ready = _selectedImages.isNotEmpty &&
        _selectedQuestionType != null &&
        _numberOfQuestions != null &&
        _numberOfQuestions! > 0 &&
        !_isProcessingImage;

    return SizedBox(
      width: double.infinity,
      height: 46,
      child: ElevatedButton.icon(
        onPressed: ready ? _sendImageToGemini : null,
        icon: _isProcessingImage
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            : const Icon(Icons.auto_awesome_rounded, size: 18),
        label: Text(
          _isProcessingImage ? 'Generating...' : 'Generate Questions',
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: _brand,
          foregroundColor: Colors.white,
          disabledBackgroundColor: const Color(0xFFE2E8F0),
          disabledForegroundColor: Colors.grey.shade500,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
  }

  Widget _buildTestReadySection() {
    final int questionCount = _numberOfQuestions ??
        (_selectedQuestionType == 'MCQ'
            ? _generatedMcqs.length
            : _generatedQuestions.length);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFECFDF5), Color(0xFFF0FDFA)],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFA7F3D0)),
      ),
      child: Column(
        children: [
          const Icon(Icons.play_circle_outline,
              size: 36, color: Color(0xFF047857)),
          const SizedBox(height: 8),
          const Text(
            'Your test is ready',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: Color(0xFF065F46),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '$questionCount questions are prepared. Your answers will stay hidden while you take the test.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF047857),
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultActionButtons() {
    return Column(
      children: [
        if (_selectedMode == 'Read') ...[
          _buildResultActionButton(
            label: 'Take Test Instead',
            icon: Icons.play_arrow,
            colors: const [Colors.green, Colors.green],
            onPressed: () => setState(() => _selectedMode = 'Take Test'),
          ),
          const SizedBox(height: 8),
        ],
        _buildResultActionButton(
          label: 'View & Edit Questions',
          icon: Icons.edit_note,
          colors: const [Color(0xFF7C3AED), Color(0xFF6D28D9)],
          onPressed: _viewAndEditQuestions,
        ),
        const SizedBox(height: 8),
        _buildResultActionButton(
          label: 'Save Test for Later',
          icon: Icons.save,
          colors: const [Color(0xFFEA580C), Color(0xFFC2410C)],
          onPressed: _saveTest,
        ),
        const SizedBox(height: 8),
        _buildResultActionButton(
          label: 'Start Test',
          icon: Icons.play_arrow,
          colors: const [Color(0xFF2563EB), Color(0xFF1D4ED8)],
          onPressed: _startTest,
        ),
        const SizedBox(height: 8),
        _buildResultActionButton(
          label: 'Share Test',
          icon: Icons.ios_share,
          colors: const [Color(0xFF0D9488), Color(0xFF0F766E)],
          onPressed: _isSharing ? null : () => _shareTest(),
        ),
        const SizedBox(height: 8),
        _buildResultActionButton(
          label: 'Upload to Server',
          icon: Icons.cloud_upload,
          colors: const [Color(0xFF4F46E5), Color(0xFF4338CA)],
          onPressed: _uploadTestToServer,
        ),
      ],
    );
  }

  Widget _buildResultActionButton({
    required String label,
    required IconData icon,
    required List<Color> colors,
    required VoidCallback? onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 44,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 17),
        label: Text(
          label,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: colors.first,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }

  void _startTest() {
    if (_selectedQuestionType == null ||
        _numberOfQuestions == null ||
        _numberOfQuestions! <= 0 ||
        _testTimeInMinutes == null ||
        _testTimeInMinutes! <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              const Text('Please enter a valid question count and test time.'),
          backgroundColor: Colors.orange.shade600,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
      return;
    }

    final Widget testPage;
    switch (_selectedQuestionType) {
      case 'MCQ':
        testPage = MCQTestPage(
          numberOfQuestions: _generatedMcqs.isNotEmpty
              ? _generatedMcqs.length
              : _numberOfQuestions!,
          testTimeInMinutes: _testTimeInMinutes!,
          selectedImages: _selectedImages,
          aiResponse: _aiResponse,
          language: _selectedLanguage == 'বাংলা' ? 'Bangla' : 'English',
          showAllQuestions: true,
          liveExamOptions: true,
          isFromCloud: false,
          aiTopic: _generatedTopic,
        );
        break;
      case 'Fill In the Blanks':
        testPage = FillInTheBlanksTestPage(
          numberOfQuestions: _numberOfQuestions!,
          testTimeInMinutes: _testTimeInMinutes!,
          aiResponse: _aiResponse,
          language: _selectedLanguage,
          selectedImages: _selectedImages,
        );
        break;
      case 'Quiz Test':
      case 'Short Question':
      case 'Broad Question':
      default:
        testPage = ShortQuestionPage(
          numberOfQuestions: _numberOfQuestions!,
          testTimeInMinutes: _testTimeInMinutes!,
          selectedImages: _selectedImages,
          aiResponse: _aiResponse,
          language: _selectedLanguage,
          testType: _selectedQuestionType!,
          isFromCloud: false,
        );
    }

    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => testPage),
    );
  }

  Future<void> _shareTest() async {
    final isMcq = _selectedQuestionType == 'MCQ';
    final questions = isMcq ? _generatedMcqs : _generatedQuestions;
    if (questions.isEmpty) {
      SharedTestShareService.showError(
          context, 'শেয়ার করার জন্য প্রশ্ন তৈরি করুন।');
      return;
    }

    final type = isMcq ? TestType.mcq : TestType.short;
    try {
      final raw = jsonEncode({
        'topic':
            _generatedTopic.isNotEmpty ? _generatedTopic : 'Generated Test',
        'questions': questions,
      });
      final test = parseTest(raw, type);

      setState(() => _isSharing = true);
      final code = await SharedTestShareService.publish(
        test: test,
        language: _selectedLanguage,
        duration: _testTimeInMinutes ?? 10,
      );
      if (!mounted) return;
      await SharedTestShareService.showCodeDialog(context, code);
    } on TestShareException catch (error) {
      if (!mounted) return;
      SharedTestShareService.showError(context, error.message);
    } on TestFormatException catch (error) {
      if (!mounted) return;
      SharedTestShareService.showError(context, error.message);
    } catch (error) {
      if (!mounted) return;
      SharedTestShareService.showError(
        context,
        'টেস্ট শেয়ার করা যায়নি: $error',
      );
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  Future<void> _saveTest() async {
    if (_selectedQuestionType == null ||
        _numberOfQuestions == null ||
        _numberOfQuestions! <= 0 ||
        _testTimeInMinutes == null ||
        _testTimeInMinutes! <= 0 ||
        _aiResponse.isEmpty ||
        _aiResponse.contains('Error')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
              'Cannot save test. Generate questions and enter a valid test time first.'),
          backgroundColor: Colors.red.shade600,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
      return;
    }

    final savedType = _selectedQuestionType == 'MCQ'
        ? TestType.mcq.savedTestType
        : _selectedQuestionType == 'Fill In the Blanks'
            ? 'Fill In the Blanks'
            : TestType.short.savedTestType;

    await SavedTestHelper.save(
      testType: savedType,
      numberOfQuestions: _numberOfQuestions!,
      testTimeInMinutes: _testTimeInMinutes!,
      imagePaths: _selectedImages.map((image) => image.path).toList(),
      aiResponse: _aiResponse,
      language: _selectedLanguage,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Test saved successfully!'),
        backgroundColor: Colors.green.shade600,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  List<String> _splitQuestionsForEditing(String response) {
    final trimmed = response.trim();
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

    if (starts.isNotEmpty) {
      final blocks = <String>[];
      for (var i = 0; i < starts.length; i++) {
        final start = starts[i].start;
        final end =
            i + 1 < starts.length ? starts[i + 1].start : trimmed.length;
        final block = trimmed.substring(start, end).trim();
        if (block.isNotEmpty) blocks.add(block);
      }
      return blocks;
    }

    return trimmed
        .split(RegExp(r'\n\s*\n+'))
        .map((block) => block.trim())
        .where((block) => block.isNotEmpty)
        .toList();
  }

  Future<void> _viewAndEditQuestions() async {
    if (_aiResponse.isEmpty) return;

    final List<Map<String, dynamic>> parsedQuestions = [];
    try {
      final cleanedResponse =
          _aiResponse.replaceAll('```json', '').replaceAll('```', '').trim();
      final jsonResponse = json.decode(cleanedResponse);
      if (jsonResponse['questions'] == null) {
        throw const FormatException('Not a valid MCQ JSON format.');
      }
      for (final question in jsonResponse['questions']) {
        final questionText = question['question'] ?? 'No question text';
        final rawOptions = question['options'];
        final options = rawOptions is Map
            ? Map<String, dynamic>.from(rawOptions)
            : <String, dynamic>{};
        final correctAnswer = question['correct_answer'] ?? 'N/A';
        var fullQuestion = questionText.toString();
        options.forEach((key, value) {
          fullQuestion += '\n$key: $value';
        });
        parsedQuestions.add({
          'question': fullQuestion,
          'answer': correctAnswer.toString(),
        });
      }
    } catch (_) {
      final questionBlocks = _splitQuestionsForEditing(_aiResponse);
      for (final block in questionBlocks) {
        if (block.trim().isEmpty) continue;
        final questionLines = <String>[];
        var answer = '';
        var answerFound = false;
        for (var line in block.trim().split('\n')) {
          line = line.trim();
          if (RegExp(r'^(answer:|উত্তর:|উঃ)', caseSensitive: false)
              .hasMatch(line)) {
            answer = line
                .replaceFirst(
                    RegExp(r'^(answer:|উত্তর:|উঃ)', caseSensitive: false), '')
                .trim();
            answerFound = true;
          } else if (!answerFound) {
            questionLines.add(line);
          } else {
            answer += '\n$line';
          }
        }
        var question = questionLines.join(' ').trim();
        question = question
            .replaceFirst(RegExp(r'^(?:[0-9]+|[০-৯]+)[.)]\s*'), '')
            .trim();
        if (question.isNotEmpty) {
          parsedQuestions.add({
            'question': _stripMarkdown(question),
            'answer': _stripMarkdown(answer),
          });
        }
      }
    }

    if (!mounted || parsedQuestions.isEmpty) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ViewAndEditQuestionsDialog(
          initialQuestions: parsedQuestions,
          selectedLanguage: _selectedLanguage,
          selectedTestType: _selectedQuestionType ?? '',
          onSave: (updatedQuestions) {
            if (_selectedQuestionType == 'MCQ') {
              final questions = updatedQuestions.map((question) {
                final lines = question['question']!.split('\n');
                final options = <String, String>{};
                for (var i = 1; i < lines.length; i++) {
                  final optionParts = lines[i].split(': ');
                  if (optionParts.length == 2) {
                    options[optionParts[0]] = optionParts[1];
                  }
                }
                return {
                  'question': lines.first,
                  'options': options,
                  'correct_answer': question['answer'],
                };
              }).toList();
              setState(() {
                _aiResponse =
                    '```json\n${json.encode({'questions': questions})}\n```';
                _numberOfQuestions = updatedQuestions.length;
                _parseGeneratedMcqs(_aiResponse);
              });
            } else {
              final response = StringBuffer();
              for (var i = 0; i < updatedQuestions.length; i++) {
                response
                    .writeln('${i + 1}. ${updatedQuestions[i]['question']}');
                response.writeln('Answer: ${updatedQuestions[i]['answer']}');
                response.writeln();
              }
              setState(() {
                _aiResponse = response.toString();
                _numberOfQuestions = updatedQuestions.length;
                _parseGeneratedQuestions();
              });
            }
          },
        ),
      ),
    );
  }

  Widget _imagePickerAction(
    IconData icon,
    String label,
    VoidCallback onPressed,
  ) {
    return SizedBox(
      height: 38,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: _brand,
          side: BorderSide(color: _brand.withOpacity(0.22)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
      ),
    );
  }

  Widget _buildImagePickerCard() {
    final decoration = BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: _line),
      color: const Color(0xFFFAFBFF),
    );

    if (_selectedImages.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: decoration,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: _brand.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.image_outlined,
                    color: _brand,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Add photos',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Choose from gallery or take a new photo',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: _muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _imagePickerAction(
                    Icons.photo_library_outlined,
                    'Gallery',
                    _pickImage,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _imagePickerAction(
                    Icons.camera_alt_outlined,
                    'Camera',
                    _takePhoto,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      decoration: decoration,
      child: Column(
        children: [
          SizedBox(
            height: 96,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _selectedImages.length,
              itemBuilder: (context, index) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(11),
                        child: Image.file(
                          File(_selectedImages[index].path),
                          height: 88,
                          width: 88,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: 3,
                        right: 3,
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _selectedImages.removeAt(index);
                              _selectedImageMimeTypes.removeAt(index);
                              _aiResponse = '';
                              _generatedMcqs.clear();
                              _generatedQuestions.clear();
                              _answerVisibility.clear();
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.92),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close_rounded,
                              size: 15,
                              color: Color(0xFF334155),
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
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _imagePickerAction(
                  Icons.add_photo_alternate_outlined,
                  'Add More',
                  _pickImage,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _imagePickerAction(
                  Icons.camera_alt_outlined,
                  'Camera',
                  _takePhoto,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _parseGeneratedMcqs(String response) {
    try {
      String cleanedResponse =
          response.replaceAll('```json\n', '').replaceAll('```', '').trim();
      final decoded = json.decode(cleanedResponse);
      if (decoded is! Map) {
        throw const FormatException('MCQ response is not a JSON object.');
      }
      final decodedResponse = Map<String, dynamic>.from(decoded);
      _generatedTopic =
          decodedResponse['topic']?.toString() ?? 'Generated MCQs';
      final rawQuestions = decodedResponse['questions'];
      _generatedMcqs = rawQuestions is List
          ? rawQuestions
              .whereType<Map>()
              .map((question) => Map<String, dynamic>.from(question))
              .toList()
          : <Map<String, dynamic>>[];
      _answerVisibility.clear();
      for (int i = 0; i < _generatedMcqs.length; i++) {
        _answerVisibility[i] = false;
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _aiResponse = 'Error parsing MCQs: ${e.toString()}';
        _generatedMcqs = [];
      });
    }
  }

  void _toggleAnswerVisibility(int index) {
    setState(() {
      _answerVisibility[index] = !(_answerVisibility[index] ?? false);
    });
  }

  void _parseGeneratedQuestions() {
    _generatedQuestions.clear();
    _generatedTopic = ''; // Clear topic before parsing
    List<String> lines = _aiResponse.split('\n');
    String currentQuestion = '';
    String currentAnswer = '';
    bool inQuestion =
        false; // True if we are currently accumulating question text
    bool inAnswer = false; // True if we are currently accumulating answer text
    int startIndex = 0;

    // Topic extraction logic remains the same
    for (int i = 0; i < lines.length; i++) {
      String line = lines[i].trim();
      if (line.toLowerCase().startsWith('topic:') ||
          line.toLowerCase().startsWith('বিষয়:')) {
        _generatedTopic = line.substring(line.indexOf(':') + 1).trim();
        startIndex = i + 1;
        break;
      }
      if (RegExp(r'^\d+\.|^[\u09E6-\u09EF]+\.').hasMatch(line)) {
        startIndex = i;
        break;
      }
    }

    for (int i = startIndex; i < lines.length; i++) {
      String line = _normalizeString(lines[i]); // Apply normalization
      if (line.isEmpty) continue;

      // Check for question start
      final questionMatch = RegExp(
              r'^(?:(?:\d+|[\u09E6-\u09EF]+)\. ?|প্রশ্ন(?:ঃ)? ?\d*[:]? ?|Question: ?\d*[:]? ?)',
              caseSensitive: false)
          .firstMatch(line);
      final answerMatch =
          RegExp(r'^(?:উত্তর:|answer:|উঃ) ?', caseSensitive: false)
              .firstMatch(line);

      if (questionMatch != null) {
        // Found a new question
        if (currentQuestion.isNotEmpty) {
          _generatedQuestions.add({
            'question': _stripMarkdown(currentQuestion.trim()),
            'answer': _stripMarkdown(currentAnswer.trim()),
          });
        }
        currentQuestion = line.substring(questionMatch.end).trim();
        currentAnswer = '';
        inQuestion = true;
        inAnswer = false;
      } else if (answerMatch != null) {
        // Found an answer start
        currentAnswer = line.substring(answerMatch.end).trim();
        inAnswer = true;
        inQuestion =
            false; // Should not be in question accumulation if answer starts
      } else {
        // Continue accumulating based on current state
        if (inAnswer) {
          currentAnswer = '$currentAnswer $line';
        } else if (inQuestion) {
          currentQuestion = '$currentQuestion $line';
        }
        // If neither inQuestion nor inAnswer, and not a start, ignore or consider as part of previous line if applicable.
        // For now, if not in a recognized section, it's ignored.
      }
    }

    // Add the last question if exists
    if (currentQuestion.isNotEmpty) {
      _generatedQuestions.add({
        'question': _stripMarkdown(currentQuestion.trim()),
        'answer': _stripMarkdown(currentAnswer.trim()),
      });
    }
  }

  String _normalizeString(String text) {
    // Replace various whitespace characters with a standard space
    String normalized = text.replaceAll(RegExp(r'\s+'), ' ');
    // Remove zero-width spaces and other common invisible characters
    normalized = normalized.replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '');
    return normalized.trim();
  }

  String _stripMarkdown(String text) {
    // Remove bold (**text**) and italics (*text*)
    String strippedText =
        text.replaceAll(RegExp(r'\*\*([^\*]+)\*\*'), r'\1'); // bold
    strippedText =
        strippedText.replaceAll(RegExp(r'\*([^\*]+)\*'), r'\1'); // italics
    // Remove any remaining single asterisks that might be part of the text but not markdown
    strippedText = strippedText.replaceAll(RegExp(r'\*'), '');
    // Remove leading/trailing spaces
    return strippedText.trim();
  }

  String _convertToBengaliNumber(int number) {
    const english = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];
    const bengali = ['০', '১', '২', '৩', '৪', '৫', '৬', '৭', '৮', '৯'];
    String strNum = number.toString();
    for (int i = 0; i < english.length; i++) {
      strNum = strNum.replaceAll(english[i], bengali[i]);
    }
    return strNum;
  }

  Widget _buildAIResponseSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          // This container holds the "Generated Questions" title
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.08),
                blurRadius: 20,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.lightbulb_outline,
                  color: Colors.blue.shade600,
                  size: 24,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  _generatedTopic.isNotEmpty
                      ? _generatedTopic
                      : 'Generated Questions',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.grey.shade800,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(
            height: 20), // Space between title container and questions list
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _generatedQuestions.length,
          itemBuilder: (context, index) {
            final question = _generatedQuestions[index];
            return Container(
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white,
                    Colors.grey.shade50,
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 15,
                    offset: const Offset(0, 5),
                  ),
                ],
                border: Border.all(
                  color: Colors.grey.withOpacity(0.1),
                  width: 2,
                ),
              ),
              child: Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  leading: Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.blue.shade400, Colors.blue.shade600],
                      ),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.blue.withOpacity(0.3),
                          blurRadius: 8,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Center(
                      child: Text(
                        _selectedLanguage == 'বাংলা'
                            ? _convertToBengaliNumber(index + 1)
                            : '${index + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ),
                  ),
                  title: const SizedBox.shrink(),
                  subtitle: Text(
                    question['question'] ?? '',
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.black,
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                      height: 1.3,
                    ),
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.green.shade50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.green.shade200),
                        ),
                        child: Row(
                          // Changed from Column to Row
                          crossAxisAlignment: CrossAxisAlignment
                              .start, // Align content at the top
                          children: [
                            Text(
                              _selectedLanguage == 'বাংলা'
                                  ? 'উত্তর:'
                                  : 'Answer:',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Colors.green.shade700,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                question['answer'] ?? '',
                                style: TextStyle(
                                  fontSize: 16,
                                  color: Colors.green.shade800,
                                  fontWeight: FontWeight.w500,
                                ),
                                maxLines:
                                    _selectedQuestionType == 'Short Question'
                                        ? 1
                                        : null,
                                overflow:
                                    _selectedQuestionType == 'Short Question'
                                        ? TextOverflow.ellipsis
                                        : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  /// Resolve the option key that holds the correct answer.
  ///
  /// AI output is inconsistent: it may store "B", "খ", the option text, or a
  /// digit. The Read view needs one key it can compare with every option tile.
  String _correctMcqOptionKey(Map<String, dynamic> mcq) {
    final rawOptions = mcq['options'];
    if (rawOptions is! Map || rawOptions.isEmpty) return '';

    final entries = rawOptions.entries.toList();
    final raw = (mcq['correct_answer'] ?? '').toString().trim();
    if (raw.isEmpty) return '';

    for (final entry in entries) {
      if (entry.key.toString().trim() == raw) return entry.key.toString();
    }

    const banglaLabels = ['ক', 'খ', 'গ', 'ঘ', 'ঙ'];
    final upper = raw.toUpperCase();
    for (var i = 0; i < entries.length; i++) {
      final english = String.fromCharCode(65 + i);
      final bangla = i < banglaLabels.length ? banglaLabels[i] : '${i + 1}';
      if (upper == english ||
          raw == bangla ||
          upper.startsWith('$english)') ||
          upper.startsWith('$english.') ||
          raw.startsWith('$bangla)') ||
          raw.startsWith('$bangla.')) {
        return entries[i].key.toString();
      }
    }

    for (final entry in entries) {
      if (entry.value.toString().trim() == raw) return entry.key.toString();
    }

    var digits = raw;
    const bengaliDigits = ['০', '১', '২', '৩', '৪', '৫', '৬', '৭', '৮', '৯'];
    for (var i = 0; i < bengaliDigits.length; i++) {
      digits = digits.replaceAll(bengaliDigits[i], i.toString());
    }
    final number = int.tryParse(digits);
    if (number != null && number >= 1 && number <= entries.length) {
      return entries[number - 1].key.toString();
    }

    return '';
  }

  Widget _buildMCQResponseSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.05),
                blurRadius: 15,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Center(
            child: Text(
              _generatedTopic.isNotEmpty ? _generatedTopic : 'Generated MCQs',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1F2937),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _generatedMcqs.length,
          itemBuilder: (context, index) {
            final mcq = _generatedMcqs[index];
            final questionText =
                mcq['question']?.toString() ?? 'No question text provided';
            final rawOptions = mcq['options'];
            final options = rawOptions is Map
                ? Map<String, dynamic>.from(rawOptions)
                : <String, dynamic>{};
            final correctKey = _correctMcqOptionKey(mcq);
            final isAnswerVisible = _answerVisibility[index] ?? false;

            return Container(
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white,
                    Colors.grey.shade50,
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 15,
                    offset: const Offset(0, 5),
                  ),
                ],
                border: Border.all(
                  color: Colors.teal.withOpacity(0.3),
                  width: 2,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.teal.shade50.withOpacity(0.5),
                          Colors.cyan.shade50.withOpacity(0.5),
                        ],
                      ),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(18),
                        topRight: Radius.circular(18),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.teal.shade600,
                                Colors.cyan.shade600,
                              ],
                            ),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.teal.withOpacity(0.3),
                                blurRadius: 8,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Center(
                            child: Text(
                              _selectedLanguage == 'বাংলা'
                                  ? _convertToBengaliNumber(index + 1)
                                  : '${index + 1}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            questionText,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1F2937),
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: options.entries.map((option) {
                        final isCorrect = isAnswerVisible &&
                            option.key.toString() == correctKey;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            decoration: isCorrect
                                ? BoxDecoration(
                                    color: const Color(0xFFECFDF5),
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(
                                      color: const Color(0xFFA7F3D0),
                                    ),
                                  )
                                : null,
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 18,
                                  child: isCorrect
                                      ? const Icon(
                                          Icons.check_circle_rounded,
                                          size: 16,
                                          color: Color(0xFF059669),
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${option.key}. ${option.value ?? ''}',
                                    style: TextStyle(
                                      fontSize: 15,
                                      color: isCorrect
                                          ? const Color(0xFF047857)
                                          : Colors.grey.shade800,
                                      fontWeight: isCorrect
                                          ? FontWeight.w700
                                          : FontWeight.normal,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16.0, vertical: 8.0),
                    child: ElevatedButton.icon(
                      onPressed: () => _toggleAnswerVisibility(index),
                      icon: Icon(
                        isAnswerVisible
                            ? Icons.visibility_off
                            : Icons.visibility,
                        color: Colors.white,
                      ),
                      label: Text(
                        isAnswerVisible ? 'Hide Answer' : 'Show Answer',
                        style: const TextStyle(color: Colors.white),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue.shade600,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  Future<void> _uploadTestToServer() async {
    if (_generatedQuestions.isEmpty && _generatedMcqs.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('No questions generated to upload.'),
          backgroundColor: Colors.red.shade600,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
      return;
    }
    await _showUploadDialog();
  }

  Future<void> _showUploadDialog() async {
    String? tempSelectedClass = _selectedClass;
    String?
        tempSelectedSubject; // New state for subject selection within the dialog
    final TextEditingController chapterController = TextEditingController();

    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              elevation: 0,
              backgroundColor: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.1),
                      blurRadius: 20,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Upload Questions to Server',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey.shade800,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    // Class Dropdown
                    _buildPickerButton(
                      label: 'Select Class',
                      icon: Icons.school_outlined,
                      value: tempSelectedClass,
                      onTap: () {
                        _showSelectionDialog(
                          context: context,
                          title: 'Select Class',
                          items: List.generate(12, (i) => 'Class ${i + 1}'),
                          selectedItem: tempSelectedClass,
                          onItemSelected: (value) {
                            setState(() {
                              tempSelectedClass = value;
                            });
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    // Subject Dropdown
                    _buildPickerButton(
                      label: 'Select Subject',
                      icon: Icons.menu_book_outlined,
                      value: tempSelectedSubject,
                      onTap: () {
                        _showSelectionDialog(
                          context: context,
                          title: 'Select Subject',
                          items: [
                            'Physics',
                            'Chemistry',
                            'Math',
                            'Biology',
                            'English',
                            'Bangla'
                          ],
                          selectedItem: tempSelectedSubject,
                          onItemSelected: (value) {
                            setState(() {
                              tempSelectedSubject = value;
                            });
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    // Chapter Text Field
                    _buildStylishTextField(
                      label: 'Chapter Name',
                      icon: Icons.bookmark_outline,
                      keyboardType: TextInputType.text,
                      onChanged: (value) {
                        chapterController.text = value;
                      },
                    ),
                    const SizedBox(height: 32),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                          },
                          child: Text(
                            'Cancel',
                            style: TextStyle(color: Colors.grey.shade600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () {
                            final String subject = tempSelectedSubject ?? '';
                            final String chapter =
                                chapterController.text.trim();
                            if (tempSelectedClass != null &&
                                subject.isNotEmpty &&
                                chapter.isNotEmpty) {
                              Navigator.of(context).pop();
                              _uploadQuestions(
                                  tempSelectedClass!, subject, chapter);
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: const Text(
                                      'Please select a Class, Subject, and enter a Chapter.'),
                                  backgroundColor: Colors.red.shade600,
                                  behavior: SnackBarBehavior.floating,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                              );
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.deepPurple.shade600,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 12),
                          ),
                          child: const Text('Upload'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showSelectionDialog({
    required BuildContext context,
    required String title,
    required List<String> items,
    required String? selectedItem,
    required ValueChanged<String> onItemSelected,
  }) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (BuildContext dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        elevation: 8,
        title: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: Colors.blue.shade50,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.blue,
              ),
            ),
          ),
        ),
        content: SingleChildScrollView(
          child: ListBody(
            children: items.map((item) {
              return GestureDetector(
                onTap: () {
                  onItemSelected(item);
                  Navigator.of(dialogContext).pop();
                },
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  padding:
                      const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                  decoration: BoxDecoration(
                    color: selectedItem == item
                        ? Colors.blue.shade100
                        : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: selectedItem == item
                          ? Colors.blue
                          : Colors.grey.shade300,
                      width: 1.5,
                    ),
                  ),
                  child: Text(
                    item,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: selectedItem == item
                          ? FontWeight.bold
                          : FontWeight.normal,
                      color: selectedItem == item
                          ? Colors.blue.shade900
                          : Colors.black87,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  Widget _buildPickerButton({
    required String label,
    required IconData icon,
    required String? value,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16.0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.grey.shade200),
          color: Colors.grey.shade50,
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, color: Colors.purple.shade600),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label == 'Select Class' && value != null
                    ? value
                    : value ?? label,
                style: TextStyle(
                  fontSize: 16,
                  color: value != null ? Colors.black87 : Colors.grey.shade600,
                ),
              ),
            ),
            Icon(Icons.keyboard_arrow_down, color: Colors.purple.shade600),
          ],
        ),
      ),
    );
  }

  Future<void> _uploadQuestions(
      String selectedClass, String subject, String chapter) async {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            'Uploading questions for Class: $selectedClass, Subject: $subject, Chapter: $chapter...'),
        backgroundColor: Colors.blue.shade600,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );

    String result;
    if (_selectedQuestionType == 'MCQ') {
      result = await QuestionGeneratorGoogleSheetService.uploadQuestions(
        className: selectedClass,
        subject: subject,
        chapter: chapter,
        questionType: _selectedQuestionType!,
        language: _selectedLanguage,
        generatedTopic: _generatedTopic,
        generatedQuestions: [], // Not applicable for MCQ
        generatedMcqs: _generatedMcqs,
      );
    } else {
      result = await QuestionGeneratorGoogleSheetService.uploadQuestions(
        className: selectedClass,
        subject: subject,
        chapter: chapter,
        questionType: _selectedQuestionType!,
        language: _selectedLanguage,
        generatedTopic: _generatedTopic,
        generatedQuestions: _generatedQuestions,
        generatedMcqs: [], // Not applicable for Short/Broad
      );
    }

    if (!mounted) return;
    if (result == 'SUCCESS') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Questions uploaded successfully!'),
          backgroundColor: Colors.green.shade600,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to upload questions: $result'),
          backgroundColor: Colors.red.shade600,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
    }
  }
}
