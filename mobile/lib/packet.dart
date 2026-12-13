import 'dart:convert';
import 'dart:math';

typedef Json = Map<String, dynamic>;
const limits = <String, (num, num)>{
  'hr': (1, 300),
  'spo2': (0, 100),
  'hrv': (0, 2000),
  'skin': (-10, 60),
  'movement': (0, 1),
  'breathing': (0, 100),
  'snoring': (0, 1),
  'quality': (0, 1),
};
Json validate(Json p, String source) {
  if (p['source'] != source ||
      p['v'] is! int ||
      p['v'] != 1 ||
      p['id'] is! String ||
      !RegExp(r'^[0-9a-f]{16}$').hasMatch(p['id']) ||
      p['ts'] is! int ||
      p['ts'] < 1577836800 ||
      p['ts'] > DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300 ||
      p['quality'] == null) {
    throw const FormatException('Invalid identity or clock');
  }
  if (p['sleep'] != null &&
      (p['sleep'] is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{1,32}$').hasMatch(p['sleep']))) {
    throw const FormatException('Invalid session');
  }
  for (final key in p.keys) {
    if (const ['id', 'source', 'v', 'ts', 'sleep'].contains(key)) continue;
    final range = limits[key];
    final v = p[key];
    if (range == null ||
        (v != null &&
            (v is! num ||
                !v.isFinite ||
                v < range.$1 ||
                v > range.$2 ||
                (['movement', 'snoring'].contains(key) && v is! int)))) {
      throw FormatException('Invalid $key');
    }
  }
  return p;
}

class Frames {
  Frames([this.source = 'watch']) {
    if (!const ['watch', 'test'].contains(source)) {
      throw ArgumentError('BLE source');
    }
  }
  final String source;
  bool get incomplete => _bytes.isNotEmpty;
  final List<int> _bytes = [];
  int next = 0;
  Json? add(List<int> frame) {
    if (frame.length < 2 || frame.first < 0 || frame.first > 255) {
      reset();
      throw const FormatException('Short fragment');
    }
    final index = frame.first & 127;
    if (index == 0) {
      _bytes.clear();
      next = 0;
    }
    if (index != next++ ||
        frame.first == 127 ||
        _bytes.length + frame.length - 1 > 1024) {
      reset();
      throw const FormatException('Fragment gap');
    }
    _bytes.addAll(frame.skip(1));
    if (frame.first < 128) return null;
    final bytes = List<int>.of(_bytes);
    reset();
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Json) throw const FormatException('Expected a packet');
    return validate(value, source);
  }

  void reset() {
    next = 0;
    _bytes.clear();
  }
}

class Simulator {
  final int seed;
  const Simulator([this.seed = 4]);
  Json sample(int ts, {bool missing = false, bool invalid = false}) {
    final random = Random(ts + seed);
    final day = ts ~/ 86400, asleep = ts % 86400 < 8 * 3600;
    final moving = random.nextInt(asleep ? 12 : 3) == 0;
    return {
      'v': 1,
      'source': 'sim',
      'ts': ts,
      'id': ts.toRadixString(16).padLeft(16, '0'),
      'quality': random.nextInt(17) == 0 ? 0.45 : 0.95,
      'hr': invalid ? -1 : (moving ? 90 : 60) + random.nextInt(16),
      'hrv': 35 + random.nextInt(40),
      'skin': 33 + random.nextDouble() * 2,
      'spo2': missing ? null : 95 + random.nextInt(6),
      'movement': moving ? 1 : 0,
      'breathing': 12 + random.nextInt(6),
      'snoring': asleep && random.nextInt(5) == 0 ? 1 : 0,
      if (asleep) 'sleep': 'night$day',
    };
  }

  List<Json> history(int now, int days) => List.generate(
    days * 24,
    (i) => sample(now - (days * 24 - 1 - i) * 3600, missing: i % 11 == 0),
  );
}
