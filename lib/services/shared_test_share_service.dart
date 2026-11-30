import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/app_config.dart';
import '../utils/test_json.dart';
import 'test_share_service.dart';

/// Publishes a [ParsedTest] and shows the returned share code.
///
/// Both the AI generator and the cloud paper builder produce the same
/// normalized [ParsedTest], so both end up with codes the Join page can open.
class SharedTestShareService {
  SharedTestShareService._();

  static final TestShareService _publisher = TestShareService(
    contentType: kIsWeb ? 'text/plain;charset=utf-8' : 'application/json',
  );

  static Future<String> publish({
    required ParsedTest test,
    required String language,
    required int duration,
  }) {
    final url = AppConfig.testShareApi.trim();
    if (url.isEmpty) {
      throw TestShareException('The share service is not configured.');
    }

    return _publisher.publish(
      url: url,
      testType: test.type.label,
      language: language,
      duration: duration.clamp(1, 180),
      jsonData: test.normalizedJson,
    );
  }

  static Future<void> showCodeDialog(BuildContext context, String code) async {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'টেস্ট প্রকাশিত হয়েছে!',
          textAlign: TextAlign.center,
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('এই কোডটি বন্ধু বা শিক্ষার্থীদের সাথে শেয়ার করুন:'),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFDDE3FF)),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SelectableText(
                  code,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 6,
                    color: Color(0xFF4F46E5),
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (!dialogContext.mounted) return;
              Navigator.of(dialogContext).pop();
              messenger.showSnackBar(
                const SnackBar(content: Text('শেয়ার কোড কপি করা হয়েছে')),
              );
            },
            child: const Text('কপি করুন'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF5B4FE9),
              foregroundColor: Colors.white,
            ),
            child: const Text('সম্পন্ন'),
          ),
        ],
      ),
    );
  }

  static void showError(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: Colors.red.shade600,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}
