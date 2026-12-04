import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pi_qbank/constants/app_colors.dart';
import 'package:pi_qbank/pages/in_app_pdf_viewer_page.dart';
import 'package:pi_qbank/widgets/delete_confirmation_dialog.dart';
import 'package:pi_qbank/widgets/custom_app_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// A local-first workspace for tracking job applications, deadlines and files.
class JobTrackerPage extends StatefulWidget {
  const JobTrackerPage({super.key, this.initialSharedText});

  final String? initialSharedText;

  @override
  State<JobTrackerPage> createState() => _JobTrackerPageState();
}

class _JobTrackerPageState extends State<JobTrackerPage> {
  static const String _prefsKey = 'savedJobs';
  static const List<String> _statuses = <String>[
    'Applied',
    'Shortlisted',
    'Interview',
    'Offered',
    'Rejected',
    'Withdrawn',
  ];
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  List<Map<String, dynamic>> _jobs = <Map<String, dynamic>>[];
  String _searchQuery = '';
  String _statusFilter = 'All';
  String _sortBy = 'Recent';
  bool _isLoading = true;
  bool _isSearchOpen = false;
  bool _initialSharePromptShown = false;

  @override
  void initState() {
    super.initState();
    _loadJobs();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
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
              loaded.add(_normaliseJob(Map<String, dynamic>.from(entry)));
            }
          }
        }
      } catch (_) {
        // Ignore malformed saved jobs and let the user start fresh.
      }
    }

    if (!mounted) return;
    setState(() {
      _jobs = loaded;
      _isLoading = false;
    });

    if (widget.initialSharedText != null && !_initialSharePromptShown) {
      _initialSharePromptShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showSharedTextDialog(widget.initialSharedText!);
      });
    }
  }

  Future<void> _saveJobs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, json.encode(_jobs));
  }

  Map<String, dynamic> _normaliseJob(Map<String, dynamic> job) {
    final status = job['status']?.toString();
    final attachments = _normaliseAttachments(job);
    final normalised = <String, dynamic>{
      ...job,
      'id': job['id']?.toString() ?? _newJobId(),
      'company': job['company']?.toString() ?? '',
      'position': job['position']?.toString() ?? '',
      'applicationDate': job['applicationDate']?.toString() ?? '',
      'deadline': job['deadline']?.toString() ?? '',
      'websiteUrl': job['websiteUrl']?.toString() ?? '',
      'notes': job['notes']?.toString() ?? '',
      'status': _statuses.contains(status) ? status : 'Applied',
      'pdfBase64': job['pdfBase64']?.toString(),
      'pdfName': job['pdfName']?.toString(),
      'attachments': attachments,
    };
    // Drop location and priority from jobs saved by older versions.
    normalised.remove('location');
    normalised.remove('priority');
    return normalised;
  }

  List<Map<String, dynamic>> _normaliseAttachments(
    Map<String, dynamic> job,
  ) {
    final attachments = <Map<String, dynamic>>[];
    final rawAttachments = job['attachments'];

    if (rawAttachments is List) {
      for (final rawAttachment in rawAttachments) {
        final attachment = _normaliseAttachment(rawAttachment);
        if (attachment != null) attachments.add(attachment);
      }
    }

    // Migrate jobs created by the original single-PDF implementation.
    if (attachments.isEmpty) {
      final legacyBase64 = job['pdfBase64']?.toString();
      final legacyName = job['pdfName']?.toString();
      if (legacyBase64 != null && legacyBase64.isNotEmpty) {
        final legacyFileName = legacyName?.isNotEmpty == true
            ? legacyName!
            : 'Application form.pdf';
        attachments.add(<String, dynamic>{
          'name': legacyFileName,
          'base64': legacyBase64,
          'extension': _attachmentExtension(null, legacyFileName),
        });
      }
    }
    return attachments;
  }

  Map<String, dynamic>? _normaliseAttachment(Object? rawAttachment) {
    if (rawAttachment is! Map) return null;
    final base64 = rawAttachment['base64']?.toString() ??
        rawAttachment['pdfBase64']?.toString() ??
        '';
    final name = rawAttachment['name']?.toString() ??
        rawAttachment['fileName']?.toString() ??
        'Attachment';
    if (base64.isEmpty) return null;
    // PDF bytes start with "%PDF-", whose base64 prefix is "JVBER". Trust the
    // content when it is recognisable so a PDF never renders as an image,
    // even if the stored extension is missing or wrong.
    final extension = base64.startsWith('JVBER')
        ? 'pdf'
        : _attachmentExtension(rawAttachment['extension']?.toString(), name);
    return <String, dynamic>{
      'name': name,
      'base64': base64,
      'extension': extension,
    };
  }

  /// Normalises an extension that can arrive either as a bare value ("pdf")
  /// or as a file name ("form.pdf"). [_fileExtension] only handles the latter.
  String _attachmentExtension(String? rawExtension, String fileName) {
    final raw = rawExtension?.trim().toLowerCase() ?? '';
    if (RegExp(r'^[a-z0-9]{1,8}$').hasMatch(raw)) return raw;
    if (raw.contains('.')) return _fileExtension(raw);
    return _fileExtension(fileName);
  }

  String _fileExtension(String fileName) {
    final parts = fileName.split('.');
    return parts.length > 1 ? parts.last.toLowerCase() : '';
  }

  String _newJobId() {
    return 'job_${DateTime.now().microsecondsSinceEpoch}_${_jobs.length}';
  }

  void _saveJob(Map<String, dynamic> job) {
    final normalised = _normaliseJob(job);
    setState(() {
      final updated = <Map<String, dynamic>>[..._jobs];
      final index = updated.indexWhere(
        (savedJob) => savedJob['id'] == normalised['id'],
      );
      if (index == -1) {
        updated.add(normalised);
      } else {
        updated[index] = normalised;
      }
      _jobs = updated;
    });
    unawaited(_saveJobs());
  }

  void _updateJobField(String id, String field, Object? value) {
    final index = _jobs.indexWhere((job) => job['id'] == id);
    if (index == -1) return;
    _saveJob(<String, dynamic>{..._jobs[index], field: value});
  }

  void _deleteJob(String id, {bool showUndo = true}) {
    final index = _jobs.indexWhere((job) => job['id'] == id);
    if (index == -1) return;
    final removed = _jobs[index];
    setState(() {
      _jobs = <Map<String, dynamic>>[
        ..._jobs.where((job) => job['id'] != id),
      ];
    });
    unawaited(_saveJobs());

    if (!showUndo || !mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Job removed'),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            setState(() {
              final restored = <Map<String, dynamic>>[..._jobs];
              final insertAt = index.clamp(0, restored.length);
              restored.insert(insertAt, removed);
              _jobs = restored;
            });
            unawaited(_saveJobs());
          },
        ),
      ),
    );
  }

  Future<void> _pickAttachments(String jobId) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: <String>['pdf', 'png', 'jpg', 'jpeg', 'webp'],
        allowMultiple: true,
        withData: true,
      );
      if (result == null || result.files.isEmpty || !mounted) return;
      final job = _jobs.firstWhere((savedJob) => savedJob['id'] == jobId);
      final attachments = <Map<String, dynamic>>[
        ..._normaliseAttachments(job),
      ];
      var addedCount = 0;

      for (final file in result.files) {
        final bytes = file.bytes;
        if (bytes == null) continue;
        final encoded = base64Encode(bytes);
        final alreadyAttached = attachments.any(
          (attachment) =>
              attachment['name'] == file.name &&
              attachment['base64'] == encoded,
        );
        if (alreadyAttached) continue;
        attachments.add(<String, dynamic>{
          'name': file.name,
          'base64': encoded,
          'extension': encoded.startsWith('JVBER')
              ? 'pdf'
              : _attachmentExtension(file.extension, file.name),
        });
        addedCount++;
      }

      if (addedCount == 0) {
        _showMessage('No new files were attached');
        return;
      }

      _saveJob(<String, dynamic>{
        ...job,
        'attachments': attachments,
        // Clear the legacy fields once the job has been migrated.
        'pdfBase64': null,
        'pdfName': null,
      });
      _showMessage(
        '$addedCount file${addedCount == 1 ? '' : 's'} attached',
      );
    } catch (_) {
      _showMessage('Could not attach the selected files');
    }
  }

  Future<void> _removeAttachment(String jobId, int attachmentIndex) async {
    final job = _jobs.firstWhere((savedJob) => savedJob['id'] == jobId);
    final attachments = <Map<String, dynamic>>[
      ..._normaliseAttachments(job),
    ];
    if (attachmentIndex < 0 || attachmentIndex >= attachments.length) return;

    final attachment = attachments[attachmentIndex];
    final name = attachment['name']?.toString() ?? 'Attachment';
    final extension = attachment['extension']?.toString() ?? '';
    final shouldRemove = await showDeleteConfirmationDialog(
      context: context,
      title: 'Remove attachment?',
      message: 'This file will be removed from the job tracker.',
      paperTitle: name,
      paperSubtitle: extension == 'pdf' ? 'PDF attachment' : 'Image attachment',
      confirmLabel: 'Remove',
      confirmIcon: Icons.delete_outline,
      confirmColor: AppColors.redError,
    );
    if (shouldRemove != true || !mounted) return;

    attachments.removeAt(attachmentIndex);
    _saveJob(<String, dynamic>{
      ...job,
      'attachments': attachments,
      'pdfBase64': null,
      'pdfName': null,
    });
    _showMessage('Attachment removed');
  }

  Future<void> _openApplicationWebsite(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return;
    final url = Uri.tryParse(
      trimmed.startsWith('http://') || trimmed.startsWith('https://')
          ? trimmed
          : 'https://$trimmed',
    );
    if (url == null || !await canLaunchUrl(url)) {
      _showMessage('Could not open that website link');
      return;
    }
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  Future<void> _openAttachment(Map<String, dynamic> attachment) async {
    final encoded = attachment['base64']?.toString() ?? '';
    final name = attachment['name']?.toString() ?? 'Attachment';
    final extension = attachment['extension']?.toString() ?? '';
    if (encoded.isEmpty) return;

    try {
      final bytes = base64Decode(encoded);
      if (extension == 'pdf') {
        final temporaryDirectory = await getTemporaryDirectory();
        final safeName = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final file = File(
          '${temporaryDirectory.path}/pi_qbank_${DateTime.now().microsecondsSinceEpoch}_$safeName',
        );
        await file.writeAsBytes(bytes, flush: true);
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => InAppPdfViewerPage(
              filePath: file.path,
              title: name,
            ),
          ),
        );
        try {
          await file.delete();
        } catch (_) {
          // The operating system can clean up the temporary file later.
        }
        return;
      }

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black87,
        builder: (dialogContext) => Dialog(
          backgroundColor: Colors.black,
          insetPadding: const EdgeInsets.all(18),
          child: Stack(
            children: [
              InteractiveViewer(
                minScale: 0.5,
                maxScale: 4,
                child: Image.memory(
                  bytes,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'Could not preview this image',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: IconButton(
                  tooltip: 'Close preview',
                  onPressed: () => Navigator.pop(dialogContext),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    } catch (_) {
      _showMessage('Could not open $name');
    }
  }

  Future<void> _showSharedTextDialog(String sharedText) async {
    final text = sharedText.trim();
    if (text.isEmpty) return;

    if (_jobs.isEmpty) {
      final addJob = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Shared SMS received'),
          content: const Text(
            'Add a job first, then this SMS can be saved directly to its notes.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Add a job'),
            ),
          ],
        ),
      );
      if (addJob == true && mounted) {
        await _showJobEditor();
        if (mounted && _jobs.isNotEmpty) {
          await _showSharedTextDialog(text);
        }
      }
      return;
    }

    var selectedJobId = _jobs.first['id']?.toString() ?? '';
    final targetJobId = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppColors.deepPurple.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.sms_outlined,
                  color: AppColors.deepPurple,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(child: Text('Save shared SMS')),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Choose the job this message belongs to:',
                  style: TextStyle(color: AppColors.mediumGrey),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: selectedJobId,
                  isExpanded: true,
                  decoration: _editorDecoration(
                    label: 'Job',
                    icon: Icons.business_center_outlined,
                  ),
                  items: _jobs
                      .map(
                        (job) => DropdownMenuItem<String>(
                          value: job['id']?.toString() ?? '',
                          child: Text(
                            job['company']?.toString() ?? 'Unnamed job',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => selectedJobId = value);
                    }
                  },
                ),
                const SizedBox(height: 14),
                Container(
                  constraints: const BoxConstraints(maxHeight: 190),
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.lightBlueGrey,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      text,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: AppColors.darkGrey,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, selectedJobId),
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save to notes'),
            ),
          ],
        ),
      ),
    );

    if (targetJobId == null || !mounted) return;
    final jobIndex = _jobs.indexWhere((job) => job['id'] == targetJobId);
    if (jobIndex == -1) return;
    final job = _jobs[jobIndex];
    final existingNotes = job['notes']?.toString().trim() ?? '';
    final timestamp = DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.now());
    final smsNote = 'Shared SMS • $timestamp\n$text';
    _saveJob(<String, dynamic>{
      ...job,
      'notes': existingNotes.isEmpty ? smsNote : '$existingNotes\n\n$smsNote',
    });
    _showMessage('SMS saved to ${job['company']}');
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _chooseDate(
    BuildContext dialogContext,
    TextEditingController controller,
  ) async {
    final current = _parseDate(controller.text) ?? DateTime.now();
    final selected = await showDatePicker(
      context: dialogContext,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Select date',
    );
    if (selected != null) {
      controller.text = DateFormat('dd MMM yyyy').format(selected);
    }
  }

  Future<void> _showJobEditor({Map<String, dynamic>? existing}) async {
    final companyController = TextEditingController(
      text: existing?['company']?.toString() ?? '',
    );
    final positionController = TextEditingController(
      text: existing?['position']?.toString() ?? '',
    );
    final applicationDateController = TextEditingController(
      text: existing?['applicationDate']?.toString() ?? '',
    );
    final notesController = TextEditingController(
      text: existing?['notes']?.toString() ?? '',
    );
    final deadlineController = TextEditingController(
      text: existing?['deadline']?.toString() ?? '',
    );
    final websiteController = TextEditingController(
      text: existing?['websiteUrl']?.toString() ?? '',
    );
    final formKey = GlobalKey<FormState>();
    var status = _statuses.contains(existing?['status'])
        ? existing!['status'] as String
        : 'Applied';
    final messenger = ScaffoldMessenger.of(context);

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          return AlertDialog(
            backgroundColor: AppColors.white,
            surfaceTintColor: Colors.transparent,
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.deepPurple.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    existing == null
                        ? Icons.add_business_rounded
                        : Icons.edit_note_rounded,
                    color: AppColors.deepPurple,
                  ),
                ),
                const SizedBox(width: 12),
                Text(existing == null ? 'Add Job' : 'Edit Job'),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _editorField(
                        controller: companyController,
                        label: 'Company / office',
                        hint: 'e.g. Bangladesh Bank',
                        icon: Icons.business_outlined,
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                                ? 'Company or office is required'
                                : null,
                      ),
                      const SizedBox(height: 12),
                      _editorField(
                        controller: positionController,
                        label: 'Position / role',
                        hint: 'e.g. Senior Officer',
                        icon: Icons.badge_outlined,
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                                ? 'Position or role is required'
                                : null,
                      ),
                      const SizedBox(height: 12),
                      _editorField(
                        controller: applicationDateController,
                        label: 'Application date',
                        hint: 'yyyy-mm-dd or 01 Feb 2026',
                        icon: Icons.event_available_outlined,
                        keyboardType: TextInputType.datetime,
                        suffix: IconButton(
                          tooltip: 'Choose date',
                          onPressed: () => _chooseDate(
                            dialogContext,
                            applicationDateController,
                          ),
                          icon: const Icon(Icons.calendar_month_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _editorField(
                        controller: notesController,
                        label: 'Notes / requirements',
                        hint: 'Exam info, preparation notes, contact details…',
                        icon: Icons.notes_outlined,
                        maxLines: 3,
                      ),
                      const SizedBox(height: 12),
                      _editorField(
                        controller: deadlineController,
                        label: 'Deadline (optional)',
                        hint: 'When should you follow up?',
                        icon: Icons.alarm_outlined,
                        keyboardType: TextInputType.datetime,
                        suffix: IconButton(
                          tooltip: 'Choose deadline',
                          onPressed: () => _chooseDate(
                            dialogContext,
                            deadlineController,
                          ),
                          icon: const Icon(Icons.calendar_month_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _editorField(
                        controller: websiteController,
                        label: 'Application website (optional)',
                        hint: 'https://example.com/apply',
                        icon: Icons.language_outlined,
                        keyboardType: TextInputType.url,
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        value: status,
                        isExpanded: true,
                        decoration: _editorDecoration(
                          label: 'Status',
                          icon: Icons.flag_outlined,
                        ),
                        items: _statuses
                            .map(
                              (item) => DropdownMenuItem<String>(
                                value: item,
                                child: Text(item),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setDialogState(() => status = value);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                onPressed: () {
                  if (!(formKey.currentState?.validate() ?? false)) return;
                  Navigator.pop(dialogContext, <String, dynamic>{
                    if (existing != null) ...existing,
                    'id': existing?['id'] ?? _newJobId(),
                    'company': companyController.text.trim(),
                    'position': positionController.text.trim(),
                    'applicationDate': applicationDateController.text.trim(),
                    'notes': notesController.text.trim(),
                    'deadline': deadlineController.text.trim(),
                    'websiteUrl': websiteController.text.trim(),
                    'status': status,
                  });
                },
                icon: Icon(existing == null ? Icons.add : Icons.check),
                label: Text(existing == null ? 'Add' : 'Save changes'),
              ),
            ],
          );
        },
      ),
    );

    // showDialog completes as soon as Navigator.pop is called, while the
    // modal exit animation is still using the field controllers for a frame.
    // Dispose just after that transition so the route never reads a disposed
    // controller on slower devices.
    unawaited(Future<void>.delayed(const Duration(milliseconds: 300), () {
      companyController.dispose();
      positionController.dispose();
      applicationDateController.dispose();
      notesController.dispose();
      deadlineController.dispose();
      websiteController.dispose();
    }));

    if (result != null) {
      _saveJob(result);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(existing == null ? 'Job added' : 'Job updated'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  /// Opens only the notes for a job. The card's other fields stay untouched.
  Future<void> _showNotesEditor(Map<String, dynamic> job) async {
    final notesController = TextEditingController(
      text: job['notes']?.toString() ?? '',
    );
    final company = job['company']?.toString() ?? 'Unnamed job';

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.white,
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: AppColors.deepPurple.withOpacity(0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.notes_outlined,
                color: AppColors.deepPurple,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Notes'),
                  Text(
                    company,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AppColors.mediumGrey,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 420),
          child: TextField(
            controller: notesController,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            decoration: _editorDecoration(
              label: 'Notes / requirements',
              icon: Icons.notes_outlined,
            ).copyWith(
                hintText: 'Exam info, preparation notes, contact details…'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () =>
                Navigator.pop(dialogContext, notesController.text.trim()),
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save notes'),
          ),
        ],
      ),
    );

    // Dispose after the dialog exit animation finishes using the controller.
    unawaited(Future<void>.delayed(const Duration(milliseconds: 300), () {
      notesController.dispose();
    }));

    if (result != null) {
      _updateJobField(job['id'] as String, 'notes', result);
      _showMessage('Notes updated');
    }
  }

  InputDecoration _editorDecoration({required String label, IconData? icon}) {
    return InputDecoration(
      labelText: label,
      prefixIcon: icon == null ? null : Icon(icon, size: 20),
      filled: true,
      fillColor: AppColors.lightBlueGrey.withOpacity(0.55),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: Colors.black.withOpacity(0.06)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.deepPurple, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.redError),
      ),
    );
  }

  Widget _editorField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    Widget? suffix,
    int maxLines = 1,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      maxLines: maxLines,
      validator: validator,
      decoration: _editorDecoration(label: label, icon: icon).copyWith(
        hintText: hint,
        suffixIcon: suffix,
      ),
    );
  }

  void _showStatusPicker(Map<String, dynamic> job) {
    showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.white,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          children: [
            const Text(
              'Update application status',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            ..._statuses.map(
              (status) => RadioListTile<String>(
                value: status,
                groupValue: job['status']?.toString(),
                title: Text(status),
                activeColor: _statusColor(status),
                onChanged: (value) => Navigator.pop(sheetContext, value),
              ),
            ),
          ],
        ),
      ),
    ).then((selected) {
      if (selected != null) {
        _updateJobField(job['id'] as String, 'status', selected);
        _showMessage('Status updated to $selected');
      }
    });
  }

  Future<void> _confirmDelete(Map<String, dynamic> job) async {
    final shouldDelete = await showDeleteConfirmationDialog(
      context: context,
      title: 'Delete job?',
      message:
          'This job will be removed from your tracker. You can undo it right after deleting.',
      paperTitle: job['company']?.toString() ?? 'Unnamed job',
      paperSubtitle: job['position']?.toString() ?? '',
      confirmLabel: 'Delete job',
      confirmIcon: Icons.delete_outline,
      confirmColor: AppColors.redError,
    );
    if (shouldDelete ?? false) {
      _deleteJob(job['id'] as String);
    }
  }

  DateTime? _parseDate(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    final iso = DateTime.tryParse(text);
    if (iso != null) return iso;
    for (final pattern in <String>['dd MMM yyyy', 'dd/MM/yyyy', 'MM/dd/yyyy']) {
      try {
        return DateFormat(pattern).parseStrict(text);
      } catch (_) {
        // Try the next supported format.
      }
    }
    return null;
  }

  String _displayDate(String raw) {
    final date = _parseDate(raw);
    return date == null ? raw : DateFormat('dd MMM yyyy').format(date);
  }

  int? _daysUntil(String raw) {
    final date = _parseDate(raw);
    if (date == null) return null;
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final target = DateTime(date.year, date.month, date.day);
    return target.difference(start).inDays;
  }

  List<Map<String, dynamic>> get _visibleJobs {
    final query = _searchQuery.trim().toLowerCase();
    final filtered = _jobs.where((job) {
      final status = job['status']?.toString() ?? 'Applied';
      final haystack = <String>[
        job['company']?.toString() ?? '',
        job['position']?.toString() ?? '',
        job['websiteUrl']?.toString() ?? '',
        job['notes']?.toString() ?? '',
        status,
      ].join(' ').toLowerCase();
      return (_statusFilter == 'All' || status == _statusFilter) &&
          (query.isEmpty || haystack.contains(query));
    }).toList();

    filtered.sort((a, b) {
      if (_sortBy == 'Name') {
        return (a['company']?.toString() ?? '')
            .toLowerCase()
            .compareTo((b['company']?.toString() ?? '').toLowerCase());
      }
      if (_sortBy == 'Deadline') {
        final aDate = _parseDate(a['deadline']);
        final bDate = _parseDate(b['deadline']);
        if (aDate == null && bDate == null) return 0;
        if (aDate == null) return 1;
        if (bDate == null) return -1;
        return aDate.compareTo(bDate);
      }
      final aDate = _parseDate(a['applicationDate']);
      final bDate = _parseDate(b['applicationDate']);
      return (bDate ?? DateTime(1900)).compareTo(aDate ?? DateTime(1900));
    });
    return filtered;
  }

  int get _activeCount => _jobs.where((job) {
        final status = job['status']?.toString() ?? 'Applied';
        return status == 'Applied' ||
            status == 'Shortlisted' ||
            status == 'Interview';
      }).length;

  int get _dueSoonCount => _jobs.where((job) {
        final days = _daysUntil(job['deadline']?.toString() ?? '');
        return days != null && days >= 0 && days <= 7;
      }).length;

  int get _offerCount =>
      _jobs.where((job) => job['status']?.toString() == 'Offered').length;

  Color _statusColor(String status) {
    switch (status) {
      case 'Shortlisted':
        return AppColors.royalBlue;
      case 'Interview':
        return AppColors.deepSeaTeal;
      case 'Offered':
        return AppColors.forestGreen;
      case 'Rejected':
        return AppColors.redError;
      case 'Withdrawn':
        return AppColors.slateGreyDark;
      default:
        return AppColors.deepPurple;
    }
  }

  double _progressFor(String status) {
    switch (status) {
      case 'Shortlisted':
        return 0.4;
      case 'Interview':
        return 0.65;
      case 'Offered':
      case 'Rejected':
      case 'Withdrawn':
        return 1;
      default:
        return 0.15;
    }
  }

  void _openSearch() {
    setState(() => _isSearchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _closeSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searchQuery = '';
      _isSearchOpen = false;
    });
  }

  Widget _buildAppBarSearchField() {
    return SizedBox(
      width: MediaQuery.of(context).size.width * 0.56,
      child: TextField(
        controller: _searchController,
        focusNode: _searchFocusNode,
        onChanged: (value) => setState(() => _searchQuery = value),
        style: const TextStyle(
          color: AppColors.darkGrey,
          fontSize: 14,
        ),
        decoration: InputDecoration(
          hintText: 'Search jobs…',
          hintStyle: const TextStyle(
            color: AppColors.mediumGrey,
            fontSize: 13,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: AppColors.deepPurple,
            size: 19,
          ),
          suffixIcon: _searchQuery.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                  icon: const Icon(Icons.close, size: 17),
                ),
          isDense: true,
          filled: true,
          fillColor: Colors.white.withOpacity(0.72),
          contentPadding: const EdgeInsets.symmetric(vertical: 7),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.lightBlueGrey,
      appBar: CustomAppBar(
        title: 'Job Tracker',
        centerTitle: !_isSearchOpen,
        titleWidget: _isSearchOpen ? _buildAppBarSearchField() : null,
        actions: [
          IconButton(
            tooltip: _isSearchOpen ? 'Close search' : 'Search jobs',
            onPressed: _isSearchOpen ? _closeSearch : _openSearch,
            icon: Icon(_isSearchOpen ? Icons.close : Icons.search_rounded),
          ),
          if (_jobs.isNotEmpty)
            IconButton(
              tooltip: 'Add a job',
              onPressed: () => _showJobEditor(),
              icon: const Icon(Icons.add_business_outlined),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add job',
        backgroundColor: AppColors.deepPurple,
        foregroundColor: Colors.white,
        onPressed: () => _showJobEditor(),
        child: const Icon(Icons.add),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              color: AppColors.deepPurple,
              onRefresh: _loadJobs,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: _buildOverview()),
                  SliverToBoxAdapter(child: _buildControls()),
                  _buildJobsSliver(),
                  const SliverToBoxAdapter(child: SizedBox(height: 96)),
                ],
              ),
            ),
    );
  }

  Widget _buildOverview() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 2),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.black.withOpacity(0.045)),
        ),
        child: Row(
          children: [
            _buildMetric(
              value: _jobs.length.toString(),
              label: 'Total',
              icon: Icons.folder_copy_outlined,
              color: AppColors.deepPurple,
            ),
            _summaryDivider,
            _buildMetric(
              value: _activeCount.toString(),
              label: 'Active',
              icon: Icons.trending_up_rounded,
              color: AppColors.royalBlue,
            ),
            _summaryDivider,
            _buildMetric(
              value: _dueSoonCount.toString(),
              label: 'Due soon',
              icon: Icons.notifications_active_outlined,
              color: AppColors.coralSunset,
            ),
            _summaryDivider,
            _buildMetric(
              value: _offerCount.toString(),
              label: 'Offers',
              icon: Icons.emoji_events_outlined,
              color: AppColors.forestGreen,
            ),
          ],
        ),
      ),
    );
  }

  Widget get _summaryDivider => const VerticalDivider(
        width: 1,
        indent: 7,
        endIndent: 7,
        color: Color(0xFFEDEDED),
      );

  Widget _buildMetric({
    required String value,
    required String label,
    required IconData icon,
    required Color color,
  }) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 14),
              const SizedBox(width: 4),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1,
                  fontWeight: FontWeight.w800,
                  color: AppColors.darkGrey,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 9.5, color: AppColors.mediumGrey),
          ),
        ],
      ),
    );
  }

  Widget _buildControls() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.black.withOpacity(0.045)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _filterChip('All'),
                        ..._statuses.map(_filterChip),
                      ],
                    ),
                  ),
                ),
                const VerticalDivider(
                  width: 1,
                  indent: 8,
                  endIndent: 8,
                  color: Color(0xFFEDEDED),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Sort jobs',
                  initialValue: _sortBy,
                  onSelected: (value) => setState(() => _sortBy = value),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.sort_rounded,
                      size: 20, color: AppColors.deepPurple),
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                        value: 'Recent', child: Text('Recently applied')),
                    PopupMenuItem(
                        value: 'Deadline', child: Text('Nearest deadline')),
                    PopupMenuItem(value: 'Name', child: Text('Company name')),
                  ],
                ),
              ],
            ),
          ),
          if (_jobs.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4),
              child: Text(
                '${_visibleJobs.length} of ${_jobs.length} job${_jobs.length == 1 ? '' : 's'}',
                style: const TextStyle(
                  color: AppColors.mediumGrey,
                  fontSize: 10,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _filterChip(String status) {
    final selected = _statusFilter == status;
    final color = status == 'All' ? AppColors.deepPurple : _statusColor(status);
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: FilterChip(
        label: Text(status),
        selected: selected,
        showCheckmark: false,
        selectedColor: color.withOpacity(0.13),
        side: BorderSide(
          color: selected ? color : Colors.black.withOpacity(0.07),
        ),
        labelStyle: TextStyle(
          color: selected ? color : AppColors.mediumGrey,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
        ),
        onSelected: (_) => setState(() => _statusFilter = status),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Widget _buildJobsSliver() {
    if (_jobs.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: _buildEmptyState(),
      );
    }
    if (_visibleJobs.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: _buildNoResultsState(),
      );
    }
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => Padding(
          padding: EdgeInsets.fromLTRB(16, index == 0 ? 4 : 0, 16, 10),
          child: _buildJobCard(_visibleJobs[index]),
        ),
        childCount: _visibleJobs.length,
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                color: AppColors.deepPurple.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.business_center_rounded,
                size: 43,
                color: AppColors.deepPurple,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Build your opportunity board',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: AppColors.darkGrey,
              ),
            ),
            const SizedBox(height: 7),
            const Text(
              'Keep applications, deadlines, notes and files in one calm place. Attach PDFs or images from your device or Google Drive.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: AppColors.mediumGrey,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _showJobEditor(),
              icon: const Icon(Icons.add),
              label: const Text('Add your first job'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoResultsState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search_off_rounded,
                size: 48, color: AppColors.lightGrey),
            const SizedBox(height: 12),
            const Text(
              'No matching jobs',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppColors.darkGrey,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Try another keyword or choose a different status filter.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppColors.mediumGrey),
            ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: () {
                _searchController.clear();
                setState(() {
                  _searchQuery = '';
                  _statusFilter = 'All';
                });
              },
              child: const Text('Clear filters'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildJobCard(Map<String, dynamic> job) {
    final company = job['company']?.toString() ?? '';
    final position = job['position']?.toString() ?? '';
    final applicationDate = job['applicationDate']?.toString() ?? '';
    final deadline = job['deadline']?.toString() ?? '';
    final websiteUrl = job['websiteUrl']?.toString() ?? '';
    final notes = job['notes']?.toString() ?? '';
    final status = job['status']?.toString() ?? 'Applied';
    final attachments = _normaliseAttachments(job);
    final days = _daysUntil(deadline);
    final statusColor = _statusColor(status);
    final deadlineText = days == null
        ? _displayDate(deadline)
        : days < 0
            ? '${days.abs()}d overdue'
            : days == 0
                ? 'Due today'
                : 'Due in ${days}d';
    final deadlineColor = days != null && days <= 7
        ? (days < 0 ? AppColors.redError : AppColors.coralSunset)
        : AppColors.mediumGrey;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: AppColors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.black.withOpacity(0.05)),
      ),
      child: InkWell(
        onTap: () => _showJobEditor(existing: job),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 12, 7, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: statusColor.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.business_center_outlined,
                      size: 19,
                      color: statusColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              flex: 3,
                              child: Text(
                                company,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  height: 1.15,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.darkGrey,
                                ),
                              ),
                            ),
                            if (position.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              const Text(
                                '•',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.lightGrey,
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              flex: 2,
                              child: Text(
                                position,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: statusColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            if (applicationDate.isNotEmpty) ...[
                              Flexible(
                                child: _meta(
                                  Icons.event_available_outlined,
                                  _displayDate(applicationDate),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            _tag(label: status, color: statusColor),
                          ],
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'More actions',
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.more_vert_rounded, size: 20),
                    onSelected: (action) {
                      if (action == 'edit') {
                        _showJobEditor(existing: job);
                      } else if (action == 'status') {
                        _showStatusPicker(job);
                      } else if (action == 'delete') {
                        _confirmDelete(job);
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit details')),
                      PopupMenuItem(
                          value: 'status', child: Text('Change status')),
                      PopupMenuItem(value: 'delete', child: Text('Delete job')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 9),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: _progressFor(status),
                  minHeight: 3,
                  backgroundColor: statusColor.withOpacity(0.1),
                  valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                ),
              ),
              if (deadline.isNotEmpty) ...[
                const SizedBox(height: 9),
                _meta(
                  days != null && days < 0
                      ? Icons.warning_amber_rounded
                      : Icons.alarm_outlined,
                  deadlineText,
                  color: deadlineColor,
                ),
              ],
              if (notes.isNotEmpty) ...[
                const SizedBox(height: 7),
                _detailRow(
                  icon: Icons.notes_outlined,
                  text: notes,
                  maxLines: 3,
                  onTap: () => _showNotesEditor(job),
                ),
              ],
              if (websiteUrl.isNotEmpty) ...[
                const SizedBox(height: 4),
                _detailRow(
                  icon: Icons.language_outlined,
                  text: websiteUrl,
                  color: AppColors.royalBlue,
                  underline: true,
                  onTap: () => _openApplicationWebsite(websiteUrl),
                ),
              ],
              const SizedBox(height: 9),
              _buildAttachmentGrid(
                jobId: job['id'] as String,
                attachments: attachments,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow({
    required IconData icon,
    required String text,
    required VoidCallback onTap,
    Color? color,
    bool underline = false,
    int maxLines = 1,
  }) {
    final rowColor = color ?? AppColors.mediumGrey;
    final multiline = maxLines > 1;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment:
              multiline ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            Padding(
              padding: EdgeInsets.only(top: multiline ? 1 : 0),
              child: Icon(icon, size: 14, color: rowColor),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: rowColor,
                  fontSize: 11,
                  height: multiline ? 1.35 : null,
                  fontWeight: FontWeight.w600,
                  decoration: underline ? TextDecoration.underline : null,
                ),
              ),
            ),
            if (multiline)
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 14,
                  color: rowColor.withOpacity(0.6),
                ),
              )
            else
              Icon(
                Icons.chevron_right_rounded,
                size: 14,
                color: rowColor.withOpacity(0.6),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAttachmentGrid({
    required String jobId,
    required List<Map<String, dynamic>> attachments,
  }) {
    return SizedBox(
      height: 86,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: attachments.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          if (index == attachments.length) {
            return _buildAddAttachmentTile(jobId);
          }
          return _buildAttachmentTile(
            jobId: jobId,
            index: index,
            attachment: attachments[index],
          );
        },
      ),
    );
  }

  Widget _buildAddAttachmentTile(String jobId) {
    return Tooltip(
      message:
          'Attach PDF or images — Google Drive files appear in your device file picker',
      child: SizedBox(
        width: 66,
        child: InkWell(
          onTap: () => _pickAttachments(jobId),
          borderRadius: BorderRadius.circular(12),
          child: Column(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: AppColors.deepPurple.withOpacity(0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.deepPurple.withOpacity(0.3),
                  ),
                ),
                child: const Icon(
                  Icons.add_photo_alternate_outlined,
                  size: 22,
                  color: AppColors.deepPurple,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Add file',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.deepPurple,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAttachmentTile({
    required String jobId,
    required int index,
    required Map<String, dynamic> attachment,
  }) {
    final name = attachment['name']?.toString() ?? 'Attachment';
    final extension = attachment['extension']?.toString() ?? '';
    final color = _attachmentColor(extension);
    return SizedBox(
      width: 66,
      child: Column(
        children: [
          SizedBox(
            width: 64,
            height: 64,
            child: Stack(
              children: [
                Material(
                  color: color.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _openAttachment(attachment),
                    child: _buildAttachmentThumbnail(attachment),
                  ),
                ),
                Positioned(
                  top: 3,
                  right: 3,
                  child: Material(
                    color: Colors.black.withOpacity(0.55),
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => _removeAttachment(jobId, index),
                      child: const Padding(
                        padding: EdgeInsets.all(3),
                        child: Icon(Icons.close, size: 11, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: color,
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAttachmentThumbnail(Map<String, dynamic> attachment) {
    final extension = attachment['extension']?.toString() ?? '';
    final encoded = attachment['base64']?.toString() ?? '';
    if (extension != 'pdf' && encoded.isNotEmpty) {
      try {
        return Image.memory(
          base64Decode(encoded),
          width: 64,
          height: 64,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, __, ___) => _attachmentIconView(extension),
        );
      } catch (_) {
        return _attachmentIconView(extension);
      }
    }
    return _attachmentIconView(extension);
  }

  Widget _attachmentIconView(String extension) {
    final color = _attachmentColor(extension);
    return Center(
      child: Icon(_attachmentIcon(extension), size: 26, color: color),
    );
  }

  IconData _attachmentIcon(String extension) {
    return extension == 'pdf'
        ? Icons.picture_as_pdf_rounded
        : Icons.image_outlined;
  }

  Color _attachmentColor(String extension) {
    return extension == 'pdf' ? AppColors.redError : AppColors.royalBlue;
  }

  Widget _tag({required String label, required Color color, IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon ?? Icons.circle, size: 6, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _meta(IconData icon, String text,
      {Color color = AppColors.mediumGrey}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 3),
        Text(
          text,
          style: TextStyle(
            color: color,
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
