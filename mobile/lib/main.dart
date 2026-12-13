import 'package:flutter/material.dart';

import 'monitor.dart';
import 'dashboard.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(Atlas(Monitor()..start()));
}

class Atlas extends StatelessWidget {
  final Monitor model;
  const Atlas(this.model, {super.key});
  ThemeData theme(Brightness b) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff007865),
      brightness: b,
    );
    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: b == Brightness.light
          ? const Color(0xfff2f6f6)
          : const Color(0xff101a20),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
      ),
      cardTheme: CardThemeData(
        color: b == Brightness.light ? Colors.white : const Color(0xff1c2a32),
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(48, 52)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (_, child) => MaterialApp(
      key: ValueKey((model.user?['id'], model.locked)),
      debugShowCheckedModeBanner: false,
      title: 'Pulse Atlas',
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: model.dark ? ThemeMode.dark : ThemeMode.light,
      home: model.loading
          ? const Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.monitor_heart_rounded, size: 64),
                    Text('Pulse Atlas'),
                    SizedBox(height: 24),
                    CircularProgressIndicator(),
                  ],
                ),
              ),
            )
          : !model.ready
          ? Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: model.start,
                  child: Text(model.error),
                ),
              ),
            )
          : model.locked
          ? Scaffold(
              body: Center(
                child: FilledButton.icon(
                  onPressed: () => model.authenticate(),
                  icon: const Icon(Icons.lock_outline),
                  label: const Text('Unlock Pulse Atlas'),
                ),
              ),
            )
          : model.user == null
          ? Welcome(model)
          : Dashboard(model),
    ),
  );
}

const disclaimer =
    'Academic prototype • No clinical validation. Do not use for diagnosis or treatment.';
const privacy =
    'Your profile, bonded device identifiers and derived readings are stored encrypted on this phone. No raw audio or cloud sync. Delete records in Privacy & data. Exported PDFs leave app protection. Human measurements are disabled pending institutional approval and informed consent.';

class Welcome extends StatefulWidget {
  final Monitor model;
  const Welcome(this.model, {super.key});
  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> {
  bool consent = false;
  String name = '', mode = 'test';
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  Icons.monitor_heart_rounded,
                  size: 60,
                  color: Theme.of(context).colorScheme.primary,
                ),
                Text(
                  'Pulse Atlas',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                const SizedBox(height: 20),
                const Text(disclaimer),
                const SizedBox(height: 12),
                const Text(privacy),
                const SizedBox(height: 20),
                TextField(
                  maxLength: 40,
                  onChanged: (v) => name = v,
                  decoration: const InputDecoration(
                    labelText: 'Nickname (optional)',
                  ),
                ),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'test', label: Text('BLE test')),
                    ButtonSegment(value: 'sim', label: Text('Simulator')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => setState(() => mode = s.first),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: consent,
                  onChanged: (v) => setState(() => consent = v!),
                  title: const Text(
                    'I consent to local storage of my profile and synthetic readings.',
                  ),
                ),
                FilledButton(
                  onPressed: consent
                      ? () => widget.model.setup(name, mode, consent)
                      : null,
                  child: const Text('Open dashboard'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
