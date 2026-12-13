import 'dart:math';

import 'packet.dart';

const daySeconds = 86400;
const minQuality = 0.7;
const minHours = 4;
const minWeight = 0.6;
const healthWeights = [30, 25, 25, 10, 10];
const sleepWeights = [30, 20, 25, 25];
const fields = [
  'hr',
  'spo2',
  'hrv',
  'skin',
  'movement',
  'breathing',
  'snoring',
];

Json summarize(List<Json> rows) {
  final stats = <String, dynamic>{};
  for (final m in [...fields, 'rest_hr']) {
    final valid = rows.where((r) => r['${m}_count'] > 0).toList();
    if (valid.isEmpty) continue;
    final count = valid.fold<int>(0, (n, r) => n + (r['${m}_count'] as int));
    final sum = valid.fold<double>(
      0,
      (n, r) => n + r['${m}_avg'] * r['${m}_count'],
    );
    stats[m] = {
      'count': count,
      'buckets': valid.length,
      'min': valid.map<num>((r) => r['${m}_min']).reduce(min),
      'max': valid.map<num>((r) => r['${m}_max']).reduce(max),
      'avg': sum / count,
    };
  }
  return {
    'metrics': stats,
    for (final k in ['good', 'total'])
      k: rows.fold<int>(0, (n, r) => n + (r[k] as int)),
  };
}

// Match Python's nearest-even rule at exact binary/decimal half ties.
double _round(num value, int places) {
  final twice = value * (2 << places);
  if (twice == twice.truncate() && twice.toInt().isOdd) {
    final scale = places == 1 ? 10 : 100;
    final lower = (value * scale).floor();
    return (lower.isOdd ? lower + 1 : lower) / scale;
  }
  return double.parse(value.toStringAsFixed(places));
}

Json score(List<Json> rows, {required bool night}) {
  final stats = summarize(rows)['metrics'] as Json;
  double? component(String metric, num target, num slope) {
    final x = stats[metric];
    if (x == null || x['buckets'] < minHours) return null;
    return _round(max(0, 100 - (x['avg'] - target).abs() * slope), 2);
  }

  final observed = rows.where((r) => r['good'] > 0).length;
  final parts = night
      ? <String, num?>{
          'continuity': observed >= minHours
              ? 100 *
                    observed /
                    (rows.last['bucket'] - rows.first['bucket'] + 1)
              : null,
          'stillness': component('movement', 0, 100),
          'snoring': component('snoring', 0, 100),
          'oxygen': component('spo2', 100, 4),
        }
      : <String, num?>{
          'rest_hr': component('rest_hr', 65, 1.5),
          'hrv': component('hrv', 60, 1),
          'oxygen': component('spo2', 100, 4),
          'activity': component('movement', .3, 100),
          'skin': component('skin', 34, 10),
        };
  final weights = night ? sleepWeights : healthWeights;
  var mass = 0;
  double total = 0;
  for (final (i, v) in parts.values.indexed) {
    if (v != null) {
      mass += weights[i];
      total += weights[i] * v;
    }
  }
  final coverage = mass / weights.reduce((a, b) => a + b);
  return {
    'version': 'experimental-1',
    'components': parts,
    'weights': weights,
    'coverage': coverage,
    'value': coverage >= minWeight ? _round(total / mass, 1) : null,
  };
}
