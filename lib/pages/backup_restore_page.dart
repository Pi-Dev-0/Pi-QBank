import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';

import '../constants/app_colors.dart';
import '../services/app_backup_service.dart';
import '../widgets/custom_app_bar.dart';
import '../widgets/loading_widget.dart';

/// Universal backup point for all Pi-QBank app data stored in SharedPreferences.
///
/// Export writes a versioned JSON file the user can keep or share; Import reads
/// such a file and restores every saved setting, favorite, hidden source,
/// credential, and local record on this device.
class BackupRestorePage extends StatefulWidget {
  const BackupRestorePage({super.key});

  @override
  State<BackupRestorePage> createState() => _BackupRestorePageState();
}

class _BackupRestorePageState extends State<BackupRestorePage> {
  static const _lastBackupKey = 'last_universal_backup_at';

  int? _entryCount;
  DateTime? _lastBackupAt;
  bool _busy = false;
  String? _status;
  String? _error;

  static final _dateFormat = DateFormat('dd MMM yyyy, h:mm a');

  static String _fileName(DateTime now) {
    final stamp =
        '${now.year}${_two(now.month)}${_two(now.day)}_${_two(now.hour)}${_two(now.minute)}';
    return 'pi_qbank_backup_$stamp.json';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    final entries = await AppBackupService.readEntries();
    final prefs = await SharedPreferences.getInstance();
    final lastRaw = prefs.getString(_lastBackupKey);
    if (!mounted) return;
    setState(() {
      _entryCount = entries.length;
      _lastBackupAt = lastRaw == null ? null : DateTime.tryParse(lastRaw);
    });
  }

  Future<void> _rememberBackup(DateTime now) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastBackupKey, now.toIso8601String());
    if (mounted) setState(() => _lastBackupAt = now);
  }

  Future<void> _export({required bool share}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });

    try {
      final now = DateTime.now();
      final entries = await AppBackupService.readEntries();
      final contents = AppBackupService.encodeBackup(entries, now: now);
      final fileName = _fileName(now);
      final bytes = Uint8List.fromList(utf8.encode(contents));

      if (share) {
        final dir = await getTemporaryDirectory();
        final path = '${dir.path}/$fileName';
        await File(path).writeAsBytes(bytes);
        await Share.shareXFiles(
          [XFile(path)],
          subject: 'Pi-QBank Universal Backup',
          text: 'Pi-QBank backup created ${_dateFormat.format(now)}',
        );
        await _rememberBackup(now);
        if (mounted) {
          setState(() {
            _status = 'Backup shared (${entries.length} saved setting(s)).';
          });
        }
        return;
      }

      // Let the user pick a real destination on every platform (mobile SAF
      // receives the bytes directly, desktop gets a path we write to).
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Save Pi-QBank backup',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: (Platform.isAndroid || Platform.isIOS) ? bytes : null,
      );
      if (savedPath == null) {
        if (mounted) {
          setState(() => _status = 'Backup export cancelled.');
        }
        return;
      }
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(savedPath).writeAsBytes(bytes);
      }
      await _rememberBackup(now);
      if (mounted) {
        setState(() {
          _status = 'Backup saved (${entries.length} saved setting(s)).';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not export backup: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() {
      _error = null;
      _status = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      final contents = picked.bytes != null
          ? utf8.decode(picked.bytes!)
          : (picked.path == null
              ? null
              : await File(picked.path!).readAsString());
      if (contents == null) {
        if (mounted) {
          setState(() => _error = 'Could not read the selected file.');
        }
        return;
      }

      final entries = AppBackupService.parseBackup(contents);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('Restore backup?'),
          content: Text(
            'This will restore ${entries.length} saved setting(s) from '
            '"${picked.name}". Matching data on this device will be replaced.\n\n'
            'Backups may contain your API keys — only restore files you trust.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Restore'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      setState(() => _busy = true);
      final restored = await AppBackupService.restoreEntries(entries);
      await _loadSummary();
      if (!mounted) return;
      setState(() => _status = 'Restored $restored saved setting(s). '
          'Reopen other pages to see the restored data.');
    } on FormatException catch (e) {
      if (mounted) {
        setState(() => _error = e.message.startsWith('Not a valid JSON')
            ? 'That file is not a valid Pi-QBank backup (unreadable JSON).'
            : e.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not restore backup: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.lightBlueGrey,
      appBar: const CustomAppBar(
        title: 'Backup & Restore',
        showNotification: false,
      ),
      body: _busy
          ? const LoadingWidget(loadingText: 'Working on your backup…')
          : SafeArea(
              child: RefreshIndicator(
                color: AppColors.deepPurple,
                onRefresh: _loadSummary,
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    _summaryCard(),
                    const SizedBox(height: 18),
                    _actionCard(
                      icon: Icons.backup_rounded,
                      color: AppColors.deepPurple,
                      title: 'Export backup',
                      subtitle:
                          'Save a portable JSON snapshot of all app data and settings.',
                      buttons: [
                        FilledButton.icon(
                          onPressed: () => _export(share: false),
                          icon: const Icon(Icons.save_alt_rounded, size: 18),
                          label: const Text('Save to device'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _export(share: true),
                          icon: const Icon(Icons.share_rounded, size: 18),
                          label: const Text('Share'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _actionCard(
                      icon: Icons.restore_page_rounded,
                      color: AppColors.tealAccent,
                      title: 'Import backup',
                      subtitle:
                          'Restore favorites, hidden sources, AI settings, notes, '
                          'jobs and more from a Pi-QBank backup file.',
                      buttons: [
                        FilledButton.icon(
                          onPressed: _import,
                          icon: const Icon(Icons.upload_file_rounded, size: 18),
                          label: const Text('Choose backup file'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _privacyNote(),
                    if (_status != null) ...[
                      const SizedBox(height: 14),
                      _messageBanner(_status!, Colors.green.shade700,
                          Icons.check_circle_outline_rounded),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      _messageBanner(_error!, Colors.red.shade700,
                          Icons.error_outline_rounded),
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  Widget _summaryCard() {
    final lastText = _lastBackupAt == null
        ? 'No backup exported yet on this device'
        : 'Last exported ${_dateFormat.format(_lastBackupAt!)}';
    return Card(
      color: AppColors.white,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.deepPurple.withAlpha(26),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.cloud_done_rounded,
                      color: AppColors.deepPurple, size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Universal backup point',
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppColors.darkGrey),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'One file for all your Pi-QBank data',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.mediumGrey),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              _entryCount == null
                  ? 'Reading saved data…'
                  : '$_entryCount saved setting(s) ready to back up',
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.darkGrey),
            ),
            const SizedBox(height: 4),
            Text(
              lastText,
              style:
                  const TextStyle(fontSize: 11.5, color: AppColors.mediumGrey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _privacyNote() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.shade300),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_outline_rounded,
              size: 20, color: Colors.amber.shade800),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Your backup includes saved API keys and personal data. Keep the '
              'file private and only import backups you trust. Exported files '
              'can be restored on any device running Pi-QBank.',
              style: TextStyle(fontSize: 12, color: Color(0xFF78350F)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionCard({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required List<Widget> buttons,
  }) {
    return Card(
      color: AppColors.white,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppColors.darkGrey),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: const TextStyle(
                  fontSize: 12.5, height: 1.4, color: AppColors.mediumGrey),
            ),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 8, children: buttons),
          ],
        ),
      ),
    );
  }

  Widget _messageBanner(String text, Color color, IconData icon) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withAlpha(100)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12.5, color: color)),
          ),
          IconButton(
            icon: Icon(Icons.close_rounded, size: 18, color: color),
            tooltip: 'Dismiss',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onPressed: () => setState(() {
              _status = null;
              _error = null;
            }),
          ),
        ],
      ),
    );
  }
}
