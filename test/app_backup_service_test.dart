import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_qbank/services/app_backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'favoriteNewspapers': <String>['https://a.example.com/'],
      'hiddenNewspapers': '[{"id":"server_x"}]',
      'global_ai_provider': 'openrouter',
      'pinnedTools': true,
      'reading_font_scale': 1.25,
      'job_count': 7,
    });
  });

  test('createBackup includes every preference with its type', () async {
    final json = await AppBackupService.createBackup(
        now: DateTime.parse('2026-12-26T10:00:00'));
    final decoded = jsonDecode(json) as Map<String, dynamic>;

    expect(decoded['format'], AppBackupService.format);
    expect(decoded['version'], AppBackupService.version);
    expect(decoded['createdAt'], '2026-12-26T10:00:00.000');

    final entries = decoded['entries'] as Map<String, dynamic>;
    expect(entries, hasLength(6));
    expect(entries['favoriteNewspapers'], {
      'type': 'stringList',
      'value': ['https://a.example.com/']
    });
    expect(entries['global_ai_provider'],
        {'type': 'string', 'value': 'openrouter'});
    expect(entries['pinnedTools'], {'type': 'bool', 'value': true});
    expect(entries['reading_font_scale'], {'type': 'double', 'value': 1.25});
    expect(entries['job_count'], {'type': 'int', 'value': 7});
  });

  test('restore round-trips all values into empty preferences', () async {
    final backup = await AppBackupService.createBackup();
    SharedPreferences.setMockInitialValues(<String, Object>{});

    final count = await AppBackupService.restore(backup);
    expect(count, 6);

    final prefs = await SharedPreferences.getInstance();
    expect(
        prefs.getStringList('favoriteNewspapers'), ['https://a.example.com/']);
    expect(prefs.getString('hiddenNewspapers'), '[{"id":"server_x"}]');
    expect(prefs.getString('global_ai_provider'), 'openrouter');
    expect(prefs.getBool('pinnedTools'), isTrue);
    expect(prefs.getDouble('reading_font_scale'), 1.25);
    expect(prefs.getInt('job_count'), 7);
  });

  test('restore preserves local keys missing from the backup', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'only_local': 'keep me',
    });
    await AppBackupService.restore(json.encode({
      'format': AppBackupService.format,
      'version': 1,
      'entries': {
        'restored_key': {'type': 'string', 'value': 'new'},
      },
    }));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('only_local'), 'keep me');
    expect(prefs.getString('restored_key'), 'new');
  });

  test('parseBackup rejects invalid files with clear messages', () {
    expect(() => AppBackupService.parseBackup('not json'),
        throwsA(isA<FormatException>()));
    expect(
      () => AppBackupService.parseBackup(json.encode({'format': 'other'})),
      throwsFormatException,
    );
    expect(
      () => AppBackupService.parseBackup(json.encode({
        'format': AppBackupService.format,
        'version': 99,
        'entries': {},
      })),
      throwsFormatException,
    );
    expect(
      () => AppBackupService.parseBackup(json.encode({
        'format': AppBackupService.format,
        'version': 1,
        'entries': {
          'bad': {'type': 'string', 'value': 42},
        },
      })),
      throwsFormatException,
    );
  });
}
