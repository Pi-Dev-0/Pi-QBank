import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/in_app_pdf_viewer_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpViewerUntilSettled(
    WidgetTester tester,
    Widget widget,
  ) async {
    await tester.pumpWidget(widget);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('InAppPdfViewerPage shows clean error state for missing file', (
    tester,
  ) async {
    await pumpViewerUntilSettled(
      tester,
      const MaterialApp(
        home: InAppPdfViewerPage(
          filePath: '/nonexistent/path/missing_sample.pdf',
          title: 'Physics Chapter 1',
        ),
      ),
    );

    expect(find.text('Physics Chapter 1'), findsOneWidget);
    expect(find.text('Unable to open this PDF'), findsOneWidget);
    expect(
      find.text('The PDF file could not be found on this device.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Open externally'), findsOneWidget);
  });

  testWidgets('InAppPdfViewerPage shows Document info dialog from menu', (
    tester,
  ) async {
    await pumpViewerUntilSettled(
      tester,
      const MaterialApp(
        home: InAppPdfViewerPage(
          filePath: '/nonexistent/path/missing_sample.pdf',
          title: 'Chemistry Notes',
        ),
      ),
    );

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Document info'));
    await tester.pumpAndSettle();

    expect(find.text('Document details'), findsOneWidget);
    expect(find.text('Chemistry Notes'), findsNWidgets(2));
    expect(find.text('/nonexistent/path/missing_sample.pdf'), findsOneWidget);
  });
}
