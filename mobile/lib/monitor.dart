import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:local_auth/local_auth.dart';

import 'local_store.dart';
import 'scoring.dart';
import 'packet.dart';
import 'watch.dart';

int epoch(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
DateTime get today => DateTime.now().toUtc().copyWith(
  hour: 0,
  minute: 0,
  second: 0,
  millisecond: 0,
  microsecond: 0,
);
String date(DateTime d) => d.toIso8601String().substring(0, 10);
String timestamp(int? ts) => ts == null
    ? 'Never'
    : DateTime.fromMillisecondsSinceEpoch(
        ts * 1000,
        isUtc: true,
      ).toString().substring(0, 19);
String explain(Object e) => switch (e) {
  FormatException() => e.message,
  _ => 'Local operation failed. Check storage and device permissions.',
};

class Monitor extends ChangeNotifier {
  Monitor([LocalStore? store]) {
    if (store != null) {
      local = store;
      ready = true;
    }
  }
  late final LocalStore local;
  bool ready = false, locked = false, protected = false, authenticating = false;
  int count = 0, revision = 0;
  String get source => user!['source'];
  AppLifecycleListener? lifecycle;
  Json? user, latest, summary;
  List devices = [];
  String status = 'Disconnected', error = '';
  bool loading = true, dark = false, interrupt = false, missing = false;
  int seconds = 10, ticks = 0;
  Timer? timer, sim;
  final simulator = const Simulator();
  final notices = <String>[];
  bool get simulated => user?['source'] == 'sim';
  bool get bench => user?['source'] == 'test';
  String get origin => simulated
      ? 'SIMULATED DATA'
      : bench
      ? 'BLE TEST · SYNTHETIC'
      : 'WATCH DATA';
  bool get streaming => sim?.isActive ?? false;
  bool closing = false;
  late final watch = Watch(
    (s) {
      status = s;
      notifyListeners();
    },
    (device, p) => collect(device, [p]),
    () => user!['source'],
    authorizeDevice,
  );
  Future<void> authorizeDevice(String id) async {
    if (closing || !bench || watch.address == null) {
      throw const FormatException('BLE unavailable');
    }
    local.enroll(source, id, watch.address!);
    refresh();
  }

  void notice(String s) {
    if (notices.firstOrNull != s) notices.insert(0, s);
    if (notices.length > 30) notices.removeLast();
    notifyListeners();
  }

  Future<void> start() async {
    try {
      if (!ready) local = await LocalStore.open();
      ready = true;
      dark = local.pref('dark') ?? false;
      locked = protected = local.pref('lock') ?? false;
      lifecycle ??= AppLifecycleListener(
        onPause: () {
          if (protected && !authenticating) {
            locked = true;
            notifyListeners();
          }
        },
        onResume: () {
          if (user != null && !locked) refresh();
        },
      );
      if (local.pref('consent') == true) restore();
    } catch (_) {
      error = 'Cannot open encrypted storage. Unlock your phone and retry.';
      ready = false;
      user = null;
    }
    loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    lifecycle?.dispose();
    sim?.cancel();
    super.dispose();
  }

  void setup(String name, String mode, bool consent) {
    if (!consent || !['sim', 'test'].contains(mode)) {
      throw const FormatException('Consent and synthetic mode required');
    }
    local.transaction(() {
      local.set('name', name.trim().isEmpty ? 'Local profile' : name.trim());
      local.set('consent', true);
      local.set('source', mode);
    });
    restore();
  }

  void restore() {
    final mode = local.pref('source');
    if (!['sim', 'test'].contains(mode)) throw StateError('Unknown mode');
    user = {
      'id': mode,
      'source': mode,
      'name': local.pref('name'),
      'min_quality': minQuality,
    };
    refresh();
  }

  Future<void> authenticate({bool? enable}) async {
    if (authenticating) return;
    authenticating = true;
    try {
      if (await LocalAuthentication().authenticate(
        localizedReason: 'Unlock Pulse Atlas with your phone PIN or biometrics',
        persistAcrossBackgrounding: true,
      )) {
        if (enable != null) {
          local.set('lock', enable);
          protected = enable;
        }
        locked = false;
        refresh();
      }
    } catch (_) {
      notice(error = 'Set up a secure phone lock and try again.');
    } finally {
      authenticating = false;
      notifyListeners();
    }
  }

  Future<void> theme(bool value) async {
    local.set('dark', value);
    dark = value;
    notifyListeners();
  }

  Future<Json> history(int start, int end) async =>
      local.history(source, start, end);
  Future<void> collect(String id, List<Json> packets) async {
    if (closing || user == null) {
      throw const FormatException('Collection paused');
    }
    local.save(source, id, packets);
    refresh();
  }

  Future<void> generate({
    int days = 0,
    bool invalid = false,
    bool duplicate = false,
  }) async {
    if (!simulated) return;
    final ts = epoch(DateTime.now());
    final p = simulator.sample(ts, missing: missing, invalid: invalid);
    try {
      local.enroll(source, 'sim_local', 'internal');
      await collect(
        'sim_local',
        days > 0 ? simulator.history(ts, days) : [p, if (duplicate) p],
      );
    } catch (e) {
      error = explain(e);
      notice(error);
    }
  }

  void toggle() {
    if (streaming) {
      sim!.cancel();
      status = 'Disconnected';
    } else {
      void tick() {
        ticks++;
        if (interrupt && ticks % 5 == 0) {
          status = 'Signal interrupted';
          notifyListeners();
          return;
        }
        status = 'Connected';
        generate();
      }

      tick();
      sim = Timer.periodic(Duration(seconds: seconds), (_) => tick());
    }
    notifyListeners();
  }

  void refresh() {
    final db = local.db;
    devices = db.select('SELECT id,label FROM devices WHERE source=?', [
      source,
    ]);
    final row = db.select(
      'SELECT packet FROM measurements WHERE source=? ORDER BY ts DESC,rowid DESC LIMIT 1',
      [source],
    ).firstOrNull;
    latest = row == null ? null : jsonDecode(row['packet']);
    final totals = db.select('SELECT n,saved FROM totals WHERE source=?', [
      source,
    ]).firstOrNull;
    count = totals?['n'] ?? 0;
    user!['last_saved'] = totals?['saved'];
    final scores = db.select(
      'SELECT health,sleep FROM scores WHERE source=? AND day=?',
      [source, epoch(today)],
    );
    summary = {
      for (final k in ['health', 'sleep'])
        k: [for (final r in scores) jsonDecode(r[k]) as Json],
    };
    error = '';
    revision++;
    notifyListeners();
  }

  Future<void> reload() async => refresh();
  Future<void> close(String action) async {
    if (closing) return;
    closing = true;
    sim?.cancel();
    try {
      await watch.stop();
      watch.clear();
      notices.clear();
      switch (action) {
        case 'switch':
          local.set('source', bench ? 'sim' : 'test');
          restore();
        case 'data':
          local.erase(source);
          refresh();
        case 'me':
          local.erase(null);
          user = null;
          latest = null;
          summary = null;
          count = 0;
          devices = [];
          protected = locked = dark = false;
        default:
          throw ArgumentError(action);
      }
      error = '';
    } catch (e) {
      error = explain(e);
    } finally {
      closing = false;
      notifyListeners();
    }
  }
}
