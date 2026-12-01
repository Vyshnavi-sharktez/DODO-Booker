import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../auth/presentation/providers/auth_controller.dart';

// ── Providers ─────────────────────────────────────────────────────────────────

final _calendarOverridesProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final vendor = ref.watch(currentVendorUserProvider);
  if (vendor == null) return [];
  final rows = await Supabase.instance.client
      .from('vendor_service_requests')
      .select('id, status, request_data, rejection_reason, created_at')
      .eq('vendor_id', vendor.id)
      .eq('request_type', 'calendar_override')
      .order('created_at', ascending: false);
  return List<Map<String, dynamic>>.from(rows as List);
});

// ═════════════════════════════════════════════════════════════════════════════
// VendorCalendarOverridesPage
// ═════════════════════════════════════════════════════════════════════════════

class VendorCalendarOverridesPage extends ConsumerWidget {
  const VendorCalendarOverridesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overridesAsync = ref.watch(_calendarOverridesProvider);
    final isCompact = MediaQuery.sizeOf(context).width < 560;

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: isCompact
                ? const EdgeInsets.fromLTRB(16, 14, 16, 10)
                : const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: isCompact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Calendar Overrides',
                              style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: () => _showRequestForm(context, ref),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('New Override'),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              minimumSize: const Size(0, 38),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              textStyle: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Request temporary availability blocks. Each change requires admin approval.',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Calendar Overrides',
                              style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Request temporary availability blocks. Each change requires admin approval.',
                              style: TextStyle(
                                  fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.icon(
                        onPressed: () => _showRequestForm(context, ref),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('New Override'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 8),
                        ),
                      ),
                    ],
                  ),
          ),
          const Divider(color: AppColors.border),
          Expanded(
            child: overridesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Error: $e',
                      style: const TextStyle(color: AppColors.error),
                      textAlign: TextAlign.center),
                ),
              ),
              data: (overrides) => overrides.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.calendar_month_outlined,
                                size: 48, color: AppColors.textSecondary),
                            SizedBox(height: 12),
                            Text(
                              'No calendar overrides yet.',
                              style:
                                  TextStyle(color: AppColors.textSecondary),
                              textAlign: TextAlign.center,
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Submit a request to block or open dates.',
                              style: TextStyle(
                                  fontSize: 12, color: AppColors.textHint),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    )
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 900),
                        child: ListView.separated(
                          padding: EdgeInsets.fromLTRB(
                              isCompact ? 14 : 16, 12, isCompact ? 14 : 16, 24),
                          itemCount: overrides.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, i) =>
                              _OverrideCard(overrideData: overrides[i]),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  void _showRequestForm(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CalendarOverrideFormDialog(
        onSubmitted: () => ref.invalidate(_calendarOverridesProvider),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// Override card
// ═════════════════════════════════════════════════════════════════════════════

class _OverrideCard extends StatelessWidget {
  const _OverrideCard({required this.overrideData});
  final Map<String, dynamic> overrideData;

  @override
  Widget build(BuildContext context) {
    final data = (overrideData['request_data'] as Map?)
            ?.cast<String, dynamic>() ??
        {};
    final status = overrideData['status'] as String? ?? 'pending';
    final startDate = data['start_date'] as String? ?? '—';
    final endDate = data['end_date'] as String? ?? '—';
    final isFullDay = data['is_full_day'] as bool? ?? true;
    final isAvailable = data['is_available'] as bool? ?? false;
    final reason = data['reason'] as String?;
    final rejection = overrideData['rejection_reason'] as String?;

    final (statusColor, statusLabel) = switch (status) {
      'completed' => (AppColors.success, 'Approved'),
      'rejected' => (AppColors.error, 'Rejected'),
      _ => (const Color(0xFFF59E0B), 'Pending'),
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$startDate → $endDate',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: AppColors.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(color: statusColor.withValues(alpha: 0.4)),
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
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _Chip(isFullDay ? 'Full Day' : 'Time Range'),
              _Chip(isAvailable ? 'Mark Available' : 'Mark Unavailable',
                  color: isAvailable ? AppColors.success : AppColors.error),
            ],
          ),
          if (reason != null && reason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('Reason: $reason',
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
          ],
          if (rejection != null && rejection.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(6),
                border:
                    Border.all(color: AppColors.error.withValues(alpha: 0.3)),
              ),
              child: Text('Rejected: $rejection',
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.error)),
            ),
          ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, {this.color = AppColors.textSecondary});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(label,
          style: TextStyle(fontSize: 11, color: color)),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// Calendar override request form dialog
// ═════════════════════════════════════════════════════════════════════════════

class _CalendarOverrideFormDialog extends ConsumerStatefulWidget {
  const _CalendarOverrideFormDialog({required this.onSubmitted});
  final VoidCallback onSubmitted;

  @override
  ConsumerState<_CalendarOverrideFormDialog> createState() =>
      _CalendarOverrideFormDialogState();
}

class _CalendarOverrideFormDialogState
    extends ConsumerState<_CalendarOverrideFormDialog> {
  DateTime? _startDate;
  DateTime? _endDate;
  bool _isFullDay = true;
  bool _isAvailable = false;
  final _reasonCtrl = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_startDate == null || _endDate == null) {
      setState(() => _error = 'Please select start and end dates.');
      return;
    }
    if (_endDate!.isBefore(_startDate!)) {
      setState(() => _error = 'End date must be on or after start date.');
      return;
    }
    final vendor = ref.read(currentVendorUserProvider);
    if (vendor == null) return;

    setState(() { _saving = true; _error = null; });
    try {
      await Supabase.instance.client.from('vendor_service_requests').insert({
        'vendor_id': vendor.id,
        'service_name': 'Calendar Override',
        'request_type': 'calendar_override',
        'status': 'pending',
        'request_data': {
          'start_date': _startDate!.toIso8601String().substring(0, 10),
          'end_date': _endDate!.toIso8601String().substring(0, 10),
          'is_full_day': _isFullDay,
          'is_available': _isAvailable,
          'reason': _reasonCtrl.text.trim().isEmpty
              ? null
              : _reasonCtrl.text.trim(),
        },
      });
      if (mounted) {
        widget.onSubmitted();
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Calendar override submitted for admin review.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate({required bool isStart}) async {
    final initial = isStart
        ? (_startDate ?? DateTime.now())
        : (_endDate ?? _startDate ?? DateTime.now());
    final first = isStart ? DateTime.now() : (_startDate ?? DateTime.now());

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
        if (_endDate != null && _endDate!.isBefore(picked)) {
          _endDate = picked;
        }
      } else {
        _endDate = picked;
      }
    });
  }

  InputDecoration _inputDeco(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border, width: 0.8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border, width: 0.8),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.4),
        ),
      );

  String _formatDate(DateTime? d) =>
      d == null ? 'Tap to select' : '${d.day}/${d.month}/${d.year}';

  @override
  Widget build(BuildContext context) {
    final isCompact = MediaQuery.sizeOf(context).width < 460;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: EdgeInsets.fromLTRB(isCompact ? 16 : 24, 16, 12, 16),
              decoration: const BoxDecoration(
                color: AppColors.primary,
                borderRadius:
                    BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_month_outlined,
                      color: Colors.white, size: 20),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Request Calendar Override',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded,
                        color: Colors.white70),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),

            // Form
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(isCompact ? 16 : 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                  const Text(
                    'DATE RANGE',
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                        letterSpacing: 0.8),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => _pickDate(isStart: true),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 10),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: _startDate != null
                                    ? AppColors.primary
                                    : AppColors.border,
                                width: _startDate != null ? 1.4 : 0.8,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Start',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondary)),
                                const SizedBox(height: 2),
                                Text(
                                  _formatDate(_startDate),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: _startDate != null
                                        ? AppColors.textPrimary
                                        : AppColors.textHint,
                                    fontWeight: _startDate != null
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Icon(Icons.arrow_forward_rounded,
                            size: 16, color: AppColors.textSecondary),
                      ),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => _pickDate(isStart: false),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 10),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: _endDate != null
                                    ? AppColors.primary
                                    : AppColors.border,
                                width: _endDate != null ? 1.4 : 0.8,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('End',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondary)),
                                const SizedBox(height: 2),
                                Text(
                                  _formatDate(_endDate),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: _endDate != null
                                        ? AppColors.textPrimary
                                        : AppColors.textHint,
                                    fontWeight: _endDate != null
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Full Day Block',
                        style: TextStyle(fontSize: 13)),
                    subtitle: const Text('Block the entire day(s)',
                        style: TextStyle(fontSize: 12)),
                    value: _isFullDay,
                    activeThumbColor: AppColors.primary,
                    onChanged: (v) => setState(() => _isFullDay = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Mark as Available',
                        style: TextStyle(fontSize: 13)),
                    subtitle: Text(
                      _isAvailable
                          ? 'Force-open this period even if globally blocked'
                          : 'Mark this period as unavailable',
                      style: const TextStyle(fontSize: 12),
                    ),
                    value: _isAvailable,
                    activeThumbColor: AppColors.success,
                    onChanged: (v) => setState(() => _isAvailable = v),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _reasonCtrl,
                    maxLines: 3,
                    decoration: _inputDeco('Reason (optional)').copyWith(
                      alignLabelWithHint: true,
                      hintText: 'e.g. Public holiday, personal leave…',
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(_error!,
                        style: const TextStyle(
                            color: AppColors.error, fontSize: 12)),
                  ],
                  ],
                ),
              ),
            ),

            // Footer
            Container(
              padding: EdgeInsets.fromLTRB(
                  isCompact ? 16 : 24, 12, isCompact ? 16 : 24, 16),
              decoration: const BoxDecoration(
                border:
                    Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : _submit,
                    style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary),
                    child: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Text('Submit for Review'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
