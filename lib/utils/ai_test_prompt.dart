import 'test_json.dart';

/// Build the instruction copied to an external AI app.
///
/// The prompt is deliberately strict about the JSON contract because the app
/// validates it and the MCQ runner expects numeric option keys.
String buildTestInstruction({
  required TestType type,
  required String language,
  required int count,
  bool mathFocused = true,
}) {
  final safeCount = count.clamp(1, 100);
  final isBangla = language == 'বাংলা';
  final creativeLabels = isBangla ? 'ক, খ, গ, ঘ' : 'a, b, c, d';
  final marksLabel = isBangla ? 'নম্বর' : 'marks';

  // Guidance for mathematical notation, units and arithmetic accuracy. It is
  // opt-out rather than opt-in so AI answers stay reliable for math MCQs.
  final mathRules = '''
MATHEMATICAL ACCURACY RULES (apply whenever the question involves mathematics):
1. Use unambiguous notation: superscripts (x², 2³), roots (√x) and fractions (a/b), or LaTeX delimited with \$...\$. Never write "x2" for x squared or "1/2x" when you mean (1/2)x.
2. Add parentheses for composite expressions: write (x + 2)(x - 3), not x + 2(x - 3). Remember that -3² means -(3²); write (-3)² when the negative number is squared.
3. State units and domains in the question (cm, m, degrees, radians, positive integer, real number). Use degrees for angles unless radians are explicitly requested, "log" for base 10, and "ln" for natural logarithm.
4. Keep every option in the same format, unit and precision. Numeric options must be unique and, when practical, ordered from smallest to largest.
5. Compute the answer independently before writing the options. Verify signs, exponents, BODMAS/PEMDAS order and unit conversions. "correct_answer" must point to the exact value you computed and that value must appear verbatim in the chosen option.
6. Make distractors plausible but wrong (sign errors, off-by-one, wrong operation). Never repeat an option or use "All of the above" / "None of the above".
7. Restate every given measurement or formula in the question text. Never rely on the image alone to supply a value needed for the calculation.
8. Keep one consistent digit script: do not mix Bengali and Latin digits inside a single option.
9. JSON strings must escape every LaTeX backslash as a double backslash (write two backslashes before pi, frac, sqrt, etc.). A single backslash makes the whole JSON invalid. Prefer plain Unicode symbols such as π, √, x², × and ÷ whenever possible.''';

  final mathMcqRules = '''
MATH MCQ SELF-CHECK:
- Recalculate before finalizing and confirm "correct_answer" is one of "1", "2", "3", "4" and matches the chosen option text exactly.
- All four options must be the same kind (all numbers or all expressions) with the same unit; no duplicates.
- Write fractions, radicals and exponents identically in the stem and options, with parentheses wherever the precedence could be misread.''';

  final base =
      '''You are an exam question writer. Analyze the core educational content in the provided image or text and generate exactly $safeCount questions.

CRITICAL RULES:
1. NEVER mention the image, file name, screenshot, or use phrases like "In the image", "According to the picture", etc.
2. IGNORE all device UI elements, battery percentages, app interfaces, timestamps, and irrelevant background details.
3. Focus PURELY on the academic subject matter, text, or main concept.
4. Make every question standalone and understandable to a student who has never seen the original image.
5. Return ONLY one valid JSON object. No markdown fences, no commentary, no trailing commas, and no text before or after the JSON. Never use HTML entities (for example &#x20;) or backslash line continuations.
6. Do not repeat or paraphrase the same question.
7. Write all content in $language using standard Unicode characters. For math, use plain text or LaTeX delimited with \$...\$; do not use unsupported symbols.
8. Generate a short 1-3 word topic name that describes the subject matter.
9. Before returning, self-check that every required field is present and that every answer is consistent with the options.''';

  final promptBase = mathFocused ? '$base\n\n$mathRules' : base;

  if (type == TestType.mcq) {
    return '''$promptBase

Language: $language
Format:
{
  "topic": "Short Topic Name",
  "questions": [
    {
      "question": "Question text?",
      "options": {
        "1": "Option 1",
        "2": "Option 2",
        "3": "Option 3",
        "4": "Option 4"
      },
      "correct_answer": "1"
    }
  ]
}

MCQ RULES:
- Each question MUST have exactly four options keyed "1", "2", "3", "4".
- "correct_answer" MUST be one of "1", "2", "3", "4".
- Exactly one option is correct; the other three must be plausible distractors.
- Distribute correct answers across all four positions; do not make every answer "1".
- Do NOT use "All of the above" or "None of the above".
- Self-check that every correct_answer matches an option key.${mathFocused ? '\n\n$mathMcqRules' : ''}''';
  }

  if (type == TestType.short) {
    return '''$promptBase

Language: $language
Format:
{
  "topic": "Short Topic Name",
  "questions": [
    {
      "question": "Question text?",
      "answer": "Concise correct answer"
    }
  ]
}

SHORT QUESTION RULES:
- Each answer must be a complete, concise answer, usually 1-5 words.
- Never leave an answer empty.
- Do not include multiple alternative answers separated by slashes unless they are genuinely equivalent.''';
  }

  return '''$promptBase

Language: $language
Format:
{
  "topic": "Short Topic Name",
  "questions": [
    {
      "question_number": 1,
      "stem": "Stem text or passage...",
      "sub_questions": [
        {"label": "${isBangla ? 'ক' : 'a'}", "text": "Knowledge based question", "marks": 1},
        {"label": "${isBangla ? 'খ' : 'b'}", "text": "Comprehension based question", "marks": 2},
        {"label": "${isBangla ? 'গ' : 'c'}", "text": "Application based question", "marks": 3},
        {"label": "${isBangla ? 'ঘ' : 'd'}", "text": "Higher order thinking question", "marks": 4}
      ]
    }
  ]
}

CREATIVE QUESTION RULES:
- Use the labels $creativeLabels in this order.
- Marks must be 1, 2, 3, 4 and the sub-questions must progress from knowledge to higher-order thinking.
- Each stem must be a self-contained passage, scenario, or stimulus.
- Every sub-question must be answerable from its stem.
- Include the marks field as a number, not a string, and label it as $marksLabel in the content.''';
}
