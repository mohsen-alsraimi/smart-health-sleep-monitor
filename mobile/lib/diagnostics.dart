import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import 'history.dart';
import 'monitor.dart';

class Diagnostics extends StatefulWidget {
  const Diagnostics(this.model, {super.key});
  final Monitor model;
  @override
  State<Diagnostics> createState() => _DiagnosticsState();
}

class _DiagnosticsState extends State<Diagnostics> {
  final first = TextEditingController(), count = TextEditingController();
  String? error;
  @override
  void initState() {
    super.initState();
    check();
  }

  Future<void> check() async {
    try {
      await widget.model.watch.inspect();
    } catch (_) {
      error = 'Could not query Android Bluetooth';
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    first.dispose();
    count.dispose();
    super.dispose();
  }

  Widget line(String name, Object? value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(name)),
        Expanded(
          child: Text(
            '${value ?? '—'}',
            textAlign: TextAlign.end,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
  Widget section(String heading, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(heading, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final m = widget.model, w = m.watch, t = w.trial, p = t?.last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section('Android link', [
          line('Bluetooth', w.radio),
          line('Permissions', w.permissions),
          line('Status', m.status),
          line('Peripheral', w.address),
          line('Connected ID', w.serial),
          line('Clock', w.clock),
          line('Foreground service', w.monitoring ? 'Started' : 'Stopped'),
          Wrap(
            spacing: 8,
            children: [
              TextButton(onPressed: check, child: const Text('Refresh')),
              if (w.supported)
                TextButton(
                  onPressed: openAppSettings,
                  child: const Text('Permissions'),
                ),
            ],
          ),
          if (m.simulated)
            const Text(
              'Switch to BLE test in Settings to receive synthetic radio packets. The app simulator is isolated.',
            ),
          if (!m.simulated) ...[
            FilledButton.icon(
              onPressed: w.discover,
              icon: const Icon(Icons.bluetooth_searching),
              label: const Text('Scan for watches'),
            ),
            for (final d in w.found.entries)
              ListTile(
                title: Text(d.value),
                subtitle: Text(d.key),
                onTap: () => w.connect(d.key),
              ),
            OutlinedButton(onPressed: w.stop, child: const Text('Disconnect')),
          ],
        ]),
        section('Delivery · current session', [
          line('Trial device', t?.device),
          line('Unique packets stored', t?.unique ?? 0),
          line('Duplicate packets', t?.duplicates ?? 0),
          line('Invalid packets', t?.invalid ?? 0),
          line('Incomplete frames', t?.incomplete ?? 0),
          line('Acknowledged IDs', t?.acknowledged.length ?? 0),
          line('ACK writes', t?.ackWrites ?? 0),
          line(
            t?.count == null ? 'Observed ID gaps' : 'Missing in range',
            t?.missing,
          ),
          line(
            'Matched / sent',
            t?.count == null ? null : '${t!.matched} / ${t.count}',
          ),
          line(
            'Packet delivery',
            t?.pdr == null ? 'Unknown' : '${t!.pdr!.toStringAsFixed(2)}%',
          ),
          if (t != null) ...[
            const Text(
              'For a contiguous trial, copy the first TX ID and number of distinct transmissions from the serial log.',
            ),
            const SizedBox(height: 10),
            TextField(
              controller: first,
              decoration: const InputDecoration(
                labelText: 'First ID · 16 hex digits',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: count,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Unique transmitted',
              ),
            ),
            TextButton(
              onPressed: () => setState(() {
                try {
                  t.range(first.text.trim(), count.text.trim());
                  error = null;
                } on FormatException catch (e) {
                  error = e.message;
                }
              }),
              child: const Text('Calculate PDR'),
            ),
          ],
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ]),
        section('Local storage', [
          line('Saved · all devices', m.count),
          line('Last saved · UTC', timestamp(m.user?['last_saved'])),
        ]),
        section('Last valid packet', [
          if (p == null)
            const Text('No packet stored yet.')
          else ...[
            line('Time · UTC', timestamp(p['ts'])),
            line('Quality', p['quality']),
            for (final e in metrics.entries)
              line(
                e.value.$1,
                p['quality'] < (m.user?['min_quality'] ?? .7)
                    ? 'Low quality'
                    : '${reading(e.key, p[e.key])} ${e.value.$2}',
              ),
            if (m.bench) SelectableText(jsonEncode(p)) else line('ID', p['id']),
          ],
        ]),
      ],
    );
  }
}
