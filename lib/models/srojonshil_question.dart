class SubQuestion {
  final String label;
  final String text;
  final int marks;

  SubQuestion({required this.label, required this.text, required this.marks});

  factory SubQuestion.fromJson(Map<String, dynamic> json) {
    return SubQuestion(
      label: json['label']?.toString() ?? '',
      text: json['text']?.toString() ?? '',
      marks: _parseMarks(json['marks']),
    );
  }

  static int _parseMarks(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Map<String, dynamic> toJson() {
    return {
      'label': label,
      'text': text,
      'marks': marks,
    };
  }
}

class SrojonshilQuestion {
  final int questionNumber;
  final String stem;
  final List<SubQuestion> subQuestions;

  SrojonshilQuestion({
    required this.questionNumber,
    required this.stem,
    required this.subQuestions,
  });

  factory SrojonshilQuestion.fromJson(Map<String, dynamic> json) {
    final rawSubQuestions = json['sub_questions'];
    final subQuestionsList = rawSubQuestions is List
        ? rawSubQuestions
            .whereType<Map>()
            .map((i) => SubQuestion.fromJson(Map<String, dynamic>.from(i)))
            .toList()
        : <SubQuestion>[];

    final rawNumber = json['question_number'];
    final questionNumber = rawNumber is int
        ? rawNumber
        : rawNumber is num
            ? rawNumber.toInt()
            : int.tryParse(rawNumber?.toString() ?? '') ?? 0;

    return SrojonshilQuestion(
      questionNumber: questionNumber,
      stem: json['stem']?.toString() ?? '',
      subQuestions: subQuestionsList,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'question_number': questionNumber,
      'stem': stem,
      'sub_questions': subQuestions.map((e) => e.toJson()).toList(),
    };
  }

  // Helper to convert to a displayable string format
  String toDisplayString() {
    String display =
        '$questionNumber. $stem\n\n'; // Added an extra newline for a gap
    for (var sq in subQuestions) {
      display += '${sq.label}) ${sq.text} (${sq.marks} নম্বর)\n';
    }
    return display.trim();
  }
}
