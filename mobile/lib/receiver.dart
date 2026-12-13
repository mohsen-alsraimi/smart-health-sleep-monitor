import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'packet.dart';

/// One diagnostic run per peripheral, retained across link retries.
class Trial {
  final String device;
  Trial(this.device);
  final Map<String, Json> seen = {};
  final Set<String> acknowledged = {};
  int invalid = 0, duplicates = 0, incomplete = 0, ackWrites = 0;
  Json? last;
  BigInt? first, low, high;
  int? count;
  int get unique => seen.length;
  BigInt value(String id) => BigInt.parse(id, radix: 16);
  void accepted(Json p) {
    final id = p['id'] as String;
    final n = value(id);
    if (low == null || n < low!) low = n;
    if (high == null || n > high!) high = n;
    seen[id] = p;
    last = p;
  }

  void range(String id, String length) {
    final n = int.tryParse(length);
    if (!RegExp(r'^[0-9a-fA-F]{16}$').hasMatch(id) ||
        n == null ||
        n <= 0 ||
        n > 10000000 ||
        value(id) + BigInt.from(n) > BigInt.one << 64) {
      throw const FormatException(
        'Use 16 hex digits and a positive count up to 10,000,000.',
      );
    }
    first = value(id);
    count = n;
  }

  int get matched => first == null
      ? unique
      : seen.keys.where((id) {
          final delta = value(id) - first!;
          return delta >= BigInt.zero && delta < BigInt.from(count!);
        }).length;
  BigInt get missing => count != null
      ? BigInt.from(count! - matched)
      : low == null
      ? BigInt.zero
      : high! - low! + BigInt.one - BigInt.from(unique);
  double? get pdr => count == null ? null : 100 * matched / count!;
}

class Receiver {
  final Frames frames;
  final Trial trial;
  final Future<void> Function(Json) persist;
  final Future<void> Function(List<int>) writeAck;
  final void Function(String) update;
  final Duration timeout;
  Receiver(
    String source,
    this.trial,
    this.persist,
    this.writeAck,
    this.update, {
    this.timeout = const Duration(seconds: 3),
  }) : frames = Frames(source);
  Timer? _expiry;
  bool _closed = false;
  Future<void> _pending = Future.value();
  void expire() {
    _expiry?.cancel();
    if (frames.incomplete) {
      trial.incomplete++;
      frames.reset();
      if (!_closed) update('Incomplete packet · awaiting retry');
    }
  }

  void close() {
    _closed = true;
    expire();
  }

  Future<void> add(List<int> bytes) {
    if (_closed) return Future.value();
    _expiry?.cancel();
    if (bytes.isNotEmpty && (bytes.first & 127) == 0) expire();
    try {
      final packet = frames.add(bytes);
      if (packet == null) {
        _expiry = Timer(timeout, expire);
        return Future.value();
      }
      _pending = _pending.then((_) => _deliver(packet));
      return _pending;
    } on FormatException {
      frames.reset();
      trial.invalid++;
      update('Rejected invalid packet');
      return Future.value();
    }
  }

  Future<void> _deliver(Json packet) async {
    if (_closed) return;
    final String id = packet['id'];
    final prior = trial.seen[id];
    try {
      if (prior != null) {
        if (!mapEquals(prior, packet)) {
          throw const FormatException('ID conflict');
        }
        trial.duplicates++;
      } else {
        await persist(packet);
        trial.accepted(packet);
      }
      if (_closed) return;
      await writeAck(ascii.encode(id));
      trial.acknowledged.add(id);
      trial.ackWrites++;
      if (!_closed) update('Connected');
    } on FormatException {
      trial.invalid++;
      if (!_closed) update('Rejected conflicting ID');
    } catch (_) {
      if (!_closed) update('Storage or ACK failed · waiting for retry');
    }
  }
}
