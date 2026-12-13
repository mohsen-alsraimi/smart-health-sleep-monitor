import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';

import 'packet.dart';
import 'receiver.dart';

class Watch {
  Watch(this.status, this.receive, this.source, this.authorize);
  final void Function(String) status;
  final Future<void> Function(String, Json) receive;
  final String Function() source;
  final Future<void> Function(String) authorize;
  late final ble = FlutterReactiveBle();
  static const native = MethodChannel('atlas/ble');
  static Uuid uuid(int n) =>
      Uuid.parse('c040000$n-bb53-41af-835a-50028bff4010');
  final found = <String, String>{};
  final trials = <String, Trial>{};
  String permissions = 'Unchecked', radio = 'Unknown', clock = 'Not checked';
  String? address, serial;
  Trial? trial;
  StreamSubscription? scan, link, notifications, adapter;
  Timer? retry, deadline;
  int generation = 0;
  bool monitoring = false;
  Receiver? receiver;
  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> inspect({bool request = false}) async {
    if (!supported) {
      permissions = 'Android required';
      radio = 'Unavailable';
      return false;
    }
    final sdk = (await native.invokeMethod<int>('sdk'))!;
    final needed = sdk >= 31
        ? [Permission.bluetoothScan, Permission.bluetoothConnect]
        : [Permission.locationWhenInUse];
    if (request) await needed.request();
    final states = await Future.wait(needed.map((e) => e.status));
    final granted = states.every((s) => s.isGranted);
    permissions = granted
        ? 'Granted'
        : states.any((s) => s.isPermanentlyDenied)
        ? 'Denied · open Settings'
        : 'Not granted';
    if (!granted) {
      radio = 'Permission required';
      return false;
    }
    if (sdk < 31 && !await Permission.location.serviceStatus.isEnabled) {
      radio = 'Enable location services';
      return false;
    }
    final current = await ble.statusStream
        .firstWhere((s) => s != BleStatus.unknown)
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () => BleStatus.unknown,
        );
    radio = current.name;
    adapter ??= ble.statusStream.distinct().listen((s) {
      if (s.name != radio) {
        radio = s.name;
        if (s == BleStatus.poweredOff) status('Bluetooth off');
      }
    });
    return current == BleStatus.ready;
  }

  Future<void> discover() async {
    await stop();
    final g = generation;
    found.clear();
    try {
      final ready = await inspect(request: true);
      if (g != generation) return;
      if (!ready) {
        status('Bluetooth · $radio');
        return;
      }
      status('Searching nearby…');
      scan = ble
          .scanForDevices(
            withServices: [uuid(0)],
            requireLocationServicesEnabled: false,
          )
          .listen(
            (d) {
              if (g != generation) return;
              found[d.id] = d.name.isEmpty ? 'Pulse Atlas' : d.name;
              status('Select a watch');
            },
            onError: (_) {
              if (g == generation) status('Scan failed · check Bluetooth');
            },
          );
      deadline = Timer(const Duration(seconds: 15), () {
        scan?.cancel();
        if (found.isEmpty) status('No compatible watches nearby');
      });
    } catch (_) {
      if (g == generation) status('Check Android Bluetooth permissions');
    }
  }

  Future<void> _unlink() async {
    receiver?.close();
    receiver = null;
    final subs = [notifications, link];
    notifications = null;
    link = null;
    serial = null;
    for (final sub in subs) {
      try {
        await sub?.cancel();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    generation++;
    retry?.cancel();
    deadline?.cancel();
    address = null;
    try {
      await scan?.cancel();
    } on PlatformException {
      // An adapter disabled during a scan may already have released it.
    }
    scan = null;
    await _unlink();
    if (monitoring) {
      monitoring = false;
      try {
        await native.invokeMethod<void>('stop');
      } on PlatformException {
        status('Service unavailable');
      }
    }
    status('Disconnected');
  }

  void clear() {
    found.clear();
    trials.clear();
    trial = null;
    clock = 'Not checked';
    adapter?.cancel();
    adapter = null;
  }

  Future<void> connect(String id) async {
    await stop();
    final g = generation;
    try {
      if (!await inspect(request: true)) {
        status('Bluetooth · $radio');
        return;
      }
      if ((await native.invokeMethod<int>('sdk'))! >= 33) {
        await Permission.notification.request();
      }
      if (g != generation) return;
      await native.invokeMethod<void>('start');
      if (g != generation) {
        await native.invokeMethod<void>('stop');
        return;
      }
      monitoring = true;
      address = id;
      trial = null;
      _connect(id, g);
    } catch (_) {
      if (g == generation) status('Reopen the app and check permissions');
    }
  }

  void _connect(String id, int g) {
    if (g != generation) return;
    status('Connecting…');
    void lost([Object? error]) async {
      if (g != generation) return;
      final next = ++generation;
      status('Disconnected · retrying in 5 s');
      await _unlink();
      if (generation == next) {
        retry = Timer(const Duration(seconds: 5), () => _connect(id, next));
      }
    }

    try {
      link = ble
          .connectToDevice(
            id: id,
            connectionTimeout: const Duration(seconds: 15),
          )
          .listen(
            (event) async {
              if (g != generation) return;
              if (event.connectionState == DeviceConnectionState.disconnected) {
                lost();
                return;
              }
              if (event.connectionState != DeviceConnectionState.connected) {
                return;
              }
              QualifiedCharacteristic char(int n) => QualifiedCharacteristic(
                deviceId: id,
                serviceId: uuid(0),
                characteristicId: uuid(n),
              );
              try {
                status('Checking services and pairing…');
                await ble.discoverAllServices(id);
                final services = await ble.getDiscoveredServices(id);
                final service = services
                    .where((s) => s.id == uuid(0))
                    .singleOrNull;
                final chars = service?.characteristics;
                final identity = chars
                    ?.where((c) => c.id == uuid(3))
                    .singleOrNull;
                if (identity == null ||
                    !identity.isReadable ||
                    !chars!.any((c) => c.id == uuid(1) && c.isNotifiable) ||
                    !chars.any(
                      (c) => c.id == uuid(2) && c.isWritableWithResponse,
                    )) {
                  throw const FormatException('Incompatible watch service');
                }
                if (g != generation) return;
                final device = ascii.decode(
                  await ble
                      .readCharacteristic(char(3))
                      .timeout(const Duration(seconds: 45)),
                );
                if (g != generation) return;
                if (!RegExp(r'^[a-zA-Z0-9_-]{8,64}$').hasMatch(device) ||
                    device.startsWith('test_') != (source() == 'test') ||
                    trial != null && trial!.device != device) {
                  throw const FormatException('Wrong device or source');
                }
                if (await native.invokeMethod<bool>('bonded', {
                      'address': id,
                    }) !=
                    true) {
                  throw const FormatException('Pair in Android Settings first');
                }
                if (g != generation) return;
                try {
                  await authorize(device);
                } catch (_) {
                  throw const FormatException(
                    'Local enrollment failed. Check the bonded device identity.',
                  );
                }
                if (g != generation) return;
                if (identity.isWritableWithResponse) {
                  final utc = DateTime.now().millisecondsSinceEpoch ~/ 1000;
                  await ble.writeCharacteristicWithResponse(
                    char(3),
                    value: ascii.encode('$utc'),
                  );
                  clock = 'UTC sent';
                } else {
                  clock = 'Read-only · verify watch UTC';
                }
                if (g != generation) return;
                serial = device;
                trial = trials.putIfAbsent(device, () => Trial(device));
                final rx = Receiver(
                  source(),
                  trial!,
                  (p) => receive(device, p),
                  (bytes) => ble
                      .writeCharacteristicWithResponse(char(2), value: bytes)
                      .timeout(const Duration(seconds: 5)),
                  (s) {
                    if (g == generation) status(s);
                  },
                );
                receiver = rx;
                notifications = ble
                    .subscribeToCharacteristic(char(1))
                    .listen(
                      (bytes) {
                        if (g == generation) unawaited(rx.add(bytes));
                      },
                      onError: lost,
                      onDone: lost,
                    );
                status('Connected · awaiting notification');
              } on FormatException catch (e) {
                if (g == generation) {
                  await stop();
                  status(e.message);
                }
              } catch (e) {
                lost(e);
              }
            },
            onError: lost,
            onDone: lost,
          );
    } catch (e) {
      lost(e);
    }
  }
}
