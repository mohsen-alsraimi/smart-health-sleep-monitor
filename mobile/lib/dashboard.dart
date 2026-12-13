import 'package:flutter/material.dart';

import 'history.dart';
import 'main.dart' show privacy, disclaimer;
import 'monitor.dart';
import 'packet.dart';
import 'reports.dart';
import 'diagnostics.dart';

class Dashboard extends StatefulWidget {
  final Monitor model;
  const Dashboard(this.model, {super.key});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  Monitor get m => widget.model;
  int tab = 0;
  static const tabs = ['Today', 'Sleep', 'History', 'Reports', 'Settings'];
  static const icons = [
    Icons.space_dashboard_rounded,
    Icons.bedtime_rounded,
    Icons.auto_graph,
    Icons.description_outlined,
    Icons.tune_rounded,
  ];
  Widget title(String text) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 12),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleLarge
          ?.copyWith(fontWeight: FontWeight.w700),
    ),
  );
  Widget row(IconData icon, String label, VoidCallback action, [String? sub]) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Card(
          child: ListTile(
            leading: Icon(icon),
            title: Text(label),
            subtitle: sub == null ? null : Text(sub),
            trailing: const Icon(Icons.chevron_right),
            onTap: action,
          ),
        ),
      );
  Widget frame(Widget child) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
        children: [
          Row(
            children: [
              Icon(
                m.simulated ? Icons.science_outlined : Icons.watch_outlined,
                size: 17,
              ),
              const SizedBox(width: 6),
              Text(
                m.origin,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(letterSpacing: 1.5),
              ),
            ],
          ),
          if (m.error.isNotEmpty)
            TextButton.icon(
              onPressed: m.reload,
              icon: const Icon(Icons.refresh),
              label: Text(m.error),
            ),
          const SizedBox(height: 14),
          child,
          const SizedBox(height: 26),
          Text(disclaimer, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
  );
  void push(String name, Widget Function() page) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: m,
          builder: (context, _) => m.user == null
              ? const SizedBox.shrink()
              : Scaffold(
                  appBar: AppBar(title: Text(name)),
                  body: frame(page()),
                ),
        ),
      ),
    );
  }

  Widget column(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  );
  void device() => push('Watch & storage', devicePage);
  Widget devicePage() => column([
    row(
      Icons.developer_mode,
      'BLE diagnostics',
      () => push('BLE diagnostics', () => Diagnostics(m)),
    ),
    title(m.simulated ? 'Watch simulator' : 'Pair a smartwatch'),
    Text('${m.status}  •  ${m.count} saved'),
    const SizedBox(height: 12),
    if (m.simulated) ...[
      FilledButton(
        onPressed: m.toggle,
        child: Text(m.streaming ? 'Stop simulation' : 'Start simulation'),
      ),
      DropdownButton<int>(
        value: m.seconds,
        items: [
          for (final i in [5, 10, 30, 60])
            DropdownMenuItem(value: i, child: Text('Every $i seconds')),
        ],
        onChanged: m.streaming
            ? null
            : (v) {
                m.seconds = v!;
                m.notice('Simulation interval updated');
              },
      ),
      SwitchListTile(
        title: const Text('Missing oxygen readings'),
        value: m.missing,
        onChanged: (v) {
          m.missing = v;
          m.notice('Simulator settings updated');
        },
      ),
      SwitchListTile(
        title: const Text('Skip every fifth transmission'),
        value: m.interrupt,
        onChanged: (v) {
          m.interrupt = v;
          m.notice('Simulator settings updated');
        },
      ),
      Wrap(
        spacing: 8,
        children: [
          for (final d in [1, 7, 30])
            OutlinedButton(
              onPressed: () => m.generate(days: d),
              child: Text('Add $d days'),
            ),
          OutlinedButton(
            onPressed: () => m.generate(invalid: true),
            child: const Text('Test invalid'),
          ),
          OutlinedButton(
            onPressed: () => m.generate(duplicate: true),
            child: const Text('Test duplicate'),
          ),
        ],
      ),
    ] else ...[
      FilledButton(
        onPressed: m.watch.discover,
        child: const Text('Find nearby watches'),
      ),
      for (final d in m.watch.found.entries)
        row(Icons.bluetooth, d.value, () => m.watch.connect(d.key), d.key),
      OutlinedButton(onPressed: m.watch.stop, child: const Text('Disconnect')),
    ],
    title('Local devices'),
    if (m.devices.isEmpty)
      const Text('Connect a bonded transmitter or use the simulator.'),
    for (final d in m.devices)
      ListTile(title: Text(d['label']), subtitle: Text(d['id'])),
    TextButton.icon(
      onPressed: m.reload,
      icon: const Icon(Icons.sync),
      label: const Text('Refresh local records'),
    ),
  ]);
  Future<void> confirm(String action) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          action == 'data'
              ? 'Delete this source’s readings and devices?'
              : 'Delete local profile and all data?',
        ),
        content: const Text(
          'This erases local records and report metadata. Profile deletion covers both sources. Exported files and Android bonds remain.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true) await m.close(action);
  }

  Widget settings() => column([
    row(
      Icons.account_circle_outlined,
      'Profile',
      () => push(
        'Profile',
        () => column([
          title(m.user!['name']),
          Text(m.origin),
          SelectableText('Local mode · ${m.user!['id']}'),
          const Text('Reporting time zone • UTC'),
        ]),
      ),
      m.user!['name'],
    ),
    row(Icons.watch_outlined, 'Watch & storage', device, m.status),
    row(Icons.notifications_outlined, 'Notifications', notifications),
    row(
      Icons.lock_outline,
      'Privacy & data',
      () => push(
        'Privacy & data',
        () => column([
          const Text(privacy),
          title('Manage data'),
          row(
            Icons.delete_outline,
            'Delete readings and devices',
            () => confirm('data'),
          ),
          row(
            Icons.person_remove_outlined,
            'Delete local profile',
            () => confirm('me'),
          ),
        ]),
      ),
    ),
    SwitchListTile(
      title: const Text('Dark theme'),
      value: m.dark,
      onChanged: m.theme,
    ),
    SwitchListTile(
      title: const Text('Require phone PIN or biometrics'),
      value: m.protected,
      onChanged: (v) => m.authenticate(enable: v),
    ),
    OutlinedButton(
      onPressed: () => m.close('switch'),
      child: Text(m.bench ? 'Switch to simulator' : 'Switch to BLE test'),
    ),
  ]);
  void notifications() => push(
    'Notifications',
    () => column([
      Text(
        '${m.count} saved • Last saved ${timestamp(m.user?['last_saved'])} UTC',
      ),
      if (m.notices.isEmpty) const ListTile(title: Text('No new alerts')),
      for (final n in m.notices)
        ListTile(leading: const Icon(Icons.info_outline), title: Text(n)),
    ]),
  );
  Json? result(String key) => (m.summary?[key] as List?)?.lastOrNull;
  Widget scores() => Container(
    padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 12),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(28),
      gradient: const LinearGradient(
        colors: [Color(0xff123044), Color(0xff125b60)],
        end: Alignment.bottomRight,
      ),
    ),
    child: Column(
      children: [
        const Text(
          'DAILY SCORES    /    EXPERIMENTAL',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 11,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            for (final k in ['health', 'sleep'])
              Expanded(
                child: GestureDetector(
                  onTap: () => push(
                    k == 'health' ? 'Daily Health' : 'Sleep Quality',
                    () => breakdown(k),
                  ),
                  child: Column(
                    children: [
                      SizedBox.square(
                        dimension: 98,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CircularProgressIndicator(
                              value: (result(k)?['value'] ?? 0) / 100,
                              strokeWidth: 8,
                              strokeCap: StrokeCap.round,
                              backgroundColor: Colors.white12,
                              color: k == 'health'
                                  ? const Color(0xff88f7cc)
                                  : const Color(0xffb7bfff),
                            ),
                            Center(
                              child: Text(
                                number(result(k)?['value']),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 26,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        k == 'health' ? 'Daily Health' : 'Sleep Quality',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          'Tap for components  •  — needs more data',
          style: TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ],
    ),
  );
  Widget breakdown(String k) {
    final r = result(k);
    return column([
      title('Today  •  ${number(r?['value'])} / 100'),
      const Text(
        'Experimental v1 • Biomedical approval pending. Scores require enough hours of reliable readings.',
      ),
      if (r != null) ...[
        Text("Available weight ${number(r['coverage'] * 100)}%"),
        for (final item in (r['components'] as Json).entries)
          ListTile(
            title: Text(item.key.replaceAll('_', ' ')),
            trailing: Text(number(item.value)),
          ),
      ],
    ]);
  }

  void detail(String k) => push(metrics[k]!.$1, () => History(m, initial: k));
  bool get reliable =>
      m.latest != null &&
      m.latest!['quality'] >= (m.user?['min_quality'] ?? .7);
  Widget grid(Iterable<String> keys) => LayoutBuilder(
    builder: (_, box) {
      final count = box.maxWidth > 620
          ? 3
          : box.maxWidth < 300
          ? 1
          : 2;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final k in keys)
            SizedBox(
              width: (box.maxWidth - 12 * (count - 1)) / count,
              child: Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: () => detail(k),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: column([
                      Row(
                        children: [
                          Icon(metrics[k]!.$3, color: metrics[k]!.$4),
                          const Spacer(),
                          const Icon(Icons.north_east_rounded, size: 16),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(metrics[k]!.$1),
                      Text(
                        "${reading(k, reliable ? m.latest![k] : null)} ${metrics[k]!.$2}",
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
  Widget overview() => column([
    row(
      Icons.watch_rounded,
      '${m.status}  •  ${m.count} saved',
      device,
      'Last saved  ${timestamp(m.user?['last_saved'])} UTC',
    ),
    scores(),
    if (m.latest == null) ...[
      title('No readings yet'),
      FilledButton.icon(
        onPressed: m.simulated ? () => m.generate(days: 7) : device,
        icon: const Icon(Icons.add),
        label: Text(m.simulated ? 'Load 7 simulated days' : 'Pair a watch'),
      ),
    ],
    title('Latest readings'),
    if (m.latest != null)
      Text(
        "${timestamp(m.latest!['ts'])} UTC  •  ${reliable ? 'Quality ${number(m.latest!['quality'] * 100)}%' : 'Low quality · readings hidden'}",
      ),
    const SizedBox(height: 12),
    grid(metrics.keys),
    const SizedBox(height: 14),
    row(
      Icons.insights,
      'Health overview',
      () => push(
        'Health overview',
        () => column([
          breakdown('health'),
          title('Measurements'),
          grid(metrics.keys.take(5)),
        ]),
      ),
    ),
    row(Icons.air, 'Breathing & snoring', breathing),
  ]);
  void breathing() => push(
    'Breathing & snoring',
    () => column([
      const Text(
        'Estimated breaths per minute and snoring flags. No audio recordings.',
      ),
      const SizedBox(height: 16),
      grid(['breathing', 'snoring']),
      title('Breathing trend'),
      History(m, initial: 'breathing'),
    ]),
  );
  Widget sleep() => column([
    breakdown('sleep'),
    title('Sleep observations'),
    const Text(
      'Only marked sessions contribute to sleep scores. Resting is not a sleep stage.',
    ),
    const SizedBox(height: 14),
    row(Icons.air, 'Breathing & snoring', breathing),
    row(Icons.directions_walk, 'Activity monitoring', () => detail('movement')),
    title('Movement trend'),
    History(m, initial: 'movement'),
  ]);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        tabs[tab],
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      actions: [
        IconButton(
          tooltip: 'Notifications',
          onPressed: notifications,
          icon: const Icon(Icons.notifications_none),
        ),
        IconButton(
          tooltip: 'Watch & storage',
          onPressed: device,
          icon: const Icon(Icons.watch_outlined),
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: m.reload,
      child: frame(switch (tab) {
        0 => overview(),
        1 => sleep(),
        2 => History(m),
        3 => Reports(m),
        _ => settings(),
      }),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (i) => setState(() => tab = i),
      destinations: [
        for (int i = 0; i < tabs.length; i++)
          NavigationDestination(icon: Icon(icons[i]), label: tabs[i]),
      ],
    ),
  );
}
