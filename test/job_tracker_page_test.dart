import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/job_tracker_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker(this.files);

  final List<PlatformFile> files;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    return FilePickerResult(files);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('add job persists the saved job entry', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: JobTrackerPage()));
    await tester.pump();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Add Job'), findsOneWidget);
    expect(find.text('Location (optional)'), findsNothing);
    expect(find.text('Priority'), findsNothing);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Dhaka Bank');
    await tester.enterText(fields.at(1), 'Senior Officer');
    await tester.enterText(fields.at(2), '2026-02-01');
    await tester.enterText(fields.at(3), 'Govt job interview prep');
    await tester.enterText(fields.at(5), 'https://example.com/apply');
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('savedJobs');
    expect(raw, isNotNull);
    final decoded = json.decode(raw!) as List<dynamic>;
    expect(decoded, hasLength(1));
    final saved = decoded.first as Map<String, dynamic>;
    expect(saved['company'], 'Dhaka Bank');
    expect(saved['position'], 'Senior Officer');
    expect(saved['applicationDate'], '2026-02-01');
    expect(saved['notes'], 'Govt job interview prep');
    expect(saved['websiteUrl'], 'https://example.com/apply');
    expect(saved.containsKey('location'), isFalse);
    expect(saved.containsKey('priority'), isFalse);
  });

  testWidgets('legacy location and priority fields are dropped on load',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'savedJobs': json.encode([
        <String, dynamic>{
          'id': 'legacy',
          'company': 'Old Bank',
          'position': 'Officer',
          'status': 'Applied',
          'location': 'Dhaka',
          'priority': 'High',
        },
      ]),
    });

    await tester.pumpWidget(const MaterialApp(home: JobTrackerPage()));
    await tester.pumpAndSettle();

    expect(find.text('Old Bank'), findsOneWidget);
    expect(find.text('Dhaka'), findsNothing);
    expect(find.text('High priority'), findsNothing);

    await tester.tap(find.text('Old Bank'));
    await tester.pumpAndSettle();
    expect(find.text('Location (optional)'), findsNothing);
    expect(find.text('Priority'), findsNothing);
  });

  testWidgets('tapping notes opens only the notes and saves that field',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'savedJobs': json.encode([
        <String, dynamic>{
          'id': 'notes-job',
          'company': 'Notes Bank',
          'position': 'Officer',
          'status': 'Applied',
          'applicationDate': '2026-02-01',
          'notes': 'Original notes',
        },
      ]),
    });

    await tester.pumpWidget(const MaterialApp(home: JobTrackerPage()));
    await tester.pumpAndSettle();

    final previewText = tester.widget<Text>(find.text('Original notes'));
    expect(previewText.maxLines, 3);

    await tester.tap(find.text('Original notes'));
    await tester.pumpAndSettle();

    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Notes Bank'), findsAtLeastNWidgets(1));
    expect(find.text('Company / office'), findsNothing);
    expect(find.text('Application date'), findsNothing);
    expect(find.text('Edit Job'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Updated notes only');
    await tester.tap(find.text('Save notes'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final decoded = json.decode(prefs.getString('savedJobs')!) as List<dynamic>;
    final saved = decoded.first as Map<String, dynamic>;
    expect(saved['notes'], 'Updated notes only');
    expect(saved['company'], 'Notes Bank');
    expect(saved['position'], 'Officer');
    expect(saved['applicationDate'], '2026-02-01');
  });

  testWidgets('attached PDFs show as PDFs immediately, not images',
      (tester) async {
    final pdfBytes = Uint8List.fromList(
      utf8.encode('%PDF-1.4\n1 0 obj\n<<>>\nendobj\n%%EOF'),
    );
    FilePicker.platform = _FakeFilePicker([
      PlatformFile(
        name: '08 March.pdf',
        bytes: pdfBytes,
        size: pdfBytes.length,
      ),
      // Android content URIs can return a name without a usable extension.
      PlatformFile(
        name: 'attachment',
        bytes: pdfBytes,
        size: pdfBytes.length,
      ),
    ]);

    SharedPreferences.setMockInitialValues(<String, Object>{
      'savedJobs': json.encode([
        <String, dynamic>{
          'id': 'pdf-job',
          'company': 'PDF Bank',
          'position': 'Officer',
          'status': 'Applied',
        },
      ]),
    });

    await tester.pumpWidget(const MaterialApp(home: JobTrackerPage()));
    await tester.pumpAndSettle();

    expect(
      find.byTooltip(
        'Attach PDF or images — Google Drive files appear in your device file picker',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Add file'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.picture_as_pdf_rounded), findsNWidgets(2));
    expect(find.byIcon(Icons.image_outlined), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    final decoded = json.decode(prefs.getString('savedJobs')!) as List<dynamic>;
    final attachments =
        (decoded.first as Map<String, dynamic>)['attachments'] as List<dynamic>;
    expect(attachments, hasLength(2));
    for (final attachment in attachments) {
      expect((attachment as Map<String, dynamic>)['extension'], 'pdf');
    }
  });
}
