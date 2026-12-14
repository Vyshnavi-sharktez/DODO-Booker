import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_theme.dart';
import '../../application/invoice_service.dart';
import '../../../../core/widgets/admin_search_bar.dart';
import '../../../../core/widgets/highlighted_text.dart';
import '../../../auth/application/providers/auth_provider.dart';
import '../../../notifications/application/providers/notifications_providers.dart';
import '../../../vendor_assignment/application/providers/vendor_assignment_providers.dart';
import '../../../vendor_assignment/domain/models/assignment_entry.dart';
import '../../../vendor_assignment/presentation/widgets/assignment_history_dialog.dart';
import '../../../vendors/application/providers/vendors_providers.dart';
import '../../../vendors/domain/models/vendor.dart';
import '../../../settings/application/providers/settings_providers.dart';
import '../../application/providers/bookings_providers.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/booking_item.dart';
import '../../../amc_plans/presentation/widgets/amc_contract_details_dialog.dart';
import '../widgets/booking_details_dialog.dart';
import '../widgets/booking_assignment_dialog.dart';
import '../widgets/booking_edit_dialog.dart';
import '../widgets/create_booking_dialog.dart';
import '../../../../core/rbac/permission_guard.dart';
import '../../../../core/widgets/pagination_bar.dart';

// ── Column widths ─────────────────────────────────────────────────────────────
// Fixed columns sum to 970px. The Actions column uses Expanded (no fixed width)
// so it takes all remaining space. _tableMinWidth reserves 240px for Actions
// (worst-case 6 icons × 40px compact) plus 32px row h-padding (16 each side).

const double _wId = 100;
const double _wCustomer = 140;
const double _wAssigned = 110;
const double _wService = 140;
const double _wDate = 95;
const double _wSlotTime = 110;
const double _wStatus = 110;
const double _wTotal = 90;
const double _wRating = 95; // 20px left-padding + 5×14px stars = 90px minimum; 95 gives buffer
// Actions column is Expanded — no fixed _wActions constant.
const double _tableMinWidth =
    _wId + _wCustomer + _wAssigned + _wService + _wDate + _wSlotTime +
    _wStatus + _wTotal + _wRating + 240 + 32; // 240 min for actions, +32 row padding

// ── Status display config ─────────────────────────────────────────────────────

const _statusConfig = <String, (String, Color, Color)>{
  'pending':                ('Pending',                        Color(0xFFDD6B20), Color(0xFFFEEBC8)),
  'waiting_for_acceptance': ('Waiting for Vendor Acceptance', Color(0xFFDD6B20), Color(0xFFFEEBC8)),
  'assigned':               ('Assigned',                       Color(0xFF3182CE), Color(0xFFEBF8FF)),
  'assigned_to_dodo_team':  ('DODO Assigned',                  Color(0xFF6B46C1), Color(0xFFF3E8FF)),
  'no_vendor_accepted':     ('No Vendor Accepted',             Color(0xFFE53E3E), Color(0xFFFFF5F5)),
  'accepted':               ('Accepted',                       Color(0xFF0369A1), Color(0xFFE0F2FE)),
  'on_the_way':             ('On The Way',                     Color(0xFF4A6FA5), Color(0xFFEBF4FF)),
  'arrived':                ('Arrived',                        Color(0xFF6B46C1), Color(0xFFF3E8FF)),
  'in_progress':            ('In Progress',                    Color(0xFF805AD5), Color(0xFFFAF5FF)),
  'completed':              ('Completed',                      Color(0xFF38A169), Color(0xFFF0FFF4)),
  'rejected':               ('Rejected',                       Color(0xFFC05621), Color(0xFFFEEBC8)),
  'cancelled':              ('Cancelled',                      Color(0xFFE53E3E), Color(0xFFFFF5F5)),
  'payment_failed':         ('Payment Failed',                 Color(0xFFE53E3E), Color(0xFFFFF5F5)),
};

const _allStatuses = [
  'pending',
  'waiting_for_acceptance',
  'assigned',
  'assigned_to_dodo_team',
  'no_vendor_accepted',
  'accepted',
  'on_the_way',
  'arrived',
  'in_progress',
  'completed',
  'rejected',
  'cancelled',
  'payment_failed',
];

// AMC contract-level statuses (values from _AmcContractAggregate.contractStatus)
const _amcStatuses = [
  'upcoming',
  'overdue',
  'assigned',
  'paused',
  'cancellation_requested',
  'cancelled',
  'completed',
  'expired',
];

const _amcStatusLabels = <String, String>{
  'upcoming':               'Upcoming',
  'overdue':                'Overdue',
  'assigned':               'Assigned',
  'paused':                 'Paused',
  'cancellation_requested': 'Cancel Pending',
  'cancelled':              'Cancelled',
  'completed':              'Completed',
  'expired':                'Expired',
};

const _warrantyReworkStatuses = [
  'warranty_pending_approval',
  'pending',
  'assigned',
  'accepted',
  'in_progress',
  'completed',
  'cancelled',
];

const _warrantyReworkStatusLabels = <String, String>{
  'warranty_pending_approval': 'Pending Approval',
  'pending':                   'Pending',
  'assigned':                  'Assigned',
  'accepted':                  'Accepted',
  'in_progress':               'In Progress',
  'completed':                 'Completed',
  'cancelled':                 'Cancelled',
};

// Statuses that admin can still cancel from (active lifecycle)
const _cancellableStatuses = {
  'pending', 'assigned', 'assigned_to_dodo_team', 'accepted', 'on_the_way', 'arrived', 'in_progress',
};

// Statuses where admin can assign / reassign a vendor.
// Excludes accepted + post-acceptance states (vendor is already working)
// and cancelled/completed. Includes rejected so admin can find a new vendor.
const _assignableStatuses = {
  'pending', 'assigned', 'assigned_to_dodo_team', 'rejected',
};

// Sentinel for the "Unassigned" option in the Assigned To filter.
const String _kUnassigned = '__unassigned__';

// ── AMC contract aggregate ────────────────────────────────────────────────────
// Groups all visit bookings for one AMC contract and computes display values.
// No DB changes needed — purely derived from existing Booking fields.

class _AmcContractAggregate {
  final String contractId;
  final String planName;
  final List<Booking> visits; // sorted by amc_visit_number ascending

  const _AmcContractAggregate({
    required this.contractId,
    required this.planName,
    required this.visits,
  });

  int get completedCount =>
      visits.where((v) => v.status == 'completed').length;

  int get totalVisits {
    for (final v in visits) {
      if (v.amcTotalVisits != null && v.amcTotalVisits! > 0) {
        return v.amcTotalVisits!;
      }
    }
    return visits.length;
  }

  Booking? get nextPendingVisit => visits
      .where((v) => v.status != 'completed' && v.status != 'cancelled')
      .firstOrNull;

  DateTime? get nextDueDate => nextPendingVisit?.plannedDueDate;

  String get serviceName {
    if (visits.isEmpty) return '';
    final first = visits.first;
    if (first.items.isNotEmpty) return first.items.first.displayName;
    final notes = first.notes;
    if (notes == null) return '';
    final idx = notes.indexOf(' · ');
    return idx > 0 ? notes.substring(0, idx) : '';
  }

  int get quantity => visits.firstOrNull?.amcQuantity ?? 1;

  // Cancellation request data (from contract join)
  String? get amcContractStatus => visits.firstOrNull?.amcContractStatus;
  String? get cancellationReason => visits.firstOrNull?.cancellationReason;
  String? get cancellationRemarks => visits.firstOrNull?.cancellationRemarks;
  DateTime? get cancellationRequestedAt =>
      visits.firstOrNull?.cancellationRequestedAt;
  String get customerId => visits.firstOrNull?.customerId ?? '';

  // Upcoming / Assigned / Completed / Overdue / Cancellation Pending / Cancelled / Paused
  String get contractStatus {
    final cSt = amcContractStatus;
    if (cSt == 'cancellation_requested') return 'cancellation_requested';
    if (cSt == 'cancelled') return 'cancelled';
    if (cSt == 'paused') return 'paused';
    if (cSt == 'expired') return 'expired';
    final total = totalVisits;
    if (total > 0 && completedCount >= total) return 'completed';
    final next = nextPendingVisit;
    if (next == null) return 'completed';
    if (!next.isUnassigned) return 'assigned';
    final due = nextDueDate;
    if (due != null && due.isBefore(DateTime.now())) return 'overdue';
    return 'upcoming';
  }
}

final _currency = NumberFormat.currency(symbol: '₹', decimalDigits: 0);
final _dateFmt = DateFormat('dd MMM yyyy');
final _weekdayFmt = DateFormat('EEE');

// ── Page ──────────────────────────────────────────────────────────────────────

class BookingsPage extends ConsumerStatefulWidget {
  const BookingsPage({super.key});

  @override
  ConsumerState<BookingsPage> createState() => _BookingsPageState();
}

class _BookingsPageState extends ConsumerState<BookingsPage> {
  int _tab = 0; // 0 = All Bookings, 1 = AMC Bookings
  String _searchQuery = '';
  String? _statusFilter;
  String? _assignedToFilter; // null = All, _kUnassigned = Unassigned, vendorId = specific vendor
  DateTime? _dateFilter;
  DateTime? _createdDateFilter;
  int _page = 1;
  static const int _pageSize = 10;

  // ── Helpers ──────────────────────────────────────────────────────────────────

  String _vendorName(String vendorId) {
    if (vendorId.isEmpty) return '';
    final vendors = ref.read(vendorsNotifierProvider).valueOrNull ?? [];
    final match = vendors.where((v) => v.id == vendorId);
    if (match.isEmpty) {
      debugPrint('[Bookings] vendor not found in list (may be deleted)');
      return 'Unknown Vendor';
    }
    return match.first.businessName;
  }

  // ── Filters ──────────────────────────────────────────────────────────────────

  List<Booking> _applyFilters(List<Booking> all) {
    var result = all;
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      result = result
          .where((b) =>
              b.bookingNumber.toLowerCase().contains(q) ||
              (b.customerName?.toLowerCase().contains(q) ?? false) ||
              (b.customerPhone?.toLowerCase().contains(q) ?? false))
          .toList();
    }
    if (_statusFilter != null) {
      if (_statusFilter == 'waiting_for_acceptance') {
        result = result
            .where((b) =>
                b.dispatchStatus == 'dispatching' ||
                (b.status == 'assigned' && b.dispatchStatus != 'accepted'))
            .toList();
      } else if (_statusFilter == 'no_vendor_accepted') {
        result = result
            .where((b) => b.dispatchStatus == 'exhausted')
            .toList();
      } else if (_statusFilter == 'assigned') {
        result = result
            .where((b) =>
                (b.status == 'assigned' && b.dispatchStatus == 'accepted') ||
                b.status == 'accepted')
            .toList();
      } else if (_statusFilter == 'payment_failed') {
        result = result
            .where((b) => b.status == 'cancelled' && b.paymentStatus == 'failed')
            .toList();
      } else if (_statusFilter == 'on_the_way') {
        result = result
            .where((b) => b.status == 'on_the_way' || b.status == 'en_route')
            .toList();
      } else {
        result = result.where((b) => b.status == _statusFilter).toList();
      }
    }
    if (_assignedToFilter == _kUnassigned) {
      result = result.where((b) => b.isUnassigned).toList();
    } else if (_assignedToFilter != null) {
      result =
          result.where((b) => b.vendorId == _assignedToFilter).toList();
    }
    if (_dateFilter != null) {
      result = result.where((b) {
        if (b.serviceDate == null) return false;
        final d = b.serviceDate!;
        return d.year == _dateFilter!.year &&
            d.month == _dateFilter!.month &&
            d.day == _dateFilter!.day;
      }).toList();
    }
    if (_createdDateFilter != null) {
      result = result.where((b) {
        if (b.createdAt == null) return false;
        final d = b.createdAt!.toLocal();
        return d.year == _createdDateFilter!.year &&
            d.month == _createdDateFilter!.month &&
            d.day == _createdDateFilter!.day;
      }).toList();
    }
    return result;
  }

  bool get _hasFilters =>
      _statusFilter != null ||
      _assignedToFilter != null ||
      _dateFilter != null ||
      _createdDateFilter != null;

  List<_AmcContractAggregate> _applyAmcStatusFilter(
      List<_AmcContractAggregate> contracts) {
    if (_statusFilter == null) return contracts;
    return contracts
        .where((agg) => agg.contractStatus == _statusFilter)
        .toList();
  }

  // Groups all AMC bookings by contract and returns contracts whose next visit
  // is within the scheduling window (or has completed visits for history).
  // Pass includeAll: true to bypass the window constraint (used when a status
  // filter is active so all matching contracts are visible regardless of window).
  List<_AmcContractAggregate> _groupAmcContracts(List<Booking> all, int windowDays,
      {bool includeAll = false}) {
    final today = DateTime.now();
    final windowEnd = DateTime(today.year, today.month, today.day)
        .add(Duration(days: windowDays));

    final contractMap = <String, List<Booking>>{};
    for (final b in all) {
      if (!b.isAmc || b.amcContractId == null) continue;
      contractMap.putIfAbsent(b.amcContractId!, () => []).add(b);
    }

    final aggregates = <_AmcContractAggregate>[];
    for (final entry in contractMap.entries) {
      final visits = List<Booking>.from(entry.value)
        ..sort((a, b) =>
            (a.amcVisitNumber ?? 999).compareTo(b.amcVisitNumber ?? 999));
      final planName = visits.firstOrNull?.amcPlanName ?? 'AMC Contract';
      final agg = _AmcContractAggregate(
        contractId: entry.key,
        planName: planName,
        visits: visits,
      );

      final hasCompleted = agg.completedCount > 0;
      final next = agg.nextPendingVisit;
      final inWindow = next != null &&
          (next.serviceDate != null ||
              (agg.nextDueDate != null &&
                  !agg.nextDueDate!.isAfter(windowEnd)));

      final isCancellationPending =
          agg.contractStatus == 'cancellation_requested';

      if (includeAll || hasCompleted || inWindow || isCancellationPending ||
          agg.contractStatus == 'cancelled') {
        aggregates.add(agg);
      }
    }

    aggregates.sort((a, b) {
      final aDate = a.nextDueDate ?? DateTime(9999);
      final bDate = b.nextDueDate ?? DateTime(9999);
      return aDate.compareTo(bDate);
    });

    return aggregates;
  }

  Future<void> _pickDateFilter() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dateFilter ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (picked != null) setState(() { _dateFilter = picked; _page = 1; });
  }

  Future<void> _pickCreatedDateFilter() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _createdDateFilter ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (picked != null) setState(() { _createdDateFilter = picked; _page = 1; });
  }

  // ── Actions ──────────────────────────────────────────────────────────────────

  void _openCreate() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreateBookingDialog(
        onCreate: ({
          required customerId,
          required serviceDate,
          required address,
          notes,
          scheduledTime,
          latitude,
          longitude,
          required items,
          required addons,
          discountAmount = 0.0,
          taxAmount = 0.0,
          couponCode,
        }) async {
          await ref.read(bookingsNotifierProvider.notifier).createBooking(
                customerId: customerId,
                serviceDate: serviceDate,
                address: address,
                notes: notes,
                scheduledTime: scheduledTime,
                latitude: latitude,
                longitude: longitude,
                items: items,
                addons: addons,
                discountAmount: discountAmount,
                taxAmount: taxAmount,
                couponCode: couponCode,
              );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Booking created successfully')),
            );
          }
        },
      ),
    );
  }

  void _openDetails(Booking booking) {
    showDialog(
      context: context,
      builder: (_) => BookingDetailsDialog(
        booking: booking,
        onAssign: _assignableStatuses.contains(booking.status)
            ? () => _openAssignDialog(booking)
            : null,
        allowAssign: _assignableStatuses.contains(booking.status),
      ),
    );
  }

  void _openEditDialog(Booking booking) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => BookingEditDialog(
        booking: booking,
        onAssignRequested: _assignableStatuses.contains(booking.status)
            ? () => _openAssignDialog(booking)
            : null,
      ),
    );
  }

  void _openAssignDialog(Booking booking) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => BookingAssignmentDialog(
        booking: booking,
        onSave: ({
          required assignmentType,
          vendorId,
          dodoTeamId,
          required serviceDate,
          notes,
        }) async {
          debugPrint(
            '[MANUAL_ASSIGN][PAGE] onSave invoked for booking #${booking.bookingNumber} (${booking.id}) '
            'type=$assignmentType, vendorId=$vendorId, serviceDate=$serviceDate',
          );
          final assigneeName = switch (assignmentType) {
            'External Vendor' => _vendorName(vendorId ?? ''),
            'DODO Team' => 'DODO Team',
            _ => 'Unassigned',
          };
          final previousVendorId =
              booking.vendorId.isNotEmpty ? booking.vendorId : null;
          final previousVendorName =
              previousVendorId != null ? _vendorName(previousVendorId) : '';
          final isFirstAssignment = booking.isUnassigned;
          final adminUser = ref.read(currentAdminUserProvider);

          await ref
              .read(bookingsNotifierProvider.notifier)
              .updateBookingAssignment(
                booking.id,
                assignmentType: assignmentType,
                vendorId: vendorId,
                dodoTeamId: dodoTeamId,
                serviceDate: serviceDate,
                notes: notes,
              );

          if (assignmentType == 'External Vendor' &&
              (vendorId?.isNotEmpty ?? false)) {
            try {
              await ref
                  .read(notificationsNotifierProvider.notifier)
                  .createNotification(
                    userType: 'vendor',
                    userId: vendorId!,
                    title: 'New Booking Assigned',
                    message:
                        'You have been assigned booking #${booking.bookingNumber}.',
                    notificationType: isFirstAssignment
                        ? 'vendor_assigned'
                        : 'vendor_reassigned',
                    entityType: 'booking',
                    entityId: booking.id,
                  );
            } catch (_) {}
          }

          // DB trigger fn_notify_customer_vendor_assigned handles the customer
          // notification for the first External Vendor assignment (NULL→non-null
          // vendor_id). Skip app-side creation for that case to avoid duplicates.
          if (assignmentType != 'Unassigned' &&
              !(isFirstAssignment && assignmentType == 'External Vendor')) {
            try {
              await ref
                  .read(notificationsNotifierProvider.notifier)
                  .createNotification(
                    userType: 'customer',
                    userId: booking.customerId,
                    title: isFirstAssignment
                        ? 'Provider Assigned'
                        : 'Provider Reassigned',
                    message: isFirstAssignment
                        ? 'A service provider has been assigned to your booking.'
                        : 'A new service provider has been assigned to your booking.',
                    notificationType: isFirstAssignment
                        ? 'vendor_assigned'
                        : 'vendor_reassigned',
                    entityType: 'booking',
                    entityId: booking.id,
                  );
            } catch (_) {}
          }

          ref
              .read(vendorAssignmentHistoryProvider.notifier)
              .addEntry(AssignmentEntry(
                bookingId: booking.id,
                bookingNumber: booking.bookingNumber,
                previousVendorId: previousVendorId,
                previousVendorName: previousVendorName,
                newVendorId: vendorId ?? '',
                newVendorName: assigneeName,
                assignedAt: DateTime.now(),
                adminName: adminUser?.displayName ?? 'Admin',
              ));

          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  assignmentType == 'Unassigned'
                      ? 'Booking #${booking.bookingNumber} unassigned'
                      : isFirstAssignment
                          ? 'Booking #${booking.bookingNumber} assigned to $assigneeName'
                          : 'Booking #${booking.bookingNumber} reassigned to $assigneeName',
                ),
                backgroundColor: AppColors.success,
              ),
            );
          }
        },
      ),
    );
  }

  void _openHistoryDialog(Booking booking) {
    showDialog(
      context: context,
      builder: (_) => AssignmentHistoryDialog(
        booking: booking,
      ),
    );
  }

  void _openAmcHistory(String contractId, String planName) {
    showDialog(
      context: context,
      builder: (_) => AmcContractDetailsDialog(
        contractId: contractId,
        planName: planName,
      ),
    );
  }

  /// Updates the pending amc_cancellation_requests record for [contractId]
  /// to [newStatus] ('approved' or 'rejected') and sets resolved_at.
  Future<void> _resolveAmcCancellationRequest(
    dynamic client,
    String contractId,
    String newStatus,
  ) async {
    try {
      final rows = await client
          .from('amc_cancellation_requests')
          .select('id')
          .eq('contract_id', contractId)
          .eq('status', 'pending')
          .limit(1);
      if ((rows as List).isNotEmpty) {
        await client.from('amc_cancellation_requests').update({
          'status': newStatus,
          'resolved_at': DateTime.now().toUtc().toIso8601String(),
        }).eq('id', rows.first['id'] as String);
      }
    } catch (_) {}
  }

  Future<void> _approveAmcCancellation(_AmcContractAggregate agg) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Approve Cancellation'),
        content: Text(
          'Approve cancellation of "${agg.planName}"?\n\n'
          'All pending and scheduled visits will be cancelled. '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Approve Cancellation'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final client = Supabase.instance.client;
      // Resolve the cancellation request record (created by customer at submit time)
      await _resolveAmcCancellationRequest(client, agg.contractId, 'approved');
      final updated = await client
          .from('amc_contracts')
          .update({
            'status': 'cancelled',
            if (agg.cancellationReason != null)
              'cancellation_reason': agg.cancellationReason,
            if (agg.cancellationRemarks != null)
              'cancellation_remarks': agg.cancellationRemarks,
            if (agg.cancellationRequestedAt != null)
              'cancellation_requested_at':
                  agg.cancellationRequestedAt!.toUtc().toIso8601String(),
          })
          .eq('id', agg.contractId)
          .select('id');
      if ((updated as List).isEmpty) {
        throw Exception(
            'Contract update failed — apply pending database migrations.');
      }
      await client
          .from('bookings')
          .update({'status': 'cancelled'})
          .eq('amc_contract_id', agg.contractId)
          .inFilter('status', [
            'pending', 'assigned', 'assigned_to_dodo_team', 'accepted',
          ]);
      await client
          .from('amc_scheduling_requests')
          .update({'status': 'cancelled'})
          .eq('amc_contract_id', agg.contractId)
          .eq('status', 'pending');
      if (agg.customerId.isNotEmpty) {
        try {
          await client.from('notifications').insert({
            'user_type': 'customer',
            'user_id': agg.customerId,
            'title': 'AMC Cancellation Approved',
            'message':
                'Your request to cancel the "${agg.planName}" AMC contract has been approved. Your membership is now cancelled.',
            'notification_type': 'amc_cancellation_approved',
            'is_read': false,
            'entity_type': 'amc_contract',
            'entity_id': agg.contractId,
          });
        } catch (_) {}
      }
      ref.read(bookingsNotifierProvider.notifier).refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('AMC contract "${agg.planName}" cancelled.'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            title: const Text('Approval Failed'),
            content: Text('Failed to approve cancellation: $e'),
            actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
          ),
        );
      }
    }
  }

  Future<void> _rejectAmcCancellation(_AmcContractAggregate agg) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Reject Cancellation'),
        content: Text(
          'Reject the cancellation request for "${agg.planName}"?\n\n'
          'The contract will be restored to Active status.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reject Request'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final client = Supabase.instance.client;
      // Resolve the cancellation request record
      await _resolveAmcCancellationRequest(client, agg.contractId, 'rejected');
      await client.from('amc_contracts').update({
        'status': 'active',
        'cancellation_reason': null,
        'cancellation_remarks': null,
        'cancellation_requested_at': null,
      }).eq('id', agg.contractId);
      if (agg.customerId.isNotEmpty) {
        try {
          await client.from('notifications').insert({
            'user_type': 'customer',
            'user_id': agg.customerId,
            'title': 'AMC Cancellation Rejected',
            'message':
                'Your request to cancel the "${agg.planName}" AMC contract has been rejected. Your membership remains active.',
            'notification_type': 'amc_cancellation_rejected',
            'is_read': false,
            'entity_type': 'amc_contract',
            'entity_id': agg.contractId,
          });
        } catch (_) {}
      }
      ref.read(bookingsNotifierProvider.notifier).refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'Cancellation rejected — membership restored to Active.')),
        );
      }
    } catch (e) {
      if (mounted) {
        showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            title: const Text('Rejection Failed'),
            content: Text('Failed to reject: $e'),
            actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
          ),
        );
      }
    }
  }

  Future<void> _confirmCancel(Booking booking) async {
    final reasonController = TextEditingController();
    String? capturedReason;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Cancel Booking'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Cancel booking "${booking.bookingNumber}"?\n\n'
                'The booking will be marked as Cancelled. '
                'This cannot be reversed by the admin.',
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 96,
                child: TextField(
                  controller: reasonController,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  textInputAction: TextInputAction.newline,
                  decoration: const InputDecoration(
                    labelText: 'Cancellation reason (Optional)',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () {
              capturedReason = reasonController.text;
              Navigator.of(ctx).pop(true);
            },
            style: FilledButton.styleFrom(
                backgroundColor: AppColors.error),
            child: const Text('Cancel Booking'),
          ),
        ],
      ),
    );
    reasonController.dispose();
    if (confirmed != true) return;
    final trimmedReason = capturedReason?.trim();
    try {
      await ref
          .read(bookingsNotifierProvider.notifier)
          .cancelBooking(
            booking.id,
            reason: trimmedReason != null && trimmedReason.isNotEmpty
                ? trimmedReason
                : null,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Booking #${booking.bookingNumber} has been cancelled'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            title: const Text('Cancel Failed'),
            content: Text('Failed to cancel booking: $e'),
            actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
          ),
        );
      }
    }
  }

  Future<void> _startDodoService(Booking booking) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Start Service'),
        content: Text(
          'Start service for booking "${booking.bookingNumber}"?\n\n'
          'The DODO Team will be notified that the service is now in progress.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
            child: const Text('Start Service'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(bookingsNotifierProvider.notifier)
          .startDodoTeamService(booking.id);

      // Notify customer that service has started.
      try {
        await ref
            .read(notificationsNotifierProvider.notifier)
            .createNotification(
              userType: 'customer',
              userId: booking.customerId,
              title: 'Service Started',
              message: 'Your service is now in progress by the DODO Team.',
              notificationType: 'vendor_started',
              entityType: 'booking',
              entityId: booking.id,
            );
      } catch (_) {}

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Service started for booking #${booking.bookingNumber}'),
            backgroundColor: AppColors.primary,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            title: const Text('Service Start Failed'),
            content: Text('Failed to start service: $e'),
            actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
          ),
        );
      }
    }
  }

  Future<void> _downloadInvoice(Booking booking) async {
    try {
      await InvoiceService.downloadInvoice(
        booking: booking,
        customerName: booking.customerName ?? '',
        customerPhone: booking.customerPhone?.isNotEmpty == true
            ? booking.customerPhone
            : null,
        assigneeName: booking.vendorName.isNotEmpty ? booking.vendorName : null,
        generatedBy: 'admin',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not generate invoice: $e')),
      );
    }
  }

  Future<void> _confirmDelete(Booking booking) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Delete Booking'),
        content: Text(
          'Delete booking "${booking.bookingNumber}"?\n\n'
          'It will be moved to the Restore Bin and can be recovered from there.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
                backgroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(bookingsNotifierProvider.notifier)
          .deleteBooking(booking.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Booking deleted')),
        );
      }
    } catch (e) {
      if (mounted) {
        showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            title: const Text('Delete Failed'),
            content: Text('Failed to delete booking: $e'),
            actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
          ),
        );
      }
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(bookingsNotifierProvider);
    final allBookings = state.valueOrNull ?? [];
    final normalCount = allBookings.where((b) => !b.isAmc && !b.isWarrantyRework && !b.isInstaHelp).length;
    final reworkCount = allBookings.where((b) => b.isWarrantyRework).length;
    final vendors = ref.watch(vendorsNotifierProvider).valueOrNull ?? [];
    final settings = ref.watch(settingsNotifierProvider).valueOrNull ?? {};
    final windowDays = int.tryParse(
          SettingsNotifier.effectiveValue(settings, 'amc_scheduling_window_days'),
        ) ?? 5;
    final amcWindowCount = state.valueOrNull != null
        ? _groupAmcContracts(state.valueOrNull!, windowDays).length
        : 0;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ───────────────────────────────────────────────────────
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 600;
              return Flex(
                direction: narrow ? Axis.vertical : Axis.horizontal,
                crossAxisAlignment: narrow
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Bookings',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Manage the full booking lifecycle',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  if (narrow)
                    const SizedBox(height: 12)
                  else
                    const Spacer(),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => ref
                            .read(bookingsNotifierProvider.notifier)
                            .refresh(),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Refresh'),
                      ),
                      const SizedBox(width: 10),
                      PermissionGuard(
                        permission: 'booking.create',
                        fallback: const SizedBox.shrink(),
                        child: FilledButton.icon(
                          onPressed: _openCreate,
                          icon: const Icon(Icons.add_rounded, size: 16),
                          label: const Text('New Booking'),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 12),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // ── Tab switcher ─────────────────────────────────────────────────
          Row(
            children: [
              _TabButton(
                label: normalCount > 0 ? 'Normal Bookings ($normalCount)' : 'Normal Bookings',
                icon: Icons.list_alt_rounded,
                selected: _tab == 0,
                onTap: () => setState(() { _tab = 0; _statusFilter = null; _page = 1; }),
              ),
              const SizedBox(width: 8),
              _TabButton(
                label: amcWindowCount > 0
                    ? 'AMC Bookings ($amcWindowCount)'
                    : 'AMC Bookings',
                icon: Icons.autorenew_rounded,
                selected: _tab == 1,
                onTap: () => setState(() { _tab = 1; _statusFilter = null; _page = 1; }),
              ),
              const SizedBox(width: 8),
              _TabButton(
                label: reworkCount > 0
                    ? 'Warranty Reworks ($reworkCount)'
                    : 'Warranty Reworks',
                icon: Icons.shield_rounded,
                selected: _tab == 2,
                onTap: () => setState(() { _tab = 2; _statusFilter = null; _page = 1; }),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Filters ──────────────────────────────────────────────────────
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Search
              AdminSearchBar(
                hintText: 'Search by booking ID, customer name or phone…',
                width: 300,
                onChanged: (q) => setState(() { _searchQuery = q; _page = 1; }),
              ),

              // Status
              SizedBox(
                width: 160,
                child: DropdownButtonFormField<String>(
                  // ignore: deprecated_member_use
                  value: _statusFilter,
                  decoration: const InputDecoration(
                    hintText: 'Status',
                    prefixIcon: Icon(Icons.flag_rounded, size: 18),
                    contentPadding: EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                  ),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('Status')),
                    ...(_tab == 1
                            ? _amcStatuses
                            : _tab == 2
                                ? _warrantyReworkStatuses
                                : _allStatuses)
                        .map(
                      (s) => DropdownMenuItem(
                        value: s,
                        child: Text(
                          _tab == 1
                              ? (_amcStatusLabels[s] ?? s)
                              : _tab == 2
                                  ? (_warrantyReworkStatusLabels[s] ?? s)
                                  : (_statusConfig[s]?.$1 ??
                                      s[0].toUpperCase() + s.substring(1)),
                        ),
                      ),
                    ),
                  ],
                  onChanged: (v) =>
                      setState(() { _statusFilter = v; _page = 1; }),
                ),
              ),

              // Assigned To
              SizedBox(
                width: 180,
                child: DropdownButtonFormField<String>(
                  // ignore: deprecated_member_use
                  value: _assignedToFilter,
                  decoration: const InputDecoration(
                    hintText: 'Assigned To',
                    prefixIcon:
                        Icon(Icons.store_rounded, size: 18),
                    contentPadding: EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                  ),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('Assignments')),
                    const DropdownMenuItem(
                        value: _kUnassigned,
                        child: Text('Unassigned')),
                    ...vendors.map(
                      (v) => DropdownMenuItem(
                        value: v.id,
                        child: Text(
                          v.businessName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (v) =>
                      setState(() { _assignedToFilter = v; _page = 1; }),
                ),
              ),

              // Service Date
              InkWell(
                onTap: _pickDateFilter,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  height: 46,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.calendar_today_rounded,
                          size: 16,
                          color: AppColors.textSecondary),
                      const SizedBox(width: 8),
                      Text(
                        _dateFilter != null
                            ? _dateFmt.format(_dateFilter!)
                            : 'Service Date',
                        style: TextStyle(
                          fontSize: 14,
                          color: _dateFilter != null
                              ? AppColors.textPrimary
                              : AppColors.textSecondary,
                        ),
                      ),
                      if (_dateFilter != null) ...[
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () =>
                              setState(() { _dateFilter = null; _page = 1; }),
                          child: Icon(Icons.close_rounded,
                              size: 14,
                              color: AppColors.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Created Date
              InkWell(
                onTap: _pickCreatedDateFilter,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  height: 46,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: _createdDateFilter != null
                          ? AppColors.primary.withValues(alpha: 0.5)
                          : AppColors.border,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.event_note_rounded,
                          size: 16,
                          color: _createdDateFilter != null
                              ? AppColors.primary
                              : AppColors.textSecondary),
                      const SizedBox(width: 8),
                      Text(
                        _createdDateFilter != null
                            ? _dateFmt.format(_createdDateFilter!)
                            : 'Created Date',
                        style: TextStyle(
                          fontSize: 14,
                          color: _createdDateFilter != null
                              ? AppColors.textPrimary
                              : AppColors.textSecondary,
                        ),
                      ),
                      if (_createdDateFilter != null) ...[
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () =>
                              setState(() { _createdDateFilter = null; _page = 1; }),
                          child: Icon(Icons.close_rounded,
                              size: 14,
                              color: AppColors.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Clear
              if (_hasFilters)
                TextButton.icon(
                  onPressed: () => setState(() {
                    _statusFilter = null;
                    _assignedToFilter = null;
                    _dateFilter = null;
                    _createdDateFilter = null;
                    _page = 1;
                  }),
                  icon: const Icon(Icons.filter_alt_off_rounded,
                      size: 16),
                  label: const Text('Clear'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),

          // ── Table ─────────────────────────────────────────────────────────
          Expanded(
            child: Builder(builder: (_) {
              // Show spinner only on first load (no cached data yet).
              if (state.isLoading && allBookings.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              // Show error only when no previous data to fall back on.
              if (state.hasError && allBookings.isEmpty) {
                final e = state.error!;
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline_rounded,
                          size: 48, color: AppColors.error),
                      const SizedBox(height: 12),
                      Text(
                        'Failed to load bookings',
                        style: TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        e.toString(),
                        style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        onPressed: () => ref
                            .read(bookingsNotifierProvider.notifier)
                            .refresh(),
                        icon: const Icon(Icons.refresh_rounded,
                            size: 16),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                );
              }
              final all = allBookings;
              if (_tab == 0) {
                  // ── Normal Bookings (exclude AMC, Warranty Rework, and InstaHelp) ──────
                  final regular = all.where((b) => !b.isAmc && !b.isWarrantyRework && !b.isInstaHelp).toList();
                  final filtered = _applyFilters(regular);
                  if (regular.isEmpty) {
                    return _EmptyState(
                      message: 'No bookings yet',
                      sub: 'Create a booking or wait for customers to place orders.',
                      onAction: _openCreate,
                      actionLabel: 'New Booking',
                    );
                  }
                  if (filtered.isEmpty) {
                    if (_dateFilter != null) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _DailySummaryCard(date: _dateFilter!, bookings: const <Booking>[]),
                          const SizedBox(height: 16),
                          Expanded(
                            child: _EmptyState(
                              message: 'No bookings for ${DateFormat('dd MMMM yyyy').format(_dateFilter!)}',
                              sub: 'No bookings are scheduled for this date.',
                            ),
                          ),
                        ],
                      );
                    }
                    return _EmptyState(
                      message: 'No bookings match your filters',
                      sub: 'Try adjusting your search or filters.',
                    );
                  }
                  final paged = filtered.skip((_page - 1) * _pageSize).take(_pageSize).toList();
                  if (_dateFilter != null) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _DailySummaryCard(date: _dateFilter!, bookings: filtered),
                        const SizedBox(height: 12),
                        _DateSectionHeader(date: _dateFilter!, count: filtered.length),
                        const SizedBox(height: 8),
                        Expanded(
                          child: _BookingsTable(
                            bookings: paged,
                            totalCount: filtered.length,
                            vendors: vendors,
                            onView: _openDetails,
                            onEdit: _openEditDialog,
                            onAssign: _openAssignDialog,
                            onHistory: _openHistoryDialog,
                            onStartDodoService: _startDodoService,
                            onCancel: _confirmCancel,
                            onDelete: _confirmDelete,
                            onDownloadInvoice: _downloadInvoice,
                            searchQuery: _searchQuery,
                          ),
                        ),
                        PaginationBar(
                          totalItems: filtered.length,
                          currentPage: _page,
                          pageSize: _pageSize,
                          onPageChanged: (p) => setState(() => _page = p),
                        ),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      Expanded(
                        child: _BookingsTable(
                          bookings: paged,
                          totalCount: regular.length,
                          vendors: vendors,
                          onView: _openDetails,
                          onEdit: _openEditDialog,
                          onAssign: _openAssignDialog,
                          onHistory: _openHistoryDialog,
                          onStartDodoService: _startDodoService,
                          onCancel: _confirmCancel,
                          onDelete: _confirmDelete,
                          searchQuery: _searchQuery,
                        ),
                      ),
                      PaginationBar(
                        totalItems: filtered.length,
                        currentPage: _page,
                        pageSize: _pageSize,
                        onPageChanged: (p) => setState(() => _page = p),
                      ),
                    ],
                  );
                } else if (_tab == 1) {
                  // ── AMC Bookings (contract-level) ─────────────────────────
                  final allContracts = _groupAmcContracts(all, windowDays);
                  // When a status filter is active, search across ALL AMC
                  // contracts so statuses like 'paused' or 'expired' whose
                  // visits fall outside the scheduling window are still found.
                  final contracts = _applyAmcStatusFilter(
                    _statusFilter != null
                        ? _groupAmcContracts(all, windowDays, includeAll: true)
                        : allContracts,
                  );
                  if (allContracts.isEmpty) {
                    return _EmptyState(
                      message: 'No AMC contracts in the scheduling queue',
                      sub: 'AMC contracts appear here $windowDays days before the next visit due date.',
                    );
                  }
                  if (contracts.isEmpty) {
                    return _EmptyState(
                      message: 'No AMC contracts match your filters',
                      sub: 'Try adjusting the status filter.',
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _AmcQueueBanner(
                        windowDays: windowDays,
                        totalInWindow: allContracts.length,
                        unit: 'contract',
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: _AmcContractTable(
                          contracts: contracts,
                          vendors: vendors,
                          onAssign: (agg) {
                            final next = agg.nextPendingVisit;
                            if (next != null) _openAssignDialog(next);
                          },
                          onViewHistory: (agg) =>
                              _openAmcHistory(agg.contractId, agg.planName),
                          onApproveCancellation: _approveAmcCancellation,
                          onRejectCancellation: _rejectAmcCancellation,
                        ),
                      ),
                    ],
                  );
                } else {
                  // ── Warranty Rework Bookings ───────────────────────────────
                  final reworks = all.where((b) => b.isWarrantyRework).toList();
                  final filtered = _applyFilters(reworks);
                  if (reworks.isEmpty) {
                    return const _EmptyState(
                      message: 'No warranty rework bookings',
                      sub: 'Warranty claims appear here when submitted. Approve or reject them via Warranty Claims.',
                    );
                  }
                  if (filtered.isEmpty) {
                    return const _EmptyState(
                      message: 'No rework bookings match your filters',
                      sub: 'Try adjusting your search or filters.',
                    );
                  }
                  final paged = filtered.skip((_page - 1) * _pageSize).take(_pageSize).toList();
                  return Column(
                    children: [
                      Expanded(
                        child: _BookingsTable(
                          bookings: paged,
                          totalCount: reworks.length,
                          vendors: vendors,
                          onView: _openDetails,
                          onEdit: _openEditDialog,
                          onAssign: _openAssignDialog,
                          onHistory: _openHistoryDialog,
                          onStartDodoService: _startDodoService,
                          onCancel: null,
                          onDelete: _confirmDelete,
                          searchQuery: _searchQuery,
                        ),
                      ),
                      PaginationBar(
                        totalItems: filtered.length,
                        currentPage: _page,
                        pageSize: _pageSize,
                        onPageChanged: (p) => setState(() => _page = p),
                      ),
                    ],
                  );
                }
            }),
          ),
        ],
      ),
    );
  }
}

// ── Table ──────────────────────────────────────────────────────────────────────

class _BookingsTable extends StatelessWidget {
  final List<Booking> bookings;
  final int totalCount;
  final List<Vendor> vendors;
  final void Function(Booking) onView;
  final void Function(Booking) onEdit;
  final void Function(Booking) onAssign;
  final void Function(Booking) onHistory;
  final void Function(Booking) onStartDodoService;
  final void Function(Booking)? onCancel;
  final void Function(Booking) onDelete;
  final void Function(Booking)? onDownloadInvoice;
  final String searchQuery;

  const _BookingsTable({
    required this.bookings,
    required this.totalCount,
    required this.vendors,
    required this.onView,
    required this.onEdit,
    required this.onAssign,
    required this.onHistory,
    required this.onStartDodoService,
    this.onCancel,
    required this.onDelete,
    this.onDownloadInvoice,
    this.searchQuery = '',
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final tableWidth =
                      constraints.maxWidth < _tableMinWidth
                          ? _tableMinWidth
                          : constraints.maxWidth;
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: tableWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _TableHeader(),
                          const Divider(height: 1),
                          Expanded(
                            child: ListView.separated(
                              key: const PageStorageKey<String>('admin_bookings_regular'),
                              itemCount: bookings.length,
                              separatorBuilder: (_, idx) =>
                                  const Divider(height: 1),
                              itemBuilder: (ctx, i) {
                                final b = bookings[i];
                                return _BookingRow(
                                  key: ValueKey(b.id),
                                  booking: b,
                                  vendors: vendors,
                                  onView: () => onView(b),
                                  onEdit: () => onEdit(b),
                                  onAssign: () => onAssign(b),
                                  onHistory: () => onHistory(b),
                                  onStartDodoService: () => onStartDodoService(b),
                                  onCancel: onCancel != null ? () => onCancel!(b) : null,
                                  onDelete: () => onDelete(b),
                                  onDownloadInvoice: onDownloadInvoice != null
                                      ? () => onDownloadInvoice!(b)
                                      : null,
                                  searchQuery: searchQuery,
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            // Footer count
            Container(
              color: AppColors.background,
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 10),
              child: Text(
                bookings.length == totalCount
                    ? '${bookings.length} booking${bookings.length == 1 ? '' : 's'}'
                    : '${bookings.length} of $totalCount booking${totalCount == 1 ? '' : 's'}',
                style: TextStyle(
                    fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TableHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.background,
      padding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          _Cell('Booking ID', width: _wId, header: true),
          _Cell('Customer', width: _wCustomer, header: true),
          _Cell('Assigned To', width: _wAssigned, header: true),
          _Cell('Service', width: _wService, header: true),
          _Cell('Service Date', width: _wDate, header: true),
          _Cell('Slot Time', width: _wSlotTime, header: true),
          _Cell('Status', width: _wStatus, header: true),
          _Cell('Total', width: _wTotal, header: true, align: TextAlign.right),
          _Cell('Rating', width: _wRating, header: true,
              padding: const EdgeInsets.only(left: 20)),
          Expanded(
            child: Text(
              'ACTIONS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondary,
                letterSpacing: 0.5,
              ),
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _BookingRow extends StatelessWidget {
  final Booking booking;
  final List<Vendor> vendors;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onAssign;
  final VoidCallback onHistory;
  final VoidCallback onStartDodoService;
  final VoidCallback? onCancel;
  final VoidCallback onDelete;
  final VoidCallback? onDownloadInvoice;
  final String searchQuery;

  const _BookingRow({
    super.key,
    required this.booking,
    required this.vendors,
    required this.onView,
    required this.onEdit,
    required this.onAssign,
    required this.onHistory,
    required this.onStartDodoService,
    this.onCancel,
    required this.onDelete,
    this.onDownloadInvoice,
    this.searchQuery = '',
  });

  @override
  Widget build(BuildContext context) {
    final serviceDateStr = booking.serviceDate != null
        ? _dateFmt.format(booking.serviceDate!)
        : '—';
    final plannedDueDate = booking.serviceDate == null
        ? booking.plannedDueDate
        : null;

    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          // Booking ID
          SizedBox(
            width: _wId,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                HighlightedText(
                  text: booking.bookingNumber.isNotEmpty
                      ? booking.bookingNumber
                      : booking.id.substring(0, 8),
                  query: searchQuery,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.accent,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (booking.isWarrantyRework) ...[
                  const SizedBox(height: 2),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFED7D7),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: const Color(0xFFFEB2B2)),
                    ),
                    child: const Text(
                      'WARRANTY REWORK',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF9B2C2C),
                      ),
                    ),
                  ),
                  if (booking.originalBookingNumber != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      'Orig: #${booking.originalBookingNumber}',
                      style: TextStyle(
                        fontSize: 10,
                        color: AppColors.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ],
            ),
          ),

          // Customer
          SizedBox(
            width: _wCustomer,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Tooltip(
                  message: booking.customerName ?? '',
                  child: HighlightedText(
                    text: booking.customerName ?? '—',
                    query: searchQuery,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: booking.customerName != null
                          ? AppColors.textPrimary
                          : AppColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (booking.customerPhone != null) ...[
                  const SizedBox(height: 2),
                  HighlightedText(
                    text: booking.customerPhone!,
                    query: searchQuery,
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),

          // Assigned To
          SizedBox(
            width: _wAssigned,
            child: _AssignedToCell(
              assignmentType: booking.assignmentType,
              vendorId: booking.vendorId,
              dodoTeamId: booking.dodoTeamId,
              vendors: vendors,
              vendorName: booking.vendorName,
            ),
          ),

          // Service
          SizedBox(
            width: _wService,
            child: _ServiceCell(items: booking.items, notes: booking.notes),
          ),

          // Service Date / Planned Due Date
          SizedBox(
            width: _wDate,
            child: plannedDueDate != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _dateFmt.format(plannedDueDate),
                        style: const TextStyle(
                            fontSize: 13, color: AppColors.textPrimary),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const Text(
                        'Planned',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF3182CE),
                        ),
                      ),
                    ],
                  )
                : booking.serviceDate != null
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            serviceDateStr,
                            style: const TextStyle(
                                fontSize: 13, color: AppColors.textPrimary),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            _weekdayFmt.format(booking.serviceDate!),
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF718096),
                            ),
                          ),
                        ],
                      )
                    : Text(
                        '—',
                        style: TextStyle(
                            fontSize: 13, color: AppColors.textSecondary),
                      ),
          ),

          // Slot Time
          SizedBox(
            width: _wSlotTime,
            child: Text(
              booking.scheduledTime ?? '—',
              style: TextStyle(
                fontSize: 12,
                color: booking.scheduledTime != null
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
              ),
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
            ),
          ),

          // Status
          SizedBox(
            width: _wStatus,
            child: _StatusBadge(booking: booking),
          ),

          // Total Amount
          SizedBox(
            width: _wTotal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _currency.format(booking.totalAmount),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                  textAlign: TextAlign.right,
                ),
                const SizedBox(height: 2),
                Text(
                  booking.paymentMethodLabel,
                  style: TextStyle(
                    fontSize: 11,
                    color: booking.isCod
                        ? AppColors.textSecondary
                        : AppColors.primary,
                    fontWeight: FontWeight.w500,
                  ),
                  textAlign: TextAlign.right,
                ),
              ],
            ),
          ),

          // Rating
          SizedBox(
            width: _wRating,
            child: Padding(
              padding: const EdgeInsets.only(left: 20),
              child: booking.review != null
                  ? Tooltip(
                      message: '${booking.review!.rating}/5 stars',
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: _StarRating(rating: booking.review!.rating),
                      ),
                    )
                  : Text(
                      '—',
                      style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary),
                    ),
            ),
          ),

          // Actions — Expanded so it takes remaining row space; no fixed width
          // prevents RenderFlex overflow regardless of how many buttons are shown.
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: onView,
                  icon: Icon(Icons.visibility_rounded,
                      size: 16, color: AppColors.textSecondary),
                  tooltip: 'View details',
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  onPressed: onEdit,
                  icon: Icon(Icons.edit_outlined,
                      size: 16, color: AppColors.textSecondary),
                  tooltip: 'Edit booking',
                  visualDensity: VisualDensity.compact,
                ),
                if (_assignableStatuses.contains(booking.status) &&
                    booking.bookingSource != 'catalog_vendor')
                  IconButton(
                    onPressed: onAssign,
                    icon: Icon(
                      booking.isUnassigned
                          ? Icons.assignment_ind_rounded
                          : Icons.swap_horiz_rounded,
                      size: 16,
                      color: AppColors.accent,
                    ),
                    tooltip: booking.isUnassigned ? 'Assign' : 'Reassign',
                    visualDensity: VisualDensity.compact,
                  ),
                if (const {'dispatching', 'accepted', 'exhausted'}
                    .contains(booking.dispatchStatus))
                  IconButton(
                    onPressed: onHistory,
                    icon: Icon(Icons.history_rounded,
                        size: 16, color: AppColors.textSecondary),
                    tooltip: 'Assignment history',
                    visualDensity: VisualDensity.compact,
                  ),
                if (booking.status == 'assigned_to_dodo_team')
                  IconButton(
                    onPressed: onStartDodoService,
                    icon: Icon(Icons.play_arrow_rounded,
                        size: 16, color: AppColors.primary),
                    tooltip: 'Start Service (DODO Team)',
                    visualDensity: VisualDensity.compact,
                  ),
                if (onCancel != null &&
                    _cancellableStatuses.contains(booking.status) &&
                    !booking.isWarrantyRework)
                  IconButton(
                    onPressed: onCancel,
                    icon: Icon(Icons.cancel_outlined,
                        size: 16, color: AppColors.error),
                    tooltip: 'Cancel booking',
                    visualDensity: VisualDensity.compact,
                  ),
                if (onDownloadInvoice != null &&
                    booking.status == 'completed')
                  IconButton(
                    onPressed: onDownloadInvoice,
                    icon: Icon(Icons.receipt_long_rounded,
                        size: 16, color: AppColors.textSecondary),
                    tooltip: 'Download Invoice',
                    visualDensity: VisualDensity.compact,
                  ),
                IconButton(
                  onPressed: onDelete,
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 16, color: AppColors.error),
                  tooltip: 'Delete',
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Cell widgets ──────────────────────────────────────────────────────────────

class _AssignedToCell extends StatelessWidget {
  final String assignmentType;
  final String vendorId;
  final String dodoTeamId;
  final List<Vendor> vendors;
  final String vendorName;

  const _AssignedToCell({
    required this.assignmentType,
    required this.vendorId,
    required this.dodoTeamId,
    required this.vendors,
    this.vendorName = '',
  });

  @override
  Widget build(BuildContext context) {
    if (assignmentType == 'DODO Team') {
      return Row(
        children: [
          Icon(Icons.groups_rounded, size: 13, color: AppColors.accent),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              'DODO Team',
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.accent,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }

    if (assignmentType == 'Unassigned' || (vendorId.isEmpty && vendorName.isEmpty)) {
      return Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              color: Color(0xFFDD6B20),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Unassigned',
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFFDD6B20),
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }

    // External Vendor
    final vendor = vendors.where((v) => v.id == vendorId).firstOrNull;
    final resolvedName = vendor?.businessName ??
        (vendorName.isNotEmpty ? vendorName : 'Unknown Vendor');

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: const BoxDecoration(
            color: Color(0xFF38A169),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Tooltip(
            message: resolvedName,
            child: Text(
              resolvedName,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }
}

class _ServiceCell extends StatelessWidget {
  final List<BookingItem> items;
  final String? notes;

  const _ServiceCell({required this.items, this.notes});

  /// Extracts the service name from the booking notes field.
  /// Notes are written as "${service.name} · ${slot.label}" by booking_service.
  /// Returns empty string when notes cannot be parsed.
  static String _nameFromNotes(String? notes) {
    if (notes == null || notes.isEmpty) return '';
    final idx = notes.indexOf(' · ');
    return idx > 0 ? notes.substring(0, idx) : '';
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      final fallback = _nameFromNotes(notes);
      final text = Text(
        fallback.isNotEmpty ? fallback : '—',
        style: TextStyle(
            fontSize: 13,
            color: fallback.isNotEmpty
                ? AppColors.textPrimary
                : AppColors.textSecondary),
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      );
      return fallback.isNotEmpty
          ? Tooltip(message: fallback, child: text)
          : text;
    }
    final first = items.first;
    final extra = items.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: first.displayName,
          child: Text(
            first.displayName,
            style: const TextStyle(
                fontSize: 13, color: AppColors.textPrimary),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ),
        if (extra > 0)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFEBF8FF),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '+$extra more',
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF3182CE),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final Booking booking;
  const _StatusBadge({required this.booking});

  @override
  Widget build(BuildContext context) {
    final (label, color, bg) = booking.statusConfig;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: color.withValues(alpha: 0.3)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (booking.isCod) ...[
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: booking.status == 'completed'
                    ? (booking.codCashCollected == true
                        ? const Color(0xFFF0FFF4)
                        : const Color(0xFFFEEBC8))
                    : const Color(0xFFEDF2F7),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: booking.status == 'completed'
                      ? (booking.codCashCollected == true
                          ? const Color(0xFFC6F6D5)
                          : const Color(0xFFFBD38D))
                      : const Color(0xFFCBD5E0),
                ),
              ),
              child: Text(
                booking.status == 'completed'
                    ? (booking.codCashCollected == true
                        ? 'COD: Cash Collected'
                        : 'COD: Pending')
                    : 'COD',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                  color: booking.status == 'completed'
                      ? (booking.codCashCollected == true
                          ? const Color(0xFF2F855A)
                          : const Color(0xFFC05621))
                      : const Color(0xFF4A5568),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _StarRating extends StatelessWidget {
  final int rating;
  const _StarRating({required this.rating});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (i) {
        return Icon(
          i < rating ? Icons.star_rounded : Icons.star_outline_rounded,
          size: 14,
          color: i < rating
              ? const Color(0xFFD69E2E)
              : AppColors.textSecondary.withValues(alpha: 0.4),
        );
      }),
    );
  }
}

// ── Shared cell ───────────────────────────────────────────────────────────────

class _Cell extends StatelessWidget {
  final String text;
  final double width;
  final bool header;
  final TextAlign align;
  final EdgeInsets padding;

  const _Cell(
    this.text, {
    required this.width,
    this.header = false,
    this.align = TextAlign.left,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final style = header
        ? TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: AppColors.textSecondary,
            letterSpacing: 0.5,
          )
        : TextStyle(
            fontSize: 13,
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w400,
          );

    return SizedBox(
      width: width,
      child: Padding(
        padding: padding,
        child: Text(
          text,
          style: style,
          textAlign: align,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

// ── Empty state ───────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  final String message;
  final String sub;
  final VoidCallback? onAction;
  final String? actionLabel;

  const _EmptyState({
    required this.message,
    required this.sub,
    this.onAction,
    this.actionLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.book_online_outlined,
            size: 56,
            color: AppColors.textSecondary.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            sub,
            style: TextStyle(
                fontSize: 13, color: AppColors.textSecondary),
          ),
          if (onAction != null && actionLabel != null) ...[
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(actionLabel!),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── Tab button ────────────────────────────────────────────────────────────────

class _TabButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _TabButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: selected ? Colors.white : AppColors.textSecondary,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── AMC queue info banner ─────────────────────────────────────────────────────

class _AmcQueueBanner extends StatelessWidget {
  final int windowDays;
  final int totalInWindow;
  final String unit;

  const _AmcQueueBanner({
    required this.windowDays,
    required this.totalInWindow,
    this.unit = 'visit',
  });

  @override
  Widget build(BuildContext context) {
    final plural = totalInWindow == 1 ? unit : '${unit}s';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEBF8FF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: const Color(0xFF3182CE).withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.autorenew_rounded,
              size: 15, color: Color(0xFF3182CE)),
          const SizedBox(width: 8),
          Text(
            'AMC ${unit}s due within $windowDays days · '
            '$totalInWindow $plural in queue',
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF2B6CB0),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

// ── AMC contract table ────────────────────────────────────────────────────────

const double _wcContract = 220;
const double _wcProgress = 130;
const double _wcDue = 130;
const double _wcStatus = 140;
const double _amcTableMinWidth = _wcContract + _wcProgress + _wcDue + _wcStatus + 200;

class _AmcContractTable extends StatelessWidget {
  final List<_AmcContractAggregate> contracts;
  final List<Vendor> vendors;
  final void Function(_AmcContractAggregate) onAssign;
  final void Function(_AmcContractAggregate) onViewHistory;
  final void Function(_AmcContractAggregate) onApproveCancellation;
  final void Function(_AmcContractAggregate) onRejectCancellation;

  const _AmcContractTable({
    required this.contracts,
    required this.vendors,
    required this.onAssign,
    required this.onViewHistory,
    required this.onApproveCancellation,
    required this.onRejectCancellation,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final tableWidth = constraints.maxWidth < _amcTableMinWidth
                      ? _amcTableMinWidth
                      : constraints.maxWidth;
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: tableWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _AmcContractTableHeader(),
                          const Divider(height: 1),
                          Expanded(
                            child: ListView.separated(
                              key: const PageStorageKey<String>('admin_bookings_amc'),
                              itemCount: contracts.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (ctx, i) {
                                final c = contracts[i];
                                return _AmcContractRow(
                                  aggregate: c,
                                  onAssign: () => onAssign(c),
                                  onViewHistory: () => onViewHistory(c),
                                  onApproveCancellation: () =>
                                      onApproveCancellation(c),
                                  onRejectCancellation: () =>
                                      onRejectCancellation(c),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Container(
              color: AppColors.background,
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                '${contracts.length} AMC contract${contracts.length == 1 ? '' : 's'}',
                style: TextStyle(
                    fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AmcContractTableHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      color: AppColors.textSecondary,
      letterSpacing: 0.5,
    );
    return Container(
      color: AppColors.background,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          SizedBox(width: _wcContract, child: const Text('CONTRACT', style: style)),
          SizedBox(width: _wcProgress, child: const Text('PROGRESS', style: style)),
          SizedBox(width: _wcDue, child: const Text('NEXT DUE DATE', style: style)),
          SizedBox(width: _wcStatus, child: const Text('STATUS', style: style)),
          const Expanded(
              child: Text('ACTIONS', style: style, textAlign: TextAlign.center)),
        ],
      ),
    );
  }
}

class _AmcContractRow extends StatelessWidget {
  final _AmcContractAggregate aggregate;
  final VoidCallback onAssign;
  final VoidCallback onViewHistory;
  final VoidCallback onApproveCancellation;
  final VoidCallback onRejectCancellation;

  const _AmcContractRow({
    required this.aggregate,
    required this.onAssign,
    required this.onViewHistory,
    required this.onApproveCancellation,
    required this.onRejectCancellation,
  });

  @override
  Widget build(BuildContext context) {
    final agg = aggregate;
    final today = DateTime.now();
    final nextDue = agg.nextDueDate;
    final total = agg.totalVisits;
    final completed = agg.completedCount;
    final progress = total > 0 ? completed / total : 0.0;
    final contractStatus = agg.contractStatus;
    final isCancellationPending = contractStatus == 'cancellation_requested';
    final isCompleted =
        contractStatus == 'completed' || contractStatus == 'cancelled';
    final isPaused = contractStatus == 'paused';
    final isExpired = contractStatus == 'expired';
    final canAssign =
        !isCompleted && !isCancellationPending && !isPaused && !isExpired && agg.nextPendingVisit != null;
    final isOverdue = nextDue != null && nextDue.isBefore(today);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          // Contract
          SizedBox(
            width: _wcContract,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(
                      isCancellationPending
                          ? Icons.cancel_schedule_send_rounded
                          : isPaused
                              ? Icons.pause_circle_rounded
                              : Icons.autorenew_rounded,
                      size: 13,
                      color: isCancellationPending
                          ? const Color(0xFFC05621)
                          : isPaused
                              ? const Color(0xFF6B46C1)
                              : const Color(0xFF3182CE),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        agg.planName,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                if (agg.serviceName.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, left: 18),
                    child: Text(
                      agg.serviceName,
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.textSecondary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (agg.quantity > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, left: 18),
                    child: Text(
                      '×${agg.quantity} units',
                      style: const TextStyle(
                          fontSize: 10,
                          color: Color(0xFF805AD5),
                          fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (isCancellationPending && agg.cancellationReason != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, left: 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Reason: ${agg.cancellationReason}',
                          style: const TextStyle(
                            fontSize: 10,
                            color: Color(0xFFC05621),
                            fontWeight: FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (agg.cancellationRemarks != null &&
                            agg.cancellationRemarks!.isNotEmpty)
                          Text(
                            agg.cancellationRemarks!,
                            style: const TextStyle(
                                fontSize: 10,
                                color: AppColors.textSecondary,
                                fontStyle: FontStyle.italic),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                          ),
                        if (agg.cancellationRequestedAt != null)
                          Text(
                            'Requested: ${_dateFmt.format(agg.cancellationRequestedAt!.toLocal())}',
                            style: const TextStyle(
                                fontSize: 10,
                                color: AppColors.textSecondary),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          // Progress
          SizedBox(
            width: _wcProgress,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$completed / $total Visits',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: progress.clamp(0.0, 1.0),
                    minHeight: 5,
                    backgroundColor: AppColors.border,
                    color: isCompleted
                        ? const Color(0xFF38A169)
                        : const Color(0xFF3182CE),
                  ),
                ),
              ],
            ),
          ),

          // Next Due Date
          SizedBox(
            width: _wcDue,
            child: nextDue != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _dateFmt.format(nextDue),
                        style: TextStyle(
                          fontSize: 13,
                          color: isOverdue
                              ? const Color(0xFFC53030)
                              : AppColors.textPrimary,
                          fontWeight: isOverdue
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                      if (isOverdue)
                        const Text(
                          'Overdue',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFC53030),
                          ),
                        ),
                    ],
                  )
                : Text(
                    isCompleted ? 'All Complete' : '—',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.textSecondary),
                  ),
          ),

          // Status
          SizedBox(
            width: _wcStatus,
            child: _AmcContractStatusBadge(status: agg.contractStatus),
          ),

          // Actions
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: onViewHistory,
                  icon: const Icon(Icons.history_rounded, size: 14),
                  label: const Text('History'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                ),
                if (isCancellationPending) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: onRejectCancellation,
                    icon: const Icon(Icons.undo_rounded, size: 14),
                    label: const Text('Reject'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textSecondary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: onApproveCancellation,
                    icon: const Icon(Icons.check_rounded, size: 14),
                    label: const Text('Approve'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.error,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                  ),
                ] else if (canAssign) ...[
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: onAssign,
                    icon: const Icon(Icons.assignment_ind_rounded, size: 14),
                    label: const Text('Assign Next'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Daily booking summary (shown above table when Service Date filter is set) ──

class _DailySummaryCard extends StatelessWidget {
  final DateTime date;
  final List<Booking> bookings;

  const _DailySummaryCard({required this.date, required this.bookings});

  int _count(bool Function(Booking) test) => bookings.where(test).length;

  static bool _isPending(Booking b) {
    if (b.dispatchStatus == 'exhausted') return true;
    if (b.dispatchStatus == 'dispatching') return true;
    if (b.status == 'assigned' && b.dispatchStatus != 'accepted') return true;
    return b.status == 'pending';
  }

  static bool _isAccepted(Booking b) {
    if (b.status == 'assigned' && b.dispatchStatus == 'accepted') return true;
    return b.status == 'accepted' || b.status == 'assigned_to_dodo_team';
  }

  static bool _isInProgress(Booking b) =>
      b.status == 'in_progress' ||
      b.status == 'on_the_way' ||
      b.status == 'arrived';

  static bool _isCompleted(Booking b) => b.status == 'completed';

  static bool _isCancelled(Booking b) =>
      b.status == 'cancelled' || b.status == 'rejected';

  @override
  Widget build(BuildContext context) {
    final total = bookings.length;
    final pending = _count(_isPending);
    final accepted = _count(_isAccepted);
    final inProgress = _count(_isInProgress);
    final completed = _count(_isCompleted);
    final cancelled = _count(_isCancelled);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.bar_chart_rounded, size: 15, color: AppColors.primary),
              const SizedBox(width: 7),
              Text(
                'Daily Summary · ${DateFormat('dd MMMM yyyy').format(date)}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _DailySummaryTile(
                  label: 'Total',
                  count: total,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DailySummaryTile(
                  label: 'Pending',
                  count: pending,
                  color: const Color(0xFFDD6B20),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DailySummaryTile(
                  label: 'Accepted',
                  count: accepted,
                  color: const Color(0xFF3182CE),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DailySummaryTile(
                  label: 'In Progress',
                  count: inProgress,
                  color: const Color(0xFF805AD5),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DailySummaryTile(
                  label: 'Completed',
                  count: completed,
                  color: const Color(0xFF38A169),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DailySummaryTile(
                  label: 'Cancelled',
                  count: cancelled,
                  color: const Color(0xFFE53E3E),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DailySummaryTile extends StatelessWidget {
  final String label;
  final int count;
  final Color color;

  const _DailySummaryTile({
    required this.label,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$count',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

// ── Section heading (shown between summary and table when date filter is set) ─

class _DateSectionHeader extends StatelessWidget {
  final DateTime date;
  final int count;

  const _DateSectionHeader({required this.date, required this.count});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(Icons.calendar_today_rounded, size: 14, color: AppColors.primary),
        const SizedBox(width: 8),
        Text(
          'Bookings for ${DateFormat('dd MMMM yyyy').format(date)}',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(width: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            '$count booking${count == 1 ? '' : 's'}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.primary,
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────

class _AmcContractStatusBadge extends StatelessWidget {
  final String status;
  const _AmcContractStatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color, bg) = switch (status) {
      'completed' => (
        'Completed',
        const Color(0xFF276749),
        const Color(0xFFF0FFF4)
      ),
      'cancelled' => (
        'Cancelled',
        const Color(0xFFE53E3E),
        const Color(0xFFFFF5F5)
      ),
      'cancellation_requested' => (
        'Cancel Pending',
        const Color(0xFFC05621),
        const Color(0xFFFFF3E0)
      ),
      'paused' => (
        'Paused',
        const Color(0xFF6B46C1),
        const Color(0xFFF3E8FF)
      ),
      'expired' => (
        'Expired',
        const Color(0xFF718096),
        const Color(0xFFEDF2F7)
      ),
      'overdue' => (
        'Overdue',
        const Color(0xFFC53030),
        const Color(0xFFFFF5F5)
      ),
      'assigned' => (
        'Assigned',
        const Color(0xFF3182CE),
        const Color(0xFFEBF8FF)
      ),
      _ => (
        'Upcoming',
        const Color(0xFFDD6B20),
        const Color(0xFFFEEBC8)
      ),
    };
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
