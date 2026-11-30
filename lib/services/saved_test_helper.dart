import 'package:uuid/uuid.dart';

import '../models/saved_test.dart';
import 'saved_test_service.dart';

/// Small shared entry point for "save this paper for later".
///
/// Every test screen builds the same runner payload, so they can all save the
/// exact same shape and be replayed by [SavedTestsPage].
class SavedTestHelper {
  SavedTestHelper._();

  static const Uuid _uuid = Uuid();

  static Future<SavedTest> save({
    required String testType,
    required int numberOfQuestions,
    required int testTimeInMinutes,
    required String aiResponse,
    required String language,
    List<String> imagePaths = const [],
  }) async {
    final test = SavedTest(
      id: _uuid.v4(),
      testType: testType,
      numberOfQuestions: numberOfQuestions,
      testTimeInMinutes: testTimeInMinutes,
      imagePaths: imagePaths,
      aiResponse: aiResponse,
      language: language,
      savedDate: DateTime.now(),
    );
    await SavedTestService.saveTest(test);
    return test;
  }
}
