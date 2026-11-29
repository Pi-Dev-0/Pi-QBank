import 'package:flutter/material.dart';
import 'question_generator_page.dart';

/// Backwards-compatible entry point for code that used the old short-test
/// page. The generator and test preparation flows now live in one screen.
class PrepareShortTestPage extends StatelessWidget {
  const PrepareShortTestPage({super.key});

  @override
  Widget build(BuildContext context) => const QuestionGeneratorPage();
}
