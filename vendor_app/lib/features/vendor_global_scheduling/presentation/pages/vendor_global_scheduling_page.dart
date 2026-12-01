import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../auth/presentation/providers/auth_controller.dart';
import '../../data/vendor_global_scheduling_repository.dart';

class VendorGlobalSchedulingPage extends ConsumerStatefulWidget {
  const VendorGlobalSchedulingPage({super.key});

  @override
  ConsumerState<VendorGlobalSchedulingPage> createState() =>
      _VendorGlobalSchedulingPageState();
}

class _VendorGlobalSchedulingPageState
    extends ConsumerState<VendorGlobalSchedulingPage> {
  late final VendorGlobalSchedulingRepository _repo;

  RealtimeChannel? _channel;

  bool _loading = true;
  bool _saving = false;
  String? _error;

  VendorGlobalSchedulingConfig? _current;
  bool _isEnabled = false;
  late List<bool> _days;
  late TextEditingController _maxBookings;
  String? _startTime;
  String? _endTime;
  late TextEditingController _intervalHours;
  late TextEditingController _intervalMinutes;

  static const _dayLabels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  @override
  void initState() {
    super.initState();
    _repo = VendorGlobalSchedulingRepository(Supabase.instance.client);
    _days = List.filled(7, false);
    _maxBookings = TextEditingController();
    _intervalHours = TextEditingController();
    _intervalMinutes = TextEditingController();
    _intervalHours.addListener(() => setState(() {}));
    _intervalMinutes.addListener(() => setState(() {}));
    _load();
    _subscribeRealtime();
  }

  void _subscribeRealtime() {
    final vendorId =
        ref.read(currentVendorUserProvider)?.id ??
        Supabase.instance.client.auth.currentUser?.id;
    if (vendorId == null) return;
    _channel = Supabase.instance.client
        .channel('global-sched-$vendorId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_global_scheduling',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: vendorId,
          ),
          callback: (_) => _load(),
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_channel != null) Supabase.instance.client.removeChannel(_channel!);
    _maxBookings.dispose();
    _intervalHours.dispose();
    _intervalMinutes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final vendor = ref.read(currentVendorUserProvider);
      if (vendor == null) throw Exception('Not authenticated');
      final cfg = await _repo.fetch(vendor.id);
      if (cfg != null) {
        _applyConfig(cfg);
      } else {
        _applyDefaults();
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Failed to load: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  void _applyConfig(VendorGlobalSchedulingConfig cfg) {
    _current = cfg;
    _isEnabled = cfg.isEnabled;
    _days = List.generate(7, (i) => cfg.workingDays.contains(i));
    _maxBookings.text = cfg.maxBookingsPerSlot.toString();
    _startTime = cfg.slotStartTime;
    _endTime = cfg.slotEndTime;
    _intervalHours.text = cfg.slotIntervalHours.toString();
    _intervalMinutes.text = cfg.slotIntervalMinutes.toString();
  }

  void _applyDefaults() {
    _current = null;
    _isEnabled = false;
    _days = List.generate(7, (i) => [1, 2, 3, 4, 5].contains(i));
    _maxBookings.text = '5';
    _startTime = null;
    _endTime = null;
    _intervalHours.text = '0';
    _intervalMinutes.text = '30';
  }

  // ── Slot generation ───────────────────────────────────────────────────────

  int _toMinutes(String label) {
    final parts = label.split(' ');
    final hp = parts[0].split(':');
    var hour = int.parse(hp[0]);
    final minute = int.parse(hp[1]);
    final isPm = parts[1] == 'PM';
    if (isPm && hour != 12) hour += 12;
    if (!isPm && hour == 12) hour = 0;
    return hour * 60 + minute;
  }

  String _minutesToLabel(int totalMinutes) {
    final hour24 = totalMinutes ~/ 60;
    final minute = totalMinutes % 60;
    final isPm = hour24 >= 12;
    var hour12 = hour24 % 12;
    if (hour12 == 0) hour12 = 12;
    return '${hour12.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')} ${isPm ? 'PM' : 'AM'}';
  }

  String _formatTimeOfDay(TimeOfDay t) {
    final hour = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    final minute = t.minute.toString().padLeft(2, '0');
    final period = t.period == DayPeriod.am ? 'AM' : 'PM';
    return '${hour.toString().padLeft(2, '0')}:$minute $period';
  }

  TimeOfDay _parseLabel(String label) {
    final parts = label.split(' ');
    final hp = parts[0].split(':');
    var hour = int.parse(hp[0]);
    final minute = int.parse(hp[1]);
    if (parts[1] == 'PM' && hour != 12) hour += 12;
    if (parts[1] == 'AM' && hour == 12) hour = 0;
    return TimeOfDay(hour: hour, minute: minute);
  }

  List<String> get _generatedSlots {
    if (_startTime == null || _endTime == null) return [];
    final startMin = _toMinutes(_startTime!);
    final endMin = _toMinutes(_endTime!);
    final iH = int.tryParse(_intervalHours.text.trim()) ?? 0;
    final iM = int.tryParse(_intervalMinutes.text.trim()) ?? 0;
    final interval = iH * 60 + iM;
    if (interval <= 0 || startMin >= endMin) return [];
    final slots = <String>[];
    var current = startMin;
    while (current < endMin) {
      slots.add(_minutesToLabel(current));
      current += interval;
    }
    return slots;
  }

  Future<void> _pickTime({required bool isStart}) async {
    final current = isStart ? _startTime : _endTime;
    final initial = current != null ? _parseLabel(current) : TimeOfDay.now();
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: isStart ? 'Select start time' : 'Select end time',
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: false),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final label = _formatTimeOfDay(picked);
      if (isStart) {
        _startTime = label;
      } else {
        _endTime = label;
      }
      _error = null;
    });
  }

  Future<void> _submit() async {
    final maxVal = int.tryParse(_maxBookings.text.trim());
    if (maxVal == null || maxVal < 1) {
      setState(() => _error = 'Max bookings per slot must be at least 1.');
      return;
    }
    if (_isEnabled) {
      if (!_days.contains(true)) {
        setState(() => _error = 'Select at least one working day.');
        return;
      }
      if (_startTime == null || _endTime == null) {
        setState(() => _error = 'Set a start time and end time.');
        return;
      }
      final iH = int.tryParse(_intervalHours.text.trim()) ?? 0;
      final iM = int.tryParse(_intervalMinutes.text.trim()) ?? 0;
      if (iH * 60 + iM <= 0) {
        setState(() => _error = 'Interval must be at least 1 minute.');
        return;
      }
      if (_generatedSlots.isEmpty) {
        setState(() => _error = 'End time must be after start time to generate slots.');
        return;
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final vendor = ref.read(currentVendorUserProvider);
      if (vendor == null) throw Exception('Not authenticated');

      final iH = int.tryParse(_intervalHours.text.trim()) ?? 0;
      final iM = int.tryParse(_intervalMinutes.text.trim()) ?? 0;
      final slots = (_startTime != null && _endTime != null)
          ? _generatedSlots
          : (_current?.slots ?? <String>[]);

      final saved = await _repo.submit(
        vendorId: vendor.id,
        isEnabled: _isEnabled,
        workingDays: [for (int i = 0; i < 7; i++) if (_days[i]) i],
        maxBookingsPerSlot: maxVal,
        slots: slots,
        slotStartTime: _startTime,
        slotEndTime: _endTime,
        slotIntervalHours: iH,
        slotIntervalMinutes: iM,
      );
      if (mounted) {
        setState(() => _current = saved);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Submitted for admin approval.'),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Submit failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final isCompact = MediaQuery.sizeOf(context).width < 600;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SingleChildScrollView(
        padding: EdgeInsets.all(isCompact ? 14 : 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Global Scheduling',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Configure your default schedule for all your services. '
                'Changes require admin approval before taking effect.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              SizedBox(height: isCompact ? 14 : 20),

              // ── Approval status banner ───────────────────────────────────
              if (_current != null) _buildStatusBanner(_current!.status, _current!.rejectionReason),
              if (_current != null) const SizedBox(height: 16),

              // ── Info banner ──────────────────────────────────────────────
              _InfoBanner(children: [
                _BulletRow(
                  text: 'Your global schedule applies to all your VCS services '
                      'that have no service-level scheduling set.',
                ),
                const SizedBox(height: 4),
                _BulletRow(
                  text: 'Service-level scheduling always overrides this global schedule.',
                ),
                const SizedBox(height: 4),
                _BulletRow(
                  text: 'Submitted changes are pending until an admin approves them.',
                ),
              ]),
              const SizedBox(height: 20),

              // ── Enable toggle ────────────────────────────────────────────
              _Card(
                title: 'Status',
                child: Row(
                  children: [
                    Icon(
                      _isEnabled ? Icons.public_rounded : Icons.public_off_rounded,
                      color: _isEnabled ? AppColors.success : AppColors.textSecondary,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isEnabled ? 'Scheduling Enabled' : 'Scheduling Disabled',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            _isEnabled
                                ? 'Your services will show slots from this schedule.'
                                : 'No global slots will be shown for your services.',
                            style: const TextStyle(
                                fontSize: 12, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: _isEnabled,
                      onChanged: (v) => setState(() => _isEnabled = v),
                      activeTrackColor: AppColors.success,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── Working Days ─────────────────────────────────────────────
              _Card(
                title: 'Working Days',
                child: Row(
                  children: List.generate(
                    7,
                    (i) => Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                            right: i < 6 ? (isCompact ? 4 : 8) : 0),
                        child: _DayChip(
                          label: _dayLabels[i],
                          selected: _days[i],
                          onTap: () => setState(() => _days[i] = !_days[i]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // ── Max Bookings ─────────────────────────────────────────────
              _Card(
                title: 'Max Bookings per Slot',
                child: TextFormField(
                  controller: _maxBookings,
                  decoration: InputDecoration(
                    hintText: 'e.g. 5',
                    suffixText: 'bookings',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8)),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                ),
              ),
              const SizedBox(height: 16),

              // ── Slot Generator ───────────────────────────────────────────
              _Card(
                title: 'Slot Generator',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _TimeRow(
                      label: 'Start Time',
                      value: _startTime,
                      onTap: () => _pickTime(isStart: true),
                    ),
                    const Divider(height: 20, color: AppColors.border),
                    _TimeRow(
                      label: 'End Time',
                      value: _endTime,
                      onTap: () => _pickTime(isStart: false),
                    ),
                    const Divider(height: 20, color: AppColors.border),
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 10,
                        children: [
                          const Text('Interval',
                              style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w500)),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: isCompact ? 54 : 64,
                                child: TextField(
                                  controller: _intervalHours,
                                  textAlign: TextAlign.center,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly
                                  ],
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 10),
                                    border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8)),
                                    hintText: '0',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Text('hr',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary)),
                              const SizedBox(width: 10),
                              SizedBox(
                                width: isCompact ? 54 : 64,
                                child: TextField(
                                  controller: _intervalMinutes,
                                  textAlign: TextAlign.center,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly
                                  ],
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 10),
                                    border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8)),
                                    hintText: '30',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Text('min',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── Generated slots preview ──────────────────────────────────
              _Card(
                title: 'Generated Slots',
                child: _generatedSlots.isEmpty
                    ? const Text(
                        'Configure start time, end time, and interval above to preview slots.',
                        style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                            height: 1.5),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_generatedSlots.length} slot${_generatedSlots.length == 1 ? '' : 's'} will be generated',
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: _generatedSlots
                                .map((s) => Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: AppColors.primary
                                            .withValues(alpha: 0.08),
                                        borderRadius:
                                            BorderRadius.circular(20),
                                        border: Border.all(
                                            color: AppColors.primary
                                                .withValues(alpha: 0.25)),
                                      ),
                                      child: Text(
                                        s,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ))
                                .toList(),
                          ),
                        ],
                      ),
              ),

              if (_error != null) ...[
                const SizedBox(height: 16),
                _ErrorBanner(message: _error!),
              ],
              const SizedBox(height: 24),

              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _saving ? null : _submit,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: AppColors.primary,
                  ),
                  child: _saving
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Text(
                          'Submit for Approval',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBanner(String status, String? reason) {
    final Color bg;
    final Color border;
    final Color text;
    final IconData icon;
    final String title;
    final String subtitle;

    switch (status) {
      case 'approved':
        bg = AppColors.success.withValues(alpha: 0.08);
        border = AppColors.success.withValues(alpha: 0.4);
        text = AppColors.success;
        icon = Icons.check_circle_outline_rounded;
        title = 'Approved';
        subtitle = 'Your global scheduling is live and active.';
      case 'rejected':
        bg = AppColors.error.withValues(alpha: 0.08);
        border = AppColors.error.withValues(alpha: 0.4);
        text = AppColors.error;
        icon = Icons.cancel_outlined;
        title = 'Rejected';
        subtitle = reason?.isNotEmpty == true
            ? 'Reason: $reason'
            : 'Your submission was rejected. Update and resubmit.';
      default:
        bg = const Color(0xFFFFF8E1);
        border = const Color(0xFFFFB300);
        text = const Color(0xFFE65100);
        icon = Icons.hourglass_empty_rounded;
        title = 'Pending Approval';
        subtitle = 'Your scheduling config is awaiting admin review.';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Icon(icon, color: text, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: text)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Shared widgets ─────────────────────────────────────────────────────────────

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isCompact = MediaQuery.sizeOf(context).width < 600;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isCompact ? 14 : 20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded,
                  color: AppColors.primary, size: 16),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'How vendor global scheduling works',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

class _BulletRow extends StatelessWidget {
  const _BulletRow({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 5),
          child: Icon(Icons.circle, size: 5, color: AppColors.textSecondary),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text,
              style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  height: 1.5)),
        ),
      ],
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip(
      {required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
              color: selected ? AppColors.primary : AppColors.border),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _TimeRow extends StatelessWidget {
  const _TimeRow(
      {required this.label, required this.value, required this.onTap});
  final String label;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w500)),
            ),
            const SizedBox(width: 8),
            Text(
              value ?? 'Tap to set',
              style: TextStyle(
                fontSize: 14,
                fontWeight:
                    value != null ? FontWeight.w600 : FontWeight.normal,
                color: value != null
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.access_time_rounded,
                size: 15, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: AppColors.error, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message,
                style: TextStyle(color: AppColors.error, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}
