import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../auth/presentation/providers/auth_controller.dart';

// ── Data model ────────────────────────────────────────────────────────────────

class _EarningEntry {
  final String bookingNumber;
  final String serviceName;
  final double amount;
  final double taxAmount;
  final DateTime? serviceDate;
  final String? customerName;
  final String paymentMethod;
  final List<Map<String, dynamic>> items;

  const _EarningEntry({
    required this.bookingNumber,
    required this.serviceName,
    required this.amount,
    this.taxAmount = 0,
    this.serviceDate,
    this.customerName,
    this.paymentMethod = 'online',
    this.items = const [],
  });

}

class _EarningsSummary {
  final double total;
  final double today;
  final double thisWeek;
  final double thisMonth;
  final List<_EarningEntry> entries;

  const _EarningsSummary({
    required this.total,
    required this.today,
    required this.thisWeek,
    required this.thisMonth,
    required this.entries,
  });
}

// ── Provider ──────────────────────────────────────────────────────────────────

final _earningsProvider =
    FutureProvider.autoDispose<_EarningsSummary>((ref) async {
  final vendor = ref.watch(currentVendorUserProvider);
  if (vendor == null) {
    return const _EarningsSummary(
        total: 0, today: 0, thisWeek: 0, thisMonth: 0, entries: []);
  }

  final rows = await Supabase.instance.client
      .from('bookings')
      .select(
        'booking_number, total_amount, tax_amount, payment_method, '
        'service_date, created_at, notes, '
        'customers(full_name), '
        'booking_items(service_name, quantity)',
      )
      .eq('vendor_id', vendor.id)
      .eq('status', 'completed')
      .order('created_at', ascending: false);

  final now = DateTime.now();
  final todayMidnight = DateTime(now.year, now.month, now.day);
  final tomorrow = todayMidnight.add(const Duration(days: 1));
  final weekStart =
      todayMidnight.subtract(Duration(days: todayMidnight.weekday - 1));
  final monthStart = DateTime(now.year, now.month);

  double total = 0, todayE = 0, weekE = 0, monthE = 0;
  final entries = <_EarningEntry>[];

  for (final row in rows as List) {
    final m = Map<String, dynamic>.from(row as Map);
    final amount = (m['total_amount'] as num?)?.toDouble() ?? 0.0;
    final taxAmount = (m['tax_amount'] as num?)?.toDouble() ?? 0.0;
    final earned = amount - taxAmount;
    final rawDate = m['service_date'] as String?;
    final serviceDate =
        rawDate != null ? DateTime.tryParse(rawDate) : null;
    final serviceDay = serviceDate != null
        ? DateTime(serviceDate.year, serviceDate.month, serviceDate.day)
        : null;

    final itemsRaw = m['booking_items'] as List? ?? [];
    final itemsList = itemsRaw
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    // Service name: prefer first booking_item, fall back to notes
    String serviceName = '';
    if (itemsList.isNotEmpty) {
      final name = itemsList.first['service_name'] as String? ?? '';
      final qty = (itemsList.first['quantity'] as num?)?.toInt() ?? 1;
      serviceName = qty > 1 ? '$name ×$qty' : name;
      if (itemsList.length > 1) serviceName += ' +${itemsList.length - 1} more';
    }
    if (serviceName.isEmpty) {
      serviceName = (m['notes'] as String?)?.split(' · ').first ?? 'Service';
    }

    final customerRow = m['customers'] as Map<String, dynamic>?;

    total += earned;
    if (serviceDay != null) {
      if (!serviceDay.isBefore(todayMidnight) &&
          serviceDay.isBefore(tomorrow)) todayE += earned;
      if (!serviceDay.isBefore(weekStart)) weekE += earned;
      if (!serviceDay.isBefore(monthStart)) monthE += earned;
    }

    entries.add(_EarningEntry(
      bookingNumber: m['booking_number'] as String? ?? '',
      serviceName: serviceName,
      amount: earned,
      taxAmount: taxAmount,
      serviceDate: serviceDate,
      customerName: customerRow?['full_name'] as String?,
      paymentMethod: m['payment_method'] as String? ?? 'online',
      items: itemsList,
    ));
  }

  return _EarningsSummary(
    total: total,
    today: todayE,
    thisWeek: weekE,
    thisMonth: monthE,
    entries: entries,
  );
});

// ── Show order detail — dialog on wide, bottom sheet on mobile ─────────────────

void _showOrderDetail(BuildContext context, _EarningEntry entry) {
  final isWide = MediaQuery.of(context).size.width >= 720;
  if (isWide) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: _OrderDetailContent(entry: entry),
        ),
      ),
    );
  } else {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (_, controller) => ClipRRect(
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(20)),
          child: _OrderDetailContent(
            entry: entry,
            scrollController: controller,
          ),
        ),
      ),
    );
  }
}

// ── Order detail content (shared between dialog and bottom sheet) ───────────────

class _OrderDetailContent extends StatelessWidget {
  const _OrderDetailContent({required this.entry, this.scrollController});

  final _EarningEntry entry;
  final ScrollController? scrollController;

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _fmtDate(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';

  String _paymentLabel(String method) {
    switch (method.toLowerCase()) {
      case 'cash':
      case 'cod':
        return 'Cash After Service';
      case 'upi_vendor':
        return 'UPI (Vendor Collected)';
      case 'online':
        return 'Online';
      default:
        return method;
    }
  }

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
    final dateStr = entry.serviceDate != null
        ? _fmtDate(entry.serviceDate!.toLocal())
        : '—';

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(20),
      child: ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
        shrinkWrap: scrollController == null,
        children: [
          // ── Handle / header ─────────────────────────────────────────────
          if (scrollController != null)
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12, bottom: 4),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
            child: Row(
              children: [
                const Icon(Icons.receipt_long_outlined,
                    size: 20, color: AppColors.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Order #${entry.bookingNumber}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  color: AppColors.textSecondary,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 20, indent: 20, endIndent: 20),

          // ── Customer & date ─────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: [
                _DetailRow(
                  label: 'Customer',
                  value: entry.customerName ?? '—',
                  icon: Icons.person_outline_rounded,
                ),
                const SizedBox(height: 10),
                _DetailRow(
                  label: 'Service Date',
                  value: dateStr,
                  icon: Icons.calendar_today_outlined,
                ),
                const SizedBox(height: 10),
                _DetailRow(
                  label: 'Payment',
                  value: _paymentLabel(entry.paymentMethod),
                  icon: Icons.payment_outlined,
                ),
              ],
            ),
          ),
          const Divider(height: 24, indent: 20, endIndent: 20),

          // ── Services ────────────────────────────────────────────────────
          if (entry.items.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                'Services',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                  letterSpacing: 0.5,
                ),
              ),
            ),
            ...entry.items.map((item) {
              final name = item['service_name'] as String? ?? 'Service';
              final qty = (item['quantity'] as num?)?.toInt() ?? 1;
              return Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                child: Row(
                  children: [
                    const Icon(Icons.home_repair_service_outlined,
                        size: 14, color: AppColors.textSecondary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    if (qty > 1)
                      Text(
                        '×$qty',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              );
            }),
            const Divider(height: 24, indent: 20, endIndent: 20),
          ],

          // ── You Earned ──────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FFF4),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: const Color(0xFF276749).withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'You Earned',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF276749),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Excluding tax (collected by DODO)',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    fmt.format(entry.amount),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF276749),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(
      {required this.label, required this.value, required this.icon});

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 15, color: AppColors.textSecondary),
        const SizedBox(width: 8),
        SizedBox(
          width: 90,
          child: Text(
            label,
            style: const TextStyle(
                fontSize: 12, color: AppColors.textSecondary),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}

// ── Page ──────────────────────────────────────────────────────────────────────

class EarningsPage extends ConsumerWidget {
  const EarningsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_earningsProvider);

    return async.when(
      loading: () =>
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      error: (e, _) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 40, color: AppColors.error),
            const SizedBox(height: 12),
            Text('Failed to load earnings',
                style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => ref.invalidate(_earningsProvider),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
      data: (summary) => RefreshIndicator(
        onRefresh: () async => ref.invalidate(_earningsProvider),
        child: summary.entries.isEmpty
            ? _EmptyState(summary: summary)
            : _EarningsList(summary: summary),
      ),
    );
  }
}

// ── Empty state ───────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.summary});
  final _EarningsSummary summary;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _SummaryRow(summary: summary),
        const SizedBox(height: 60),
        const Center(
          child: Column(
            children: [
              Icon(Icons.payments_outlined, size: 56, color: AppColors.textHint),
              SizedBox(height: 16),
              Text(
                'No earnings yet',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
              SizedBox(height: 6),
              Text(
                'Completed bookings will appear here.',
                style: TextStyle(fontSize: 13, color: AppColors.textHint),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Main list ─────────────────────────────────────────────────────────────────

class _EarningsList extends StatelessWidget {
  const _EarningsList({required this.summary});
  final _EarningsSummary summary;

  @override
  Widget build(BuildContext context) {
    final fmt =
        NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SummaryRow(summary: summary),
                const SizedBox(height: 20),
                // Total earnings card
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF1A1A2E), Color(0xFF16213E)],
                    ),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                            Icons.account_balance_wallet_rounded,
                            size: 22,
                            color: Colors.white),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Total Earnings',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white70,
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                fmt.format(summary.total),
                                style: const TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${summary.entries.length} order${summary.entries.length == 1 ? '' : 's'}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white54,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Order History',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ),
          ),
        ),
        SliverList.separated(
          itemCount: summary.entries.length,
          separatorBuilder: (_, __) =>
              const Divider(height: 1, indent: 16, endIndent: 16),
          itemBuilder: (context, i) =>
              _EarningTile(entry: summary.entries[i]),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

// ── Summary row (Today / This Week / This Month) ──────────────────────────────

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.summary});
  final _EarningsSummary summary;

  @override
  Widget build(BuildContext context) {
    final fmt =
        NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
    return Row(
      children: [
        _SummaryCard(label: 'Today', value: fmt.format(summary.today)),
        const SizedBox(width: 10),
        _SummaryCard(label: 'This Week', value: fmt.format(summary.thisWeek)),
        const SizedBox(width: 10),
        _SummaryCard(label: 'This Month', value: fmt.format(summary.thisMonth)),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 11, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Individual earning row ────────────────────────────────────────────────────

class _EarningTile extends StatelessWidget {
  const _EarningTile({required this.entry});
  final _EarningEntry entry;

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _fmtDate(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';

  @override
  Widget build(BuildContext context) {
    final fmt =
        NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
    final dateStr =
        entry.serviceDate != null ? _fmtDate(entry.serviceDate!.toLocal()) : '—';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFF0FFF4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.check_circle_outline_rounded,
                size: 20, color: Color(0xFF276749)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.serviceName,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '#${entry.bookingNumber}  ·  $dateStr',
                  style: const TextStyle(
                      fontSize: 11, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            fmt.format(entry.amount),
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Color(0xFF276749),
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton(
            onPressed: () => _showOrderDetail(context, entry),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.textSecondary,
              side: const BorderSide(color: AppColors.border),
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              textStyle: const TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w600),
            ),
            child: const Text('View'),
          ),
        ],
      ),
    );
  }
}
