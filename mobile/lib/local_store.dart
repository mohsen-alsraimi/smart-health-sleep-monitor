import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'packet.dart';
import 'scoring.dart';

class LocalStore {
  final Database db;
  static Future<LocalStore> open() async {
    final file = File(
      '${(await getApplicationSupportDirectory()).path}/atlas.db',
    );
    const vault = FlutterSecureStorage();
    const slot = 'atlas-db-key-v1';
    var key = await vault.read(key: slot);
    if (key == null) {
      if (await file.exists()) throw StateError('Key missing');
      final rng = Random.secure();
      key = List.generate(
        32,
        (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await vault.write(key: slot, value: key);
    }
    return encrypted(file.path, key);
  }

  static LocalStore encrypted(String path, String key) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(key)) {
      throw StateError('Key invalid');
    }
    final db = sqlite3.open(path);
    try {
      db.execute("PRAGMA key = \"x'$key'\"");
      if (db.select('PRAGMA cipher_version').isEmpty) {
        throw StateError('Encryption unavailable');
      }
      return LocalStore._(db);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  @visibleForTesting
  LocalStore.synthetic(Database db) : this._(db);
  LocalStore._(this.db) {
    db.execute(
      'PRAGMA foreign_keys=ON; PRAGMA synchronous=FULL; PRAGMA secure_delete=ON; PRAGMA temp_store=MEMORY;',
    );
    final version = db.userVersion;
    if (version > 3) throw StateError('Upgrade required');
    transaction(() {
      if (version < 1) {
        db.execute("""
     CREATE TABLE preferences(k TEXT PRIMARY KEY,v TEXT NOT NULL);
     CREATE TABLE devices(id TEXT PRIMARY KEY,source TEXT NOT NULL CHECK(source IN ('sim','test')),address TEXT UNIQUE NOT NULL,label TEXT NOT NULL, UNIQUE(id,source));
     CREATE TABLE measurements(device TEXT NOT NULL,id TEXT NOT NULL,source TEXT NOT NULL,ts INTEGER NOT NULL, quality REAL NOT NULL CHECK(quality BETWEEN 0 AND 1),sleep TEXT,
       ${fields.map((m) => '$m REAL').join(',')},packet TEXT NOT NULL,saved INTEGER NOT NULL,
       PRIMARY KEY(device,id), FOREIGN KEY(device,source) REFERENCES devices(id,source) ON DELETE CASCADE);
     CREATE INDEX timeline ON measurements(source,ts);
     CREATE TABLE sleep_sessions(device TEXT REFERENCES devices(id) ON DELETE CASCADE,session TEXT,start INTEGER,end INTEGER,PRIMARY KEY(device,session));
     CREATE TABLE scores(source TEXT,day INTEGER,health TEXT NOT NULL,sleep TEXT NOT NULL,PRIMARY KEY(source,day));
     """);
      }
      if (version < 2) {
        db.execute(
          'CREATE TABLE reports(source TEXT, period TEXT,start INTEGER,end INTEGER,created INTEGER,bytes INTEGER)',
        );
      }
      if (version < 3) {
        db.execute("""
          CREATE TABLE totals(source TEXT PRIMARY KEY,n INTEGER,saved INTEGER);
          INSERT INTO totals SELECT source,count(*),max(saved) FROM measurements GROUP BY source;
          CREATE TRIGGER tally AFTER INSERT ON measurements BEGIN
            INSERT INTO totals VALUES(new.source,1,new.saved)
            ON CONFLICT(source) DO UPDATE SET n=n+1,saved=new.saved;
          END;
        """);
      }
      db.userVersion = 3;
    });
  }
  void transaction(void Function() action) {
    db.execute('BEGIN IMMEDIATE');
    try {
      action();
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
  }

  dynamic pref(String k) => jsonDecode(
    db.select('SELECT v FROM preferences WHERE k=?', [k]).firstOrNull?['v'] ??
        'null',
  );
  void set(String k, Object value) => db.execute(
    'INSERT OR REPLACE INTO preferences VALUES(?,?)',
    [k, jsonEncode(value)],
  );
  void enroll(String source, String id, String address) {
    if (pref('consent') != true ||
        pref('source') != source ||
        address.isEmpty ||
        !(source == 'sim' && id == 'sim_local' && address == 'internal' ||
            source == 'test' &&
                RegExp(r'^test_[A-Za-z0-9_-]{3,59}$').hasMatch(id))) {
      throw const FormatException('Enrollment denied');
    }
    db.execute('INSERT OR IGNORE INTO devices VALUES(?,?,?,?)', [
      id,
      source,
      address,
      source == 'sim' ? 'Simulator' : 'Pulse Atlas TEST',
    ]);
    if (db.select(
      'SELECT 1 FROM devices WHERE id=? AND address=? AND source=?',
      [id, address, source],
    ).isEmpty) {
      throw const FormatException('Bond identity changed');
    }
  }

  void save(
    String source,
    String device,
    List<Json> packets,
  ) => transaction(() {
    if (pref('consent') != true || pref('source') != source) {
      throw const FormatException('Inactive profile');
    }
    final days = <int>{};
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final stmt = db.prepare(
      'INSERT INTO measurements VALUES(${List.filled(8 + fields.length, '?').join(',')})',
    );
    try {
      for (final p in packets) {
        validate(p, source);
        final old = db.select(
          'SELECT packet FROM measurements WHERE device=? AND id=?',
          [device, p['id']],
        ).firstOrNull;
        if (old != null) {
          if (!mapEquals<String, dynamic>(jsonDecode(old['packet']), p)) {
            throw const FormatException('ID conflict');
          }
          continue;
        }
        final int ts = p['ts'];
        stmt.execute([
          device,
          p['id'],
          source,
          ts,
          p['quality'],
          p['sleep'],
          for (final m in fields) p[m],
          jsonEncode(p),
          now,
        ]);
        if (p['sleep'] != null) {
          db.execute(
            'INSERT INTO sleep_sessions VALUES(?,?,?,?) ON CONFLICT(device,session) DO UPDATE SET start=min(start,excluded.start),end=max(end,excluded.end)',
            [device, p['sleep'], ts, ts],
          );
        }
        days.add(ts - ts % daySeconds);
      }
    } finally {
      stmt.close();
    }
    for (final day in days) {
      String result(bool night) => jsonEncode(
        score(
          aggregate(source, day, day + daySeconds, 3600, night),
          night: night,
        ),
      );
      db.execute('INSERT OR REPLACE INTO scores VALUES(?,?,?,?)', [
        source,
        day,
        result(false),
        result(true),
      ]);
    }
  });
  static final columns = [
    for (final m in [...fields, 'rest_hr'])
      for (final f in ['min', 'max', 'avg', 'count'])
        '$f(CASE WHEN quality >= $minQuality THEN ${m == 'rest_hr' ? 'CASE WHEN movement=0 THEN hr END' : m} END) AS ${m}_$f',
  ].join(',');
  List<Json> aggregate(
    String source,
    int start,
    int end,
    int width,
    bool night,
  ) => db.select(
    'SELECT CAST((ts-?)/? AS INTEGER) AS bucket,count(*) AS total,sum(quality >= $minQuality) AS good,$columns FROM measurements WHERE source=? AND ts>=? AND ts<? ${night ? 'AND sleep IS NOT NULL' : ''} GROUP BY bucket ORDER BY bucket',
    [start, width, source, start, end],
  );
  Json history(String source, int start, int end) {
    final width = max(3600, ((end - start) / 3600 / 366).ceil() * 3600);
    final rows = aggregate(source, start, end, width, false);
    final scores = db.select(
      'SELECT * FROM scores WHERE source=? AND day>=? AND day<? ORDER BY day',
      [source, start, end],
    );
    return {
      ...summarize(rows),
      'source': source,
      'width': width,
      'quality': minQuality,
      'expected': ((end - start) / width).ceil(),
      'points': [
        for (final r in rows)
          {
            'ts': start + r['bucket'] * width,
            for (final m in fields) m: r['${m}_avg'],
          },
      ],
      for (final k in ['health', 'sleep'])
        k: [
          for (final r in scores)
            <String, dynamic>{'day': r['day'], ...jsonDecode(r[k]) as Json},
        ],
    };
  }

  void erase(String? source) => transaction(() {
    for (final table in ['devices', 'reports', 'scores', 'totals']) {
      db.execute('DELETE FROM $table WHERE source=? OR ? IS NULL', [
        source,
        source,
      ]);
    }
    if (source == null) db.execute('DELETE FROM preferences');
  });
}
