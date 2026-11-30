import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/pages/ai_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('AI chat renders without notification bell', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AIPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(AIPage), findsOneWidget);
    expect(find.byTooltip('Notifications'), findsNothing);
  });
}
