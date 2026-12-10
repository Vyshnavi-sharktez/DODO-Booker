import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/theme/app_theme.dart';
import '../providers/vendor_scheduling_providers.dart';

class VendorGlobalSchedulingApprovalsPage extends ConsumerStatefulWidget {
  const VendorGlobalSchedulingApprovalsPage({super.key});

  @override
  ConsumerState<VendorGlobalSchedulingApprovalsPage> createState() =>
      _VendorGlobalSchedulingApprovalsPageState();
}

class _VendorGlobalSchedulingApprovalsPageState
    extends ConsumerState<VendorGlobalSchedulingApprovalsPage> {
  final _client = Supabase.instance.client;
  RealtimeChannel? _channel;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  String _filter = 'all'; // all | pending | approved | rejected

  @override
  void initState() {
    super.initState();
    _load();
    _channel = _client
        .channel('admin-global-sched')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_global_scheduling',
          callback: (_) => _load(),
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_channel != null) _client.removeChannel(_channel!);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      List<dynamic> data;
      if (_filter == 'all') {
        data = await _client
            .from('vendor_global_scheduling')
            .select('*, vendors(id, business_name)')
            .order('updated_at', ascending: false);
      } else {
        data = await _client
            .from('vendor_global_scheduling')
            .select('*, vendors(id, business_name)')
            .eq('status', _filter)
            .order('updated_at', ascending: false);
      }
      _rows = List<Map<String, dynamic>>.from(data);
    } catch (e) {
      _error = 'Failed to load: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _approve(String vendorId) async {
    try {
      await _client.rpc('admin_approve_vendor_global_scheduling', params: {
        'p_vendor_id': vendorId,
      });
      if (mounted) {
        ref.invalidate(pendingVendorSchedulingCountProvider);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Approved.'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ));
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Approve failed: $e'),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  Future<void> _reject(String vendorId, String vendorName) async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reject scheduling for $vendorName'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Provide a reason (optional):'),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              maxLines: 3,
              decoration: InputDecoration(
                hintText: 'e.g. Working hours too broad',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                contentPadding: const EdgeInsets.all(12),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _client.rpc('admin_reject_vendor_global_scheduling', params: {
        'p_vendor_id': vendorId,
        'p_reason': controller.text.trim(),
      });
      if (mounted) {
        ref.invalidate(pendingVendorSchedulingCountProvider);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Rejected.'),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ));
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Reject failed: $e'),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            color: AppColors.background,
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Vendor Global Scheduling',
                        style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Review and approve vendor-submitted global scheduling configurations.',
                        style: TextStyle(
                            fontSize: 13, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                _FilterChips(
                  selected: _filter,
                  onChanged: (v) {
                    setState(() => _filter = v);
                    _load();
                  },
                ),
                const SizedBox(width: 12),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: _load,
                  tooltip: 'Refresh',
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: AppColors.error, size: 36),
            const SizedBox(height: 12),
            Text(_error!,
                style: const TextStyle(color: AppColors.textSecondary)),
            const SizedBox(height: 12),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (_rows.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule_outlined,
                size: 40, color: AppColors.textSecondary),
            const SizedBox(height: 12),
            Text(
              _filter == 'pending'
                  ? 'No pending requests.'
                  : 'No vendor scheduling configs found.',
              style:
                  const TextStyle(fontSize: 14, color: AppColors.textSecondary),
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(24),
      itemCount: _rows.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (_, i) => _buildCard(_rows[i]),
    );
  }

  Widget _buildCard(Map<String, dynamic> row) {
    final vendorId = row['vendor_id'] as String;
    final vendorName =
        (row['vendors'] as Map?)?['business_name'] as String? ?? vendorId;
    final status = row['status'] as String;
    final isEnabled = (row['is_enabled'] as bool?) ?? false;
    final slots = (row['slots'] as List?)?.cast<String>() ?? [];
    final workingDays = (row['working_days'] as List?)
            ?.map((e) => (e as num).toInt())
            .toList() ??
        [];
    final maxBookings = (row['max_bookings_per_slot'] as num?)?.toInt() ?? 5;
    final startTime = row['slot_start_time'] as String?;
    final endTime = row['slot_end_time'] as String?;
    final rejectionReason = row['rejection_reason'] as String?;
    final updatedAt = row['updated_at'] != null
        ? DateFormat('dd MMM yyyy, HH:mm')
            .format(DateTime.parse(row['updated_at'] as String).toLocal())
        : null;

    const dayLabels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

    final Color statusColor;
    final Color statusBg;
    final String statusLabel;
    switch (status) {
      case 'approved':
        statusColor = AppColors.success;
        statusBg = AppColors.success.withValues(alpha: 0.1);
        statusLabel = 'Approved';
      case 'rejected':
        statusColor = AppColors.error;
        statusBg = AppColors.error.withValues(alpha: 0.1);
        statusLabel = 'Rejected';
      default:
        statusColor = const Color(0xFFE65100);
        statusBg = const Color(0xFFFFF8E1);
        statusLabel = 'Pending';
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: () =>
                          context.push('/dashboard/vendors/$vendorId'),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            vendorName,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                                decoration: TextDecoration.underline,
                                decorationColor: AppColors.primary),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.open_in_new_rounded,
                              size: 13, color: AppColors.primary),
                        ],
                      ),
                    ),
                    if (updatedAt != null)
                      Text(
                        'Updated $updatedAt',
                        style: const TextStyle(
                            fontSize: 11, color: AppColors.textSecondary),
                      ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                      color: statusColor.withValues(alpha: 0.4)),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: statusColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 14),

          // Config summary
          _InfoRow(
            label: 'Scheduling',
            value: isEnabled ? 'Enabled' : 'Disabled',
            valueColor: isEnabled ? AppColors.success : AppColors.textSecondary,
          ),
          const SizedBox(height: 6),
          _InfoRow(
            label: 'Working Days',
            value: workingDays.isEmpty
                ? 'None'
                : workingDays.map((d) => dayLabels[d]).join(', '),
          ),
          const SizedBox(height: 6),
          _InfoRow(
            label: 'Time Range',
            value: (startTime != null && endTime != null)
                ? '$startTime – $endTime'
                : 'Not set',
          ),
          const SizedBox(height: 6),
          _InfoRow(
            label: 'Max Bookings / Slot',
            value: '$maxBookings',
          ),
          const SizedBox(height: 6),
          _InfoRow(
            label: 'Slots',
            value: slots.isEmpty
                ? 'None'
                : '${slots.length} slot${slots.length == 1 ? '' : 's'}',
          ),

          if (slots.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: slots
                  .take(10)
                  .map((s) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color:
                                  AppColors.primary.withValues(alpha: 0.25)),
                        ),
                        child: Text(
                          s,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primary),
                        ),
                      ))
                  .toList(),
            ),
            if (slots.length > 10)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '+${slots.length - 10} more',
                  style: const TextStyle(
                      fontSize: 11, color: AppColors.textSecondary),
                ),
              ),
          ],

          if (rejectionReason?.isNotEmpty == true) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(8),
                border:
                    Border.all(color: AppColors.error.withValues(alpha: 0.25)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline,
                      size: 14, color: AppColors.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Rejection reason: $rejectionReason',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (status == 'pending') ...[
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: () => _reject(vendorId, vendorName),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.error,
                    side: const BorderSide(color: AppColors.error),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 10),
                  ),
                  child: const Text('Reject'),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: () => _approve(vendorId),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.success,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 10),
                  ),
                  child: const Text('Approve'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.selected, required this.onChanged});
  final String selected;
  final ValueChanged<String> onChanged;

  static const _optionValues = ['all', 'pending', 'approved', 'rejected'];
  static const _optionLabels = ['All', 'Pending', 'Approved', 'Rejected'];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: List.generate(_optionValues.length, (i) {
        final value = _optionValues[i];
        final label = _optionLabels[i];
        return Padding(
          padding: const EdgeInsets.only(left: 6),
          child: GestureDetector(
            onTap: () => onChanged(value),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: selected == value
                    ? AppColors.primary
                    : AppColors.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: selected == value
                        ? AppColors.primary
                        : AppColors.border),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected == value
                      ? Colors.white
                      : AppColors.textSecondary,
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value, this.valueColor});
  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 160,
          child: Text(
            label,
            style: const TextStyle(
                fontSize: 12, color: AppColors.textSecondary),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: valueColor ?? AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
