import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'packet.dart';

const vault = FlutterSecureStorage();
const base = String.fromEnvironment(
  'API_URL',
  defaultValue: kIsWeb ? 'http://localhost:8000' : 'http://127.0.0.1:8000',
);

class ApiError implements Exception {
  final String message;
  final int code;
  ApiError(this.message, [this.code = 0]);
  @override
  String toString() => message;
}

class Api {
  String? token;
  Future<dynamic> call(
    String path, {
    String method = 'GET',
    Json? body,
    bool pdf = false,
  }) async {
    final uri = Uri.parse('$base$path');
    if (uri.scheme != 'https' &&
        (kReleaseMode ||
            !['localhost', '127.0.0.1', '10.0.2.2'].contains(uri.host))) {
      throw ApiError('Configure an HTTPS API URL');
    }
    final req = http.Request(method, uri)..followRedirects = false;
    req.headers['Content-Type'] = 'application/json';
    if (token != null) req.headers['Authorization'] = 'Bearer $token';
    if (body != null) req.bodyBytes = utf8.encode(jsonEncode(body));
    final response = await req
        .send()
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String reason = 'Server unavailable';
      try {
        reason = jsonDecode(
          utf8.decode(response.bodyBytes),
        )['detail'].toString();
      } catch (_) {}
      throw ApiError(reason, response.statusCode);
    }
    if (pdf) return Uint8List.fromList(response.bodyBytes);
    return jsonDecode(utf8.decode(response.bodyBytes));
  }
}

typedef Save = Future<void> Function(List<Json>);

class Outbox {
  final Save save;
  final String source;
  List<Json> items;
  Future<void> _tail = Future.value();
  Outbox(this.source, this.save, [this.items = const []]);
  Future<void> _edit(List<Json> Function() update) {
    final task = _tail.then((_) async {
      final next = update();
      await save(next);
      items = next;
    });
    _tail = task.catchError((Object _) {});
    return task;
  }

  Future<void> enqueue(String device, List<Json> packets) => _edit(() {
    final next = [...items];
    final known = {
      for (var x in items) "${x['device']}/${x['packet']['id']}": x['packet'],
    };
    for (final p in packets) {
      validate(p, source);
      final id = "$device/${p['id']}";
      if (known.containsKey(id)) {
        if (!mapEquals(known[id] as Json, p)) {
          throw const FormatException('Conflicting packet');
        }
        continue;
      }
      known[id] = p;
      next.add({'device': device, 'packet': p});
    }
    if (next.length > 2000) {
      throw ApiError('Storage full. Sync before collecting more.');
    }
    return next;
  });
  Future<void> clear() => _edit(() => []);
  Future<void> drain(
    Api api, {
    void Function(String, String)? confirmed,
  }) async {
    while (items.isNotEmpty) {
      final device = items.first['device'];
      final batch = items
          .where((e) => e['device'] == device)
          .take(100)
          .toList();
      await api.call(
        '/devices',
        method: 'POST',
        body: {
          'id': device,
          'label': source == 'sim'
              ? 'Simulator'
              : source == 'test'
              ? 'Pulse Atlas TEST'
              : 'Team 4 watch',
        },
      );
      final r = await api.call(
        '/devices/$device/sync',
        method: 'POST',
        body: {'packets': batch.map((e) => e['packet']).toList()},
      );
      if (!batch.every((e) => (r['ack'] as List).contains(e['packet']['id']))) {
        throw ApiError('Incomplete acknowledgement');
      }
      await _edit(() => items.where((e) => !batch.contains(e)).toList());
      for (final entry in batch) {
        confirmed?.call(device, entry['packet']['id']);
      }
    }
  }
}
