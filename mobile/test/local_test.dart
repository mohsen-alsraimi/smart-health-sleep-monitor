import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_health_monitor/local_store.dart';
import 'package:smart_health_monitor/local_report.dart';
import 'package:smart_health_monitor/monitor.dart';
import 'package:smart_health_monitor/packet.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final vectors =
      jsonDecode(File('test/fixtures/vectors.json').readAsStringSync()) as Json;
  const day = 1735689600;
  late LocalStore store;
  late Monitor m;
  setUp(() {
    store = LocalStore.synthetic(sqlite3.openInMemory());
    m = Monitor(store)..setup('Demo', 'sim', true);
    store.enroll('sim', 'sim_local', 'internal');
  });
  tearDown(() {
    store.db.close();
    m.dispose();
  });
  test('upgrade v2 backfills totals and preserves source data', () async {
    await m.collect('sim_local', List<Json>.from(vectors['full']['packets']));
    store.db.execute(
      'DROP TRIGGER tally; DROP TABLE totals; PRAGMA user_version=2;',
    );
    final upgraded = LocalStore.synthetic(store.db);
    expect(upgraded.db.userVersion, 3);
    expect(upgraded.db.select('SELECT n FROM totals').single['n'], 5);
    expect(upgraded.pref('name'), 'Demo');
  });
  for (final entry in vectors.entries) {
    test('Python full history and score parity ${entry.key}', () async {
      await m.collect('sim_local', List<Json>.from(entry.value['packets']));
      expect(await m.history(day, day + 86400), entry.value['history']);
    });
  }
  test('rollback, human gate, restart, lock preference, isolation, erase and reset', () async {
    final data = List<Json>.from(vectors['full']['packets']);
    expect(() => m.setup('', 'watch', true), throwsFormatException);
    expect(() => m.setup('', 'sim', false), throwsFormatException);
    await expectLater(
      m.collect('sim_local', [
        ...data,
        {...data.first, 'hr': 72},
      ]),
      throwsFormatException,
    );
    expect(store.db.select('SELECT * FROM measurements'), isEmpty);
    await m.collect('sim_local', data);
    expect(store.db.select('SELECT * FROM sleep_sessions'), hasLength(1));
    await m.theme(true);
    store.set('lock', true);
    final restored = Monitor(store);
    await restored.start();
    expect(restored.locked, isTrue);
    expect(restored.dark, isTrue);
    expect(restored.count, 5);
    restored.dispose();
    await m.close('switch');
    expect(m.count, 0);
    expect((await m.history(day, day + 86400))['health'], isEmpty);
    await m.close('switch');
    expect(m.count, 5);
    await m.close('data');
    for (final t in [
      'devices',
      'measurements',
      'sleep_sessions',
      'scores',
      'reports',
    ]) {
      expect(store.db.select('SELECT * FROM $t'), isEmpty);
    }
    await m.close('me');
    expect(store.pref('consent'), isNull);
  });
  for (final period in ['daily', 'monthly', 'yearly']) {
    for (final n in [0, 1, 5]) {
      test('offline $period PDF / $n packets', () async {
        await m.collect(
          'sim_local',
          List<Json>.from(vectors['full']['packets']).take(n).toList(),
        );
        final bytes = await makeReport(m, period, DateTime.utc(2025));
        expect(ascii.decode(bytes.take(4).toList()), '%PDF');
        expect(
          store.db.select('SELECT bytes FROM reports').single['bytes'],
          bytes.length,
        );
        if (const bool.fromEnvironment('EXPORT_TEST_PDFS')) {
          File('../data/off-$period-$n.pdf').writeAsBytesSync(bytes);
        }
        await m.close('data');
        expect(store.db.select('SELECT * FROM reports'), isEmpty);
      });
    }
  }
}
