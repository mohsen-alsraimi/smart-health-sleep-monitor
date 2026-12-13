import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import 'monitor.dart';
import 'local_report.dart';

class Reports extends StatefulWidget {
  final Monitor model;
  const Reports(this.model, {super.key});
  @override
  State<Reports> createState() => _ReportsState();
}

class _ReportsState extends State<Reports> {
  String period = 'daily', message = '';
  DateTime anchor = today;
  bool busy = false;
  Future<void> create() async {
    setState(() {
      busy = true;
      message = '';
    });
    try {
      final Uint8List bytes = await makeReport(widget.model, period, anchor);
      if (!mounted) return;
      final name = '${widget.model.user!['source']}-$period-${date(anchor)}';
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(
              title: Text(widget.model.origin),
              actions: [
                IconButton(
                  tooltip: 'Download',
                  icon: const Icon(Icons.download),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      final path = await FileSaver.instance.saveFile(
                        name: name,
                        bytes: bytes,
                        fileExtension: 'pdf',
                        mimeType: MimeType.pdf,
                      );
                      messenger.showSnackBar(
                        SnackBar(content: Text('Saved $path')),
                      );
                    } catch (_) {
                      messenger.showSnackBar(
                        const SnackBar(content: Text('Download failed')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Share',
                  icon: const Icon(Icons.share),
                  onPressed: () =>
                      Printing.sharePdf(bytes: bytes, filename: '$name.pdf'),
                ),
              ],
            ),
            body: PdfPreview(
              build: (_) => bytes,
              allowSharing: false,
              allowPrinting: false,
              canChangeOrientation: false,
              canChangePageFormat: false,
              canDebug: false,
            ),
          ),
        ),
      );
    } catch (e) {
      message = explain(e);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.picture_as_pdf_outlined, size: 48),
          const SizedBox(height: 16),
          Text(
            'Wellness summary',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const Text(
            'UTC calendar periods • Saved locally. Shared PDFs contain synthetic readings.',
          ),
          Wrap(
            spacing: 6,
            children: [
              for (final p in ['daily', 'monthly', 'yearly'])
                ChoiceChip(
                  label: Text(p),
                  selected: period == p,
                  onSelected: busy ? null : (_) => setState(() => period = p),
                ),
            ],
          ),
          ListTile(
            leading: const Icon(Icons.calendar_month),
            title: Text(date(anchor)),
            subtitle: const Text('Select a date in the period'),
            onTap: busy
                ? null
                : () async {
                    final d = await showDatePicker(
                      context: context,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now(),
                      initialDate: anchor,
                    );
                    if (d != null && mounted) setState(() => anchor = d);
                  },
          ),
          FilledButton(
            onPressed: busy ? null : create,
            child: Text(busy ? 'Generating…' : 'View PDF'),
          ),
          if (message.isNotEmpty) Text(message),
        ],
      ),
    ),
  );
}
