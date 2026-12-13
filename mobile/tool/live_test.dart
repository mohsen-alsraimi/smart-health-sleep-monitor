import 'dart:math';
import 'dart:convert';

import 'package:smart_health_monitor/receiver.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_health_monitor/api.dart';
import 'package:smart_health_monitor/packet.dart';

void main() {
  test(
    'BLE test fragments through queue, retry and authenticated SQL storage',
    () async {
      expect(base, startsWith('http://127.0.0.1:'));
      final api = Api();
      final id = DateTime.now().microsecondsSinceEpoch;
      final account = await api.call(
        '/register',
        method: 'POST',
        body: {
          'email': 'bench$id@example.org',
          'password': '${Random.secure().nextDouble()}-$id',
          'consent': true,
          'source': 'test',
        },
      );
      api.token = account['token'];
      try {
        const device = 'test_123456789abcdef';
        final queue = Outbox('test', (_) async {});
        final trial = Trial(device);
        final rx = Receiver('test', trial, (p) => queue.enqueue(device, [p]), (
          bytes,
        ) async {
          expect(ascii.decode(bytes), '0000000000000007');
        }, (_) {});
        final bytes = utf8.encode(
          '{"v":1,"source":"test","id":"0000000000000007","ts":1735689600,"quality":0.95,"hr":67,"spo2":null,"hrv":47,"skin":34.2,"movement":1,"breathing":14,"snoring":0}',
        );
        for (var pass = 0; pass < 2; pass++) {
          for (var i = 0; i < bytes.length; i += 19) {
            await rx.add([
              (i ~/ 19) | (i + 19 >= bytes.length ? 128 : 0),
              ...bytes.skip(i).take(19),
            ]);
          }
          await queue.drain(api);
        }
        expect(trial.duplicates, 1);
        expect(trial.ackWrites, 2);
        final rows = await api.call('/measurements');
        expect(rows, hasLength(1));
        expect(rows.first['source'], 'test');
        expect(rows.first['spo2'], isNull);
      } finally {
        await api.call('/me', method: 'DELETE');
      }
    },
  );
  test('Simulator through HTTP to SQL, history and PDF', () async {
    expect(base, startsWith('http://127.0.0.1:'));
    final api = Api();
    final id = DateTime.now().microsecondsSinceEpoch;
    final account = await api.call(
      '/register',
      method: 'POST',
      body: {
        'email': 'sim$id@example.org',
        'password': '${Random.secure().nextDouble()}-$id',
        'consent': true,
        'source': 'sim',
      },
    );
    api.token = account['token'];
    try {
      final queue = Outbox('sim', (_) async {});
      await queue.enqueue('sim$id', const Simulator().history(1735772400, 1));
      await queue.drain(api);
      expect(queue.items, isEmpty);
      final data = await api.call('/history?start=1735689600&end=1735776000');
      expect(data['total'], 24);
      expect(data['points'].length, 24);
      expect(data['health'][0]['value'], isNotNull);
      expect(data['sleep'][0]['value'], isNotNull);
      for (final period in ['daily', 'monthly', 'yearly']) {
        final bytes = await api.call(
          '/reports/$period?anchor=2025-01-01',
          pdf: true,
        );
        expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      }
    } finally {
      await api.call('/me', method: 'DELETE');
    }
  });
}
