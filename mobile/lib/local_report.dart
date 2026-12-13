import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'monitor.dart';
import 'packet.dart';
import 'scoring.dart';

const labels = [
  'Heart rate (BPM)',
  'Oxygen (%)',
  'HRV (ms)',
  'Skin (C)',
  'Moving (0/1)',
  'Breaths/min',
  'Snoring (0/1)',
];
String display(num? n) => n?.toStringAsFixed(2) ?? '--';

pw.Widget trend(Json data, String key, int start) {
  final stats = data['metrics'][key];
  return pw.CustomPaint(
    size: const PdfPoint(130, 24),
    painter: (canvas, size) {
      if (stats == null) return;
      final num span = stats['max'] - stats['min'];
      final int width = data['width'];
      int? last;
      double x = 0, y = 0;
      canvas
        ..setStrokeColor(PdfColors.teal700)
        ..setFillColor(PdfColors.teal700);
      for (final p in data['points']) {
        if (p[key] == null) continue;
        final int ts = p['ts'];
        final double nx =
            2 + 126 * (ts - start) / width / (data['expected'] - 1);
        final double ny = span == 0
            ? 12
            : 2 + 20 * (p[key] - stats['min']) / span;
        if (last != null && ts - last == width) {
          canvas
            ..moveTo(x, y)
            ..lineTo(nx, ny)
            ..strokePath();
        }
        canvas
          ..drawRect(nx - 1, ny - 1, 2, 2)
          ..fillPath();
        last = ts;
        x = nx;
        y = ny;
      }
    },
  );
}

Future<Uint8List> makeReport(Monitor m, String period, DateTime anchor) async {
  final y = anchor.year, mo = anchor.month;
  final (from, to) = switch (period) {
    'daily' => (
      DateTime.utc(y, mo, anchor.day),
      DateTime.utc(y, mo, anchor.day + 1),
    ),
    'monthly' => (DateTime.utc(y, mo), DateTime.utc(y, mo + 1)),
    'yearly' => (DateTime.utc(y), DateTime.utc(y + 1)),
    _ => throw ArgumentError(period),
  };
  final source = m.source, revision = m.user;
  final a = epoch(from), b = epoch(to);
  final h = m.local.history(source, a, b);
  final doc = pw.Document();
  pw.Widget heading(String s) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 12),
    child: pw.Text(
      s,
      style: pw.TextStyle(
        fontSize: 16,
        fontWeight: pw.FontWeight.bold,
        color: PdfColors.teal800,
      ),
    ),
  );
  pw.Widget row(List<String> cells, {pw.Widget? chart}) => pw.Container(
    height: 37,
    decoration: const pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey300)),
    ),
    child: pw.Row(
      children: [
        for (final (i, c) in cells.indexed)
          pw.Expanded(
            flex: i == 0 ? 2 : 1,
            child: pw.Text(c, style: const pw.TextStyle(fontSize: 10)),
          ),
        pw.SizedBox(width: 132, child: chart ?? pw.Text('Trend')),
      ],
    ),
  );
  final origin = source == 'sim' ? 'SIMULATED DATA' : 'BLE TEST / SYNTHETIC';
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'PULSE ATLAS    /    $origin',
            style: const pw.TextStyle(color: PdfColors.teal800),
          ),
          heading(
            '${period.toUpperCase()}    ${date(from)} to ${date(to.subtract(const Duration(days: 1)))} UTC',
          ),
          pw.Text(
            'Local profile  /  ${m.user!['name'].toString().replaceAll(RegExp(r"[^ -~]"), "?")}',
          ),
          heading('Measurement quality'),
          pw.Text(
            "${h['good']} of ${h['total']} packets meet quality >= $minQuality.  ${h['points'].length} of ${h['expected']} time buckets sampled.",
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            "Coverage counts usable buckets (${h['width'] ~/ 3600} h). Each trend uses its own min-max scale. Gaps indicate missing data.",
            style: const pw.TextStyle(fontSize: 10),
          ),
          row(['Metric', 'Min', 'Mean', 'Max', 'Coverage']),
          for (final (i, k) in fields.indexed)
            row([
              labels[i],
              for (final stat in ['min', 'avg', 'max'])
                display(h['metrics'][k]?[stat]),
              "${h['metrics'][k]?['buckets'] ?? 0}/${h['expected']}",
            ], chart: trend(h, k, a)),
          heading('Daily scores   /   experimental-1'),
          for (final k in ['health', 'sleep'])
            row([
              k == 'health' ? 'Health / 100' : 'Sleep / 100',
              ...scoreStats(h[k], (b - a) ~/ daySeconds),
            ], chart: scoreChart(h[k], a, b)),
          pw.SizedBox(height: 12),
          pw.Text(
            'Score coverage counts scored UTC days. -- means insufficient data. Experimental scores require biomedical approval. Rest and session observations do not classify sleep stages.',
          ),
          pw.Spacer(),
          pw.Text(
            'Academic prototype. No clinical validation. Do not use for diagnosis or treatment.',
          ),
        ],
      ),
    ),
  );
  final bytes = await doc.save();
  if (!identical(m.user, revision) || m.locked || m.closing) {
    throw StateError('Profile changed');
  }
  m.local.db.execute('INSERT INTO reports VALUES(?,?,?,?,?,?)', [
    source,
    period,
    a,
    b,
    epoch(DateTime.now()),
    bytes.length,
  ]);
  return bytes;
}

List<String> scoreStats(List rows, int days) {
  final values = rows.map((r) => r['value']).whereType<num>().toList()..sort();
  return [
    display(values.firstOrNull),
    display(
      values.isEmpty ? null : values.reduce((a, b) => a + b) / values.length,
    ),
    display(values.lastOrNull),
    '${values.length}/$days',
  ];
}

pw.Widget scoreChart(List rows, int a, int b) => trend(
  {
    'metrics': {
      'score': {'min': 0, 'max': 100},
    },
    'expected': ((b - a) ~/ daySeconds).clamp(2, 366),
    'width': daySeconds,
    'points': [
      for (final r in rows) {'ts': r['day'], 'score': r['value']},
    ],
  },
  'score',
  a,
);
