import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_health_monitor/main.dart';
import 'package:smart_health_monitor/monitor.dart';
import 'package:smart_health_monitor/packet.dart';
import 'package:smart_health_monitor/api.dart';

import 'package:smart_health_monitor/local_store.dart';
import 'package:sqlite3/sqlite3.dart';

class FakeApi extends Api {
  bool offline = false;
  @override
  Future<dynamic> call(
    String path, {
    String method = 'GET',
    Json? body,
    bool pdf = false,
  }) async {
    if (offline) throw ApiError('offline');
    if (path.endsWith('/sync')) {
      return {
        'ack': [for (final p in body!['packets']) p['id']],
      };
    }
    return {'metrics': {}, 'points': []};
  }
}

void main() {
  final p = const Simulator().sample(1735689600);
  test('BLE splits UTF-8, rejects out of order frames, raw PPG and simulated packets', () {
    final frames = Frames();
    final bytes = utf8.encode(jsonEncode({...p, 'source': 'watch'}));
    expect(frames.add([0, ...bytes.take(15)]), isNull);
    expect(frames.add([129, ...bytes.skip(15)])!['id'], p['id']);
    expect(() => frames.add([130, 1]), throwsFormatException);
    expect(
      () => frames.add([128, ...utf8.encode(jsonEncode(p))]),
      throwsFormatException,
    );
    expect(() => validate({...p, 'ir': 1}, 'sim'), throwsFormatException);
    expect(() => validate({...p, 'hr': -1}, 'sim'), throwsFormatException);
  });
  test('deterministic simulator has night windows, missing values and invalid mode', () {
    const sim = Simulator();
    expect(sim.history(1735689600, 1), sim.history(1735689600, 1));
    expect(p['sleep'], isNotNull);
    expect(sim.sample(1735689600, missing: true)['spo2'], isNull);
    expect(
      () => validate(sim.sample(1735689600, invalid: true), 'sim'),
      throwsFormatException,
    );
  });
  test(
    'offline outbox survives restart, deduplicates and drains only on ack',
    () async {
      List<Json> disk = [];
      Future<void> write(List<Json> v) async {
        disk = v;
      }

      final q = Outbox('sim', write);
      await Future.wait([
        q.enqueue('watch001', [p]),
        q.enqueue('watch001', [p]),
      ]);
      expect(disk, hasLength(1));
      final api = FakeApi()..offline = true;
      await expectLater(q.drain(api), throwsA(isA<ApiError>()));
      final restored = Outbox('sim', write, disk);
      api.offline = false;
      await restored.drain(api);
      expect(disk, isEmpty);
      await expectLater(
        restored.enqueue('watch001', [
          {...p, 'source': 'watch'},
        ]),
        throwsFormatException,
      );
    },
  );
  testWidgets('splash, consent and direct dashboard', (t) async {
    final m = Monitor(LocalStore.synthetic(sqlite3.openInMemory()));
    addTearDown(m.local.db.close);
    addTearDown(m.dispose);
    await t.pumpWidget(Atlas(m));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await m.start();
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await t.ensureVisible(find.byType(Checkbox));
    await t.tap(find.byType(Checkbox));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Open dashboard'));
    await t.pumpAndSettle();
    await t.tap(find.text('Open dashboard'));
    await t.pumpAndSettle();
    expect(find.text('No readings yet'), findsOneWidget);
    expect(m.bench, isTrue);
  });
  testWidgets('simulated home, missing quality, navigation and privacy', (
    t,
  ) async {
    final m = Monitor(LocalStore.synthetic(sqlite3.openInMemory()))
      ..loading = false
      ..setup('Demo', 'sim', true);
    addTearDown(m.local.db.close);
    await t.pumpWidget(Atlas(m));
    await t.pumpAndSettle();
    expect(find.text('No readings yet'), findsOneWidget);
    m.latest = {...p, 'quality': .1};
    m.notice('low');
    await t.pumpAndSettle();
    expect(find.textContaining('Low quality'), findsOneWidget);
    for (final x in {
      'Sleep': 'Sleep observations',
      'History': 'No reliable readings',
      'Reports': 'View PDF',
      'Settings': 'Privacy & data',
    }.entries) {
      await t.tap(find.text(x.key).last);
      await t.pumpAndSettle();
      expect(find.textContaining(x.value), findsWidgets);
    }
    await t.tap(find.text('Privacy & data'));
    await t.pumpAndSettle();
    expect(find.text('Delete local profile'), findsOneWidget);
  });
}
