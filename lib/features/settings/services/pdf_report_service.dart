import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../../core/money.dart';
import '../../expenses/domain/expense_model.dart';
import '../../settle/domain/settle_calculator.dart';
import '../../trips/domain/trip_model.dart';

/// Builds a shareable, printable PDF summary of a trip: budget vs. spend,
/// category breakdown, per-person balances, settle-up plan and all expenses.
abstract final class PdfReportService {
  static const _brand = PdfColor.fromInt(0xFF4F46E5);
  static const _muted = PdfColor.fromInt(0xFF6B7280);
  static const _green = PdfColor.fromInt(0xFF059669);
  static const _red = PdfColor.fromInt(0xFFDC2626);

  /// The built-in PDF fonts have no ₹ glyph, so spell it out.
  static String _money(int paise, String currency) =>
      Money.formatAmount(paise, currencyCode: currency).replaceAll('₹', 'Rs. ');

  static Future<Uint8List> build({
    required TripWithDetails trip,
    required List<ExpenseWithSplits> expenses,
  }) async {
    final doc = pw.Document(title: '${trip.name} — YeeTrip report');
    final names = {for (final t in trip.travelers) t.id: t.name};
    final group =
        expenses.where((e) => e.confirmed && e.source != 'settlement').toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final spent = group
        .where((e) => !e.isPersonal)
        .fold<int>(0, (s, e) => s + e.amountPaise);
    final byCategory = <String, int>{};
    for (final e in group.where((e) => !e.isPersonal)) {
      byCategory[e.category] = (byCategory[e.category] ?? 0) + e.amountPaise;
    }
    final balances = SettleCalculator.calculateBalances(
      travelers: trip.travelers,
      expenses: expenses,
    );
    final settlements = SettleCalculator.calculateSettlements(
      balances: balances,
    );
    final dateFmt = DateFormat('d MMM yyyy');
    String m(int p) => _money(p, trip.currency);

    pw.Widget sectionTitle(String text) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 18, bottom: 6),
      child: pw.Text(
        text,
        style: const pw.TextStyle(
          fontSize: 13,
          fontWeight: pw.FontWeight.bold,
          color: _brand,
        ),
      ),
    );

    pw.Widget stat(String label, String value) => pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.all(10),
        margin: const pw.EdgeInsets.only(right: 8),
        decoration: pw.BoxDecoration(
          color: const PdfColor.fromInt(0xFFF3F4F6),
          borderRadius: pw.BorderRadius.circular(8),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              label,
              style: const pw.TextStyle(fontSize: 9, color: _muted),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              value,
              style: const pw.TextStyle(
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'YeeTrip • page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: _muted),
          ),
        ),
        build: (ctx) => [
          pw.Text(
            trip.name,
            style: const pw.TextStyle(
              fontSize: 24,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            [
              if (trip.destination != null) trip.destination!,
              if (trip.startDate != null && trip.endDate != null)
                '${dateFmt.format(trip.startDate!)} – ${dateFmt.format(trip.endDate!)}'
              else
                '${trip.days} days',
              '${trip.travelers.length} travelers',
              if (trip.isLocked) 'Locked',
            ].join('  •  '),
            style: const pw.TextStyle(color: _muted),
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            children: [
              stat('Budget', m(trip.totalBudgetPaise)),
              stat('Spent', m(spent)),
              stat(
                spent > trip.totalBudgetPaise ? 'Over budget' : 'Remaining',
                m((trip.totalBudgetPaise - spent).abs()),
              ),
            ],
          ),
          if (byCategory.isNotEmpty) ...[
            sectionTitle('Spending by category'),
            pw.TableHelper.fromTextArray(
              headers: ['Category', 'Spent', 'Share'],
              data: [
                for (final e
                    in (byCategory.entries.toList()
                      ..sort((a, b) => b.value.compareTo(a.value))))
                  [
                    e.key,
                    m(e.value),
                    '${spent == 0 ? 0 : (e.value * 100 / spent).round()}%',
                  ],
              ],
              headerStyle: const pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(color: _brand),
              cellAlignments: {
                1: pw.Alignment.centerRight,
                2: pw.Alignment.centerRight,
              },
            ),
          ],
          sectionTitle('Balances'),
          pw.TableHelper.fromTextArray(
            headers: ['Person', 'Paid', 'Share', 'Net'],
            data: [
              for (final b in balances)
                [
                  b.travelerName,
                  m(b.paidPaise),
                  m(b.sharePaise),
                  '${b.netBalancePaise >= 0 ? '+' : '-'}${m(b.netBalancePaise.abs())}',
                ],
            ],
            headerStyle: const pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: _brand),
            cellAlignments: {
              1: pw.Alignment.centerRight,
              2: pw.Alignment.centerRight,
              3: pw.Alignment.centerRight,
            },
          ),
          sectionTitle('Settle-up plan'),
          if (settlements.isEmpty)
            pw.Text(
              'Everyone is square.',
              style: const pw.TextStyle(
                color: _green,
                fontWeight: pw.FontWeight.bold,
              ),
            )
          else
            ...settlements.map(
              (s) => pw.Bullet(
                text:
                    '${names[s.fromTravelerId] ?? '?'} pays ${names[s.toTravelerId] ?? '?'}  ${m(s.amountPaise)}',
                bulletColor: _red,
              ),
            ),
          sectionTitle('All expenses (${group.length})'),
          pw.TableHelper.fromTextArray(
            headers: ['Date', 'Description', 'Category', 'Paid by', 'Amount'],
            data: [
              for (final e in group)
                [
                  dateFmt.format(e.createdAt),
                  e.isPersonal ? '${e.description} (personal)' : e.description,
                  e.category,
                  names[e.paidBy] ?? '?',
                  m(e.amountPaise),
                ],
            ],
            cellStyle: const pw.TextStyle(fontSize: 9),
            headerStyle: const pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: _brand),
            cellAlignments: {4: pw.Alignment.centerRight},
          ),
        ],
      ),
    );
    return doc.save();
  }

  static Future<void> exportAndShare({
    required TripWithDetails trip,
    required List<ExpenseWithSplits> expenses,
  }) async {
    final bytes = await build(trip: trip, expenses: expenses);
    final safeName = trip.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            bytes,
            mimeType: 'application/pdf',
            name: '${safeName}_YeeTrip_report.pdf',
          ),
        ],
        text: '${trip.name} — trip report from YeeTrip',
      ),
    );
  }
}
