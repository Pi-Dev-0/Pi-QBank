import 'package:flutter/material.dart';

import 'package:pi_qbank/pages/cloud_tests_page.dart';
import 'package:pi_qbank/pages/short_question_analytics_page.dart';
import 'package:pi_qbank/pages/join_shared_test_page.dart';
import 'package:pi_qbank/pages/json_to_test_maker_page.dart';
import 'package:pi_qbank/pages/question_generator_page.dart';
import 'package:pi_qbank/pages/saved_tests_page.dart';
import 'package:pi_qbank/services/test_result_service.dart';
import 'package:pi_qbank/widgets/custom_app_bar.dart';

/// One home for both ways of making a test.
///
/// The AI generator and the online question bank stay separate widgets — each
/// has its own state, data source and runner contract — but live behind one
/// tab bar so a user does not have to leave and come back to switch between
/// "make questions from a picture" and "sit a paper from the bank".
class QuestionsHubPage extends StatefulWidget {
  const QuestionsHubPage({super.key, this.initialTab = 0});

  /// 0 = AI generator, 1 = cloud question bank, 2 = JSON to test.
  final int initialTab;

  @override
  State<QuestionsHubPage> createState() => _QuestionsHubPageState();
}

class _QuestionsHubPageState extends State<QuestionsHubPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  static const Color _primary = Color(0xFF6C63FF);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey.shade50,
      appBar: CustomAppBar(
        title: 'প্রশ্ন ও অনলাইন টেস্ট',
        showNotification: true,
        actions: [
          IconButton(
            onPressed: () async {
              final results = await TestResultService.loadTestResults();
              if (!context.mounted) return;
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ShortQuestionAnalyticsPage(
                    testResults: results,
                  ),
                ),
              );
            },
            tooltip: 'টেস্ট বিশ্লেষণ',
            icon: const Icon(
              Icons.bar_chart_rounded,
              color: _primary,
            ),
          ),
          IconButton(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const SavedTestsPage(),
                ),
              );
            },
            tooltip: 'সংরক্ষিত টেস্ট',
            icon: const Icon(
              Icons.save_outlined,
              color: _primary,
            ),
          ),
          IconButton(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const JoinSharedTestPage(),
                ),
              );
            },
            tooltip: 'শেয়ার করা টেস্টে যোগ দিন',
            icon: const Icon(
              Icons.group_add_outlined,
              color: _primary,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Material(
            color: Colors.white,
            elevation: 1,
            shadowColor: Colors.black12,
            child: TabBar(
              controller: _tabs,
              labelColor: _primary,
              unselectedLabelColor: const Color(0xFF94A3B8),
              indicator: const UnderlineTabIndicator(
                borderSide: BorderSide(color: _primary, width: 2.5),
                insets: EdgeInsets.symmetric(horizontal: 28),
              ),
              labelStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
              unselectedLabelStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
              tabs: const [
                Tab(
                  height: 48,
                  icon: Icon(Icons.auto_awesome_outlined, size: 17),
                  text: 'AI Generator',
                ),
                Tab(
                  height: 48,
                  icon: Icon(Icons.cloud_outlined, size: 17),
                  text: 'Cloud Exam',
                ),
                Tab(
                  height: 48,
                  icon: Icon(Icons.data_object_outlined, size: 17),
                  text: 'JSON Test',
                ),
              ],
            ),
          ),
          Expanded(
            child: AnimatedBuilder(
              animation: _tabs,
              builder: (context, _) => IndexedStack(
                index: _tabs.index,
                children: const [
                  QuestionGeneratorPage(embedded: true),
                  CloudTestsPage(embedded: true),
                  JsonToTestMakerPage(embedded: true),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
