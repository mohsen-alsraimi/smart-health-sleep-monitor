import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_health_monitor/api.dart';
import 'package:smart_health_monitor/history.dart';
import 'package:smart_health_monitor/monitor.dart';
import 'package:smart_health_monitor/packet.dart';

class ChartModel extends Monitor {
  @override
  Future<Json> history(int start, int end) async {
    return {
      'metrics': {
        'hr': {'count': 2, 'min': 62, 'max': 73, 'avg': 67.5, 'buckets': 2},
      },
      'points': [
        {'ts': start, 'hr': 62},
        {'ts': start + 3600, 'hr': 73},
      ],
      'width': 3600,
      'expected': 168,
      'good': 2,
      'total': 3,
      'quality': 0.7,
      'health': [],
      'sleep': [],
    };
  }
}

void main() {
  testWidgets('narrow chart, quality, selection and metric gaps', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: History(ChartModel())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('2 of 168'), findsOneWidget);
    expect(find.text('73 BPM'), findsOneWidget);
    final chart = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is Trend,
    );
    await tester.tapAt(tester.getTopLeft(chart) + const Offset(0.5, 30));
    await tester.pumpAndSettle();
    expect(find.text('62 BPM'), findsOneWidget);
    await tester.tap(find.text('Heart rate').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blood oxygen').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('No reliable readings'), findsOneWidget);
  });
  test(
    'partial acknowledgement and failed durable write never discard data',
    () async {
      final packets = const Simulator().history(1735689600, 1);
      final queue = Outbox('sim', (_) async {});
      await queue.enqueue('sim-device', packets);
      await expectLater(queue.drain(PartialApi()), throwsA(isA<ApiError>()));
      expect(queue.items, hasLength(24));
      final failing = Outbox('sim', (_) async {
        throw ApiError('full');
      });
      await expectLater(
        failing.enqueue('sim-device', packets),
        throwsA(isA<ApiError>()),
      );
      expect(failing.items, isEmpty);
    },
  );
}

class PartialApi extends Api {
  @override
  Future<dynamic> call(
    String path, {
    String method = 'GET',
    Json? body,
    bool pdf = false,
  }) async => {'ack': []};
}
