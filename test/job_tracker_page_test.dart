import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/job_tracker_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Dhaka Bank');
    await tester.enterText(fields.at(1), 'Senior Officer');
    await tester.enterText(fields.at(2), '2026-02-01');
    await tester.enterText(fields.at(3), 'Govt job interview prep');
    await tester.enterText(fields.at(6), 'https://example.com/apply');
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
  });
}
