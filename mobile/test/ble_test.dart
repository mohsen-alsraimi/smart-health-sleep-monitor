import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:smart_health_monitor/main.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_health_monitor/api.dart';
import 'package:smart_health_monitor/monitor.dart';
import 'package:smart_health_monitor/packet.dart';
import 'package:smart_health_monitor/receiver.dart';
import 'package:smart_health_monitor/watch.dart';

import 'package:smart_health_monitor/local_store.dart';
import 'package:sqlite3/sqlite3.dart';

const serial = 'test_0123456789abcde';
const sample = <String, dynamic>{
  'v': 1,
  'source': 'test',
  'id': '0000000000000001',
  'ts': 1735689600,
  'quality': 0.95,
  'hr': 61,
  'spo2': null,
  'hrv': 41,
  'skin': 34.2,
  'movement': 1,
  'breathing': 14,
  'snoring': 0,
};
List<List<int>> frames(Json data) {
  final bytes = utf8.encode(jsonEncode(data));
  return [
    for (int i = 0; i < bytes.length; i += 19)
      [
        (i ~/ 19) | (i + 19 >= bytes.length ? 128 : 0),
        ...bytes.skip(i).take(19),
      ],
  ];
}

Future<void> send(Receiver rx, Json packet) async {
  for (final f in frames(packet)) {
    await rx.add(f);
  }
}

void main() {
  testWidgets(
    'bench user can open diagnostics and view packet and local counters',
    (tester) async {
      final m = Monitor(LocalStore.synthetic(sqlite3.openInMemory()))
        ..loading = false
        ..setup('Demo', 'test', true);
      addTearDown(m.local.db.close);
      m.watch.trial = Trial(serial)..accepted(sample);
      await tester.pumpWidget(Atlas(m));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Watch & storage'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('BLE diagnostics'));
      await tester.pumpAndSettle();
      expect(find.text('Scan for watches'), findsOneWidget);
      expect(find.text('Unique packets stored'), findsOneWidget);
      expect(find.text('Saved · all devices'), findsOneWidget);
      expect(find.text('Last valid packet'), findsOneWidget);
      expect(find.textContaining('"source":"test"'), findsOneWidget);
    },
  );
  test('ESP32 and app agree on all four UUIDs', () {
    final code = File(
      '../firmware/PlatformIO/Projects/ble-integration-test/src/main.cpp',
    ).readAsStringSync();
    for (var n = 0; n <= 3; n++) {
      expect(code, contains(Watch.uuid(n).toString().toLowerCase()));
    }
  });
  test(
    'incomplete, expired and reordered fragments restart without ACK',
    () async {
      final trial = Trial(serial);
      var ack = 0;
      final rx = Receiver('test', trial, (_) async {}, (_) async {
        ack++;
      }, (_) {});
      final parts = frames(sample);
      await rx.add(parts.first);
      rx.expire();
      await rx.add(parts.first);
      await rx.add(parts[2]);
      await rx.add(parts.first);
      await rx.add(parts.first);
      rx.expire();
      expect(trial.incomplete, 3);
      expect(trial.invalid, 1);
      expect(ack, 0);
      await send(rx, sample);
      expect(ack, 1);
      expect(trial.last!['spo2'], isNull);
      rx.close();
    },
  );
  test(
    'never ACK failed persistence, retry lost ACK without storing twice',
    () async {
      final trial = Trial(serial);
      var saves = 0, writes = 0;
      final rx = Receiver(
        'test',
        trial,
        (_) async {
          saves++;
          if (saves == 1) throw ApiError('Storage full');
        },
        (bytes) async {
          expect(ascii.decode(bytes), sample['id']);
          expect(saves, 2);
          writes++;
          if (writes == 1) throw ApiError('Link lost');
        },
        (_) {},
      );
      await send(rx, sample);
      expect(writes, 0);
      expect(trial.unique, 0);
      await send(rx, sample);
      expect(trial.ackWrites, 0);
      await send(rx, sample);
      expect(trial.unique, 1);
      expect(trial.duplicates, 1);
      expect(trial.ackWrites, 1);
      await send(rx, {...sample, 'hr': 75});
      expect(trial.invalid, 1);
      expect(writes, 2);
    },
  );
  test('stale callback after disconnect cannot ACK a new connection', () async {
    final gate = Completer<void>(), started = Completer<void>();
    final trial = Trial(serial);
    final rx = Receiver(
      'test',
      trial,
      (_) async {
        started.complete();
        await gate.future;
      },
      (_) async {
        fail('stale ACK');
      },
      (_) {},
    );
    final sending = send(rx, sample);
    await started.future;
    rx.close();
    gate.complete();
    await sending;
    expect(trial.ackWrites, 0);
  });
  test('reject malformed bytes, overflow, wrong provenance, raw and invalid vitals', () async {
    final t = Trial(serial);
    final rx = Receiver(
      'test',
      t,
      (_) async {
        fail('invalid store');
      },
      (_) async {
        fail('invalid ACK');
      },
      (_) {},
    );
    for (final patch in [
      {'source': 'watch'},
      {'source': 'sim'},
      {'id': 'bad'},
      {'hr': -5},
      {'spo2': 101},
      {'ir': 50000},
      {'soundDb': 44},
      {'bmeTemp': 26},
      {'ts': 9999999999},
      {'v': 2},
    ]) {
      await send(rx, {...sample, ...patch});
    }
    await rx.add([128, 255]);
    await rx.add([128, ...List.filled(1025, 32)]);
    expect(t.invalid, 12);
    expect(t.unique, 0);
  });
  test('PDR uses distinct IDs within declared transmitted window only', () {
    final t = Trial(serial);
    for (final id in [
      'fffffffffffffff1',
      'fffffffffffffff3',
      'fffffffffffffff6',
    ]) {
      t.accepted({...sample, 'id': id});
    }
    expect(t.pdr, isNull);
    expect(t.missing, BigInt.from(3));
    t.range('fffffffffffffff0', '4');
    expect(t.matched, 2);
    expect(t.pdr, 50);
    expect(t.missing, BigInt.two);
  });
  test('Windows fragments commit before ACK and replay safely after reconnect and database reopen', () async {
    final temp = Directory.systemTemp.createTempSync();
    final path = '${temp.path}/synthetic.db';
    final fragments = jsonDecode(
      File('test/fixtures/windows.json').readAsStringSync(),
    ) as List;
    for (var attempt = 0; attempt < 2; attempt++) {
      final local = LocalStore.synthetic(sqlite3.open(path));
      final m = Monitor(local)..setup('Demo', 'test', true);
      local.enroll('test', serial, 'bond1');
      expect(
        () => local.enroll('test', serial, 'bond2'),
        throwsFormatException,
      );
      var writes = 0;
      final trial = Trial(serial);
      final rx = Receiver('test', trial, (p) => m.collect(serial, [p]), (
        ack,
      ) async {
        final reader = sqlite3.open(path);
        expect(
          reader.select('SELECT id FROM measurements').single['id'],
          ascii.decode(ack),
        );
        reader.close();
        writes++;
      }, (_) {});
      for (final f in fragments) {
        await rx.add(List<int>.from(f));
      }
      expect(m.latest, sample);
      await send(rx, sample);
      await send(rx, {...sample, 'hr': 70});
      expect(writes, 2);
      expect(trial.invalid, 1);
      expect(m.count, 1);
      rx.close();
      local.db.close();
    }
    temp.deleteSync(recursive: true);
  });
}
