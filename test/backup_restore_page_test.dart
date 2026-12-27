import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/backup_restore_page.dart';
import 'package:pi_qbank/pages/tools_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'favoriteNewspapers': <String>['https://a.example.com/'],
      'global_ai_provider': 'openrouter',
    });
  });

  testWidgets('backup page renders summary and export/import actions',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BackupRestorePage()));
    for (var i = 0;
        i < 20 &&
            find.textContaining('saved setting(s) ready').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Universal backup point'), findsOneWidget);
    expect(find.textContaining('2 saved setting(s) ready to back up'),
        findsOneWidget);
    expect(find.text('Export backup'), findsOneWidget);
    expect(find.text('Save to device'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Import backup'), findsOneWidget);
    expect(find.text('Choose backup file'), findsOneWidget);
    expect(find.text('No backup exported yet on this device'), findsOneWidget);
    expect(find.byType(RefreshIndicator), findsOneWidget);
  });

  testWidgets('shows the last backup time when one was exported',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'favoriteNewspapers': <String>['https://a.example.com/'],
      'last_universal_backup_at': '2026-12-26T10:30:00.000',
    });

    await tester.pumpWidget(const MaterialApp(home: BackupRestorePage()));
    for (var i = 0;
        i < 20 && find.textContaining('Last exported').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.textContaining('Last exported 26 Dec 2026'), findsOneWidget);
  });

  testWidgets('tools page exposes the Backup & Restore tile', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ToolsPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Backup & Restore'), findsOneWidget);
  });
}
