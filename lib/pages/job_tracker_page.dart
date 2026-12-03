import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:pi_qbank/constants/app_colors.dart';
import 'package:pi_qbank/widgets/custom_app_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lets students save job-related information such as personal details,
/// application dates, application form PDFs and requirements for
/// Bangladeshi government job applications.
class JobTrackerPage extends StatefulWidget {
  const JobTrackerPage({super.key});

  @override
  State<JobTrackerPage> createState() => _JobTrackerPageState();
}

class _JobTrackerPageState extends State<JobTrackerPage> {
  static const String _prefsKey = 'savedJobs';

  List<Map<String, dynamic>> _jobs = [];

  @override
  void initState() {
    super.initState();
    _loadJobs();
  }

  Future<void> _loadJobs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    final loaded = <Map<String, dynamic>>[];
    if (raw != null) {
      try {
        final decoded = json.decode(raw);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is Map) {
              loaded.add(Map<String, dynamic>.from(entry));
            }
          }
        }
      } catch (_) {
        // Ignore malformed saved jobs.
      }
    }
    if (!mounted) return;
    setState(() => _jobs = loaded);
  }

  Future<void> _saveJobs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, json.encode(_jobs));
  }

  String _newJobId() {
    return 'job_${DateTime.now().millisecondsSinceEpoch}_${_jobs.length}';
  }

  void _saveJob(Map<String, dynamic> job) {
    setState(() {
      _jobs = [..._jobs.where((j) => j['id'] != job['id']), job];
    });
    _saveJobs();
  }

  void _deleteJob(String id) {
    setState(() {
      _jobs = _jobs.where((j) => j['id'] != id).toList();
    });
    _saveJobs();
  }

  Future<void> _pickApplicationForm(String jobId) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: <String>['pdf'],
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null) return;
      final job = _jobs.firstWhere((j) => j['id'] == jobId);
      _saveJob({
        ...job,
        'pdfBase64': base64Encode(bytes),
        'pdfName': file.name,
      });
    } catch (_) {
      // File picking can be dismissed or fail on some platforms.
    }
  }

  Future<void> _showAddJobDialog() async {
    final companyController = TextEditingController();
    final positionController = TextEditingController();
    final dateController = TextEditingController();
    final notesController = TextEditingController();

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.white,
        title: const Text('Add Job'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: companyController,
                decoration: const InputDecoration(
                  labelText: 'Company / office',
                  hintText: 'e.g. Bangladesh Bank',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: positionController,
                decoration: const InputDecoration(
                  labelText: 'Position / role',
                  hintText: 'e.g. Senior Officer',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: dateController,
                decoration: const InputDecoration(
                  labelText: 'Application date',
                  hintText: 'yyyy-mm-dd',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: notesController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Notes / requirements',
                  hintText: 'BD govt job details, exam info, etc.',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final company = companyController.text.trim();
              final position = positionController.text.trim();
              if (company.isEmpty || position.isEmpty) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(
                      content: Text('Company and position are required.')),
                );
                return;
              }
              Navigator.pop(dialogContext, true);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );

    if (saved ?? false) {
      _saveJob({
        'id': _newJobId(),
        'company': companyController.text.trim(),
        'position': positionController.text.trim(),
        'applicationDate': dateController.text.trim(),
        'notes': notesController.text.trim(),
        'pdfBase64': null,
        'pdfName': null,
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.lightBlueGrey,
      appBar: CustomAppBar(title: 'Job Tracker'),
      floatingActionButton: FloatingActionButton(
        backgroundColor: AppColors.deepPurple,
        foregroundColor: Colors.white,
        onPressed: _showAddJobDialog,
        child: const Icon(Icons.add),
      ),
      body: _jobs.isEmpty
          ? _buildEmptyState()
          : ListView.builder(
              padding: const EdgeInsets.all(16.0),
              itemCount: _jobs.length,
              itemBuilder: (context, index) {
                final job = _jobs[index];
                return _buildJobCard(job);
              },
            ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.business_center_outlined,
            size: 64,
            color: AppColors.deepPurple.withOpacity(0.4),
          ),
          const SizedBox(height: 12),
          const Text(
            'No jobs saved yet',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.darkGrey,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Add a job application or BD govt job requirement',
            style: TextStyle(fontSize: 12, color: AppColors.lightGrey),
          ),
        ],
      ),
    );
  }

  Widget _buildJobCard(Map<String, dynamic> job) {
    final company = (job['company'] as String?) ?? '';
    final position = (job['position'] as String?) ?? '';
    final applicationDate = (job['applicationDate'] as String?) ?? '';
    final notes = (job['notes'] as String?) ?? '';
    final pdfBase64 = job['pdfBase64'] as String?;
    final pdfName = (job['pdfName'] as String?) ?? 'Application form.pdf';

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.business_center_outlined,
                    color: AppColors.deepPurple, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    company,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.darkGrey,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              position,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.deepPurple,
              ),
            ),
            if (applicationDate.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Applied: $applicationDate',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.darkGrey,
                ),
              ),
            ],
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                notes,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey.shade700,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                if (pdfBase64 != null) ...[
                  Icon(Icons.picture_as_pdf_outlined,
                      size: 16, color: AppColors.redError),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      pdfName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.redError,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => _pickApplicationForm(job['id'] as String),
                    child: const Text('Change'),
                  ),
                ] else
                  TextButton(
                    onPressed: () => _pickApplicationForm(job['id'] as String),
                    child: const Text('Attach application form PDF'),
                  ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: AppColors.redError),
                  onPressed: () => _deleteJob(job['id'] as String),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
