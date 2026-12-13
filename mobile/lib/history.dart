import 'dart:math';

import 'package:flutter/material.dart';

import 'monitor.dart';
import 'packet.dart';

const metrics = <String, (String, String, IconData, Color)>{
  'hr': ('Heart rate', 'BPM', Icons.favorite_rounded, Color(0xffe25f72)),
  'spo2': ('Blood oxygen', '%', Icons.water_drop_rounded, Color(0xff508ce0)),
  'hrv': ('HRV', 'ms', Icons.monitor_heart_outlined, Color(0xff956bd6)),
  'skin': ('Skin temperature', '°C', Icons.thermostat, Color(0xffdf8031)),
  'movement': ('Activity', '', Icons.directions_walk, Color(0xff15a585)),
  'breathing': ('Breathing', '/min', Icons.air, Color(0xff2298ac)),
  'snoring': ('Snoring', '', Icons.graphic_eq, Color(0xff747dd6)),
};
String number(dynamic v) =>
    v == null ? '—' : (v as num).toStringAsFixed(v % 1 == 0 ? 0 : 2);
String reading(String key, dynamic v) {
  if (v == null) return '—';
  if (key == 'movement') return v == 0 ? 'Resting' : 'Moving';
  if (key == 'snoring') return v == 0 ? 'None' : 'Detected';
  return number(v);
}

class History extends StatefulWidget {
  final Monitor model;
  final String initial;
  const History(this.model, {this.initial = 'hr', super.key});
  @override
  State<History> createState() => _HistoryState();
}

class _HistoryState extends State<History> {
  late String keyName = widget.initial;
  DateTime start = today.subtract(const Duration(days: 6)), end = today;
  String range = 'Week';
  int? selected;
  late Future<dynamic> future = fetch();
  late int revision = widget.model.revision;
  @override
  void didUpdateWidget(History oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (revision != widget.model.revision) {
      revision = widget.model.revision;
      selected = null;
      future = fetch();
    }
  }

  Future<dynamic> fetch() =>
      widget.model.history(epoch(start), epoch(end) + 86400);
  Future<void> choose(String value) async {
    if (value == 'Custom') {
      final dates = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime.now(),
      );
      if (dates == null || !mounted) return;
      start = DateTime.utc(
        dates.start.year,
        dates.start.month,
        dates.start.day,
      );
      end = DateTime.utc(dates.end.year, dates.end.month, dates.end.day);
    } else {
      end = today;
      start = end.subtract(
        Duration(
          days: const {'Day': 0, 'Week': 6, 'Month': 29, 'Year': 364}[value]!,
        ),
      );
    }
    setState(() {
      range = value;
      selected = null;
      future = fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    final metric = metrics[keyName]!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: keyName,
          items: [
            for (final item in metrics.entries)
              DropdownMenuItem(value: item.key, child: Text(item.value.$1)),
          ],
          onChanged: (v) => setState(() {
            keyName = v!;
            selected = null;
          }),
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final v in ['Day', 'Week', 'Month', 'Year', 'Custom'])
              ChoiceChip(
                label: Text(v),
                selected: range == v,
                showCheckmark: false,
                onSelected: (_) => choose(v),
              ),
          ],
        ),
        Text('${date(start)}   –   ${date(end)}  UTC'),
        const SizedBox(height: 16),
        FutureBuilder(
          future: future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snap.hasError) {
              return TextButton(
                onPressed: () => setState(() => future = fetch()),
                child: Text('${explain(snap.error!)} · Retry'),
              );
            }
            final Json data = snap.data;
            final Json? stats = data['metrics'][keyName];
            final points = (data['points'] as List)
                .where((p) => p[keyName] != null)
                .toList();
            if (stats == null) {
              return const Card(
                child: Padding(
                  padding: EdgeInsets.all(26),
                  child: Text(
                    'No reliable readings in this period. Connect your watch or change the date range.',
                  ),
                ),
              );
            }
            final active = selected ?? points.length - 1;
            final selectedPoint = points[active];
            final width = data['width'] as int;
            final expected = data['expected'] as int;
            final values = {
              for (final p in points)
                ((p['ts'] as int) - epoch(start)) ~/ width: (p[keyName] as num)
                    .toDouble(),
            };
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${timestamp(selectedPoint['ts'])}  ·  ${width ~/ 3600} h mean',
                    ),
                    Text(
                      '${number(selectedPoint[keyName])} ${metric.$2}',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    if (['movement', 'snoring'].contains(keyName))
                      const Text('Fraction of readings marked positive (0–1)'),
                    const SizedBox(height: 22),
                    LayoutBuilder(
                      builder: (_, box) {
                        void select(double x) {
                          final target = x / box.maxWidth * (expected - 1);
                          final keys = values.keys.toList();
                          final nearest = keys.reduce(
                            (a, b) =>
                                (a - target).abs() < (b - target).abs() ? a : b,
                          );
                          setState(() => selected = keys.indexOf(nearest));
                        }

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) => select(d.localPosition.dx),
                          onHorizontalDragUpdate: (d) =>
                              select(d.localPosition.dx),
                          child: CustomPaint(
                            size: Size(box.maxWidth, 170),
                            painter: Trend(
                              values,
                              expected,
                              metric.$4,
                              values.keys.elementAt(active),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    const Text('Drag across the chart to inspect a reading.'),
                    const Divider(height: 32),
                    Wrap(
                      spacing: 28,
                      children: [
                        for (final item in {
                          'min': 'Min',
                          'avg': 'Average',
                          'max': 'Max',
                        }.entries)
                          Column(
                            children: [
                              Text(item.value),
                              Text(
                                number(stats[item.key]),
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ],
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    LinearProgressIndicator(
                      value: stats['buckets'] / expected,
                      color: metric.$4,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "${stats['buckets']} of $expected bins covered • ${stats['count']} readings",
                    ),
                    Text(
                      "${data['good']} / ${data['total']} packets passed quality ≥ ${data['quality']}",
                    ),
                    for (final k in ['health', 'sleep']) ...[
                      const Divider(),
                      Text(
                        '${k == 'health' ? 'Health' : 'Sleep'} · daily experimental scores',
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final s in (data[k] as List).reversed.take(7))
                            Text(
                              "${timestamp(s['day']).substring(5, 10)}  ${number(s['value'])}",
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class Trend extends CustomPainter {
  final Map<int, double> values;
  final int count, active;
  final Color color;
  Trend(this.values, this.count, this.color, this.active);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..strokeWidth = 1
      ..color = color.withValues(alpha: .18);
    for (var i = 0; i <= 4; i++) {
      final y = i * size.height / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    final low = values.values.reduce(min), high = values.values.reduce(max);
    Offset? last;
    int? previous;
    for (final e in values.entries) {
      final p = Offset(
        e.key * size.width / max(1, count - 1),
        high == low
            ? size.height / 2
            : size.height * (.94 - .88 * (e.value - low) / (high - low)),
      );
      paint
        ..color = color
        ..strokeWidth = 2.5;
      if (last != null && previous == e.key - 1) {
        canvas.drawLine(last, p, paint);
      }
      canvas.drawCircle(p, active == e.key ? 5 : 2, paint);
      if (active == e.key) {
        paint.color = color.withValues(alpha: .2);
        canvas.drawCircle(p, 12, paint);
      }
      last = p;
      previous = e.key;
    }
  }

  @override
  bool shouldRepaint(Trend old) => true;
}
