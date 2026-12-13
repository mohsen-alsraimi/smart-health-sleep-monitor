import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_health_monitor/local_store.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('persistent app store rejects plaintext SQLite', () {
    final db = sqlite3.openInMemory();
    final available = db.select('PRAGMA cipher_version').isNotEmpty;
    db.close();
    if (!available) {
      expect(
        () => LocalStore.encrypted(':memory:', 'a' * 64),
        throwsStateError,
      );
      return;
    }
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/test.db';
    final store = LocalStore.encrypted(path, 'a' * 64);
    store.set('test', 'private');
    store.db.close();
    expect(
      () => LocalStore.encrypted(path, 'b' * 64),
      throwsA(isA<SqliteException>()),
    );
    final reopened = LocalStore.encrypted(path, 'a' * 64);
    expect(reopened.pref('test'), 'private');
    reopened.db.close();
    dir.deleteSync(recursive: true);
  });
}
