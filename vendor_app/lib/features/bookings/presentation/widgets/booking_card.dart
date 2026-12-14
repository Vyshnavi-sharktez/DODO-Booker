import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../core/utils/format_utils.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/booking_item.dart';
import '../../../auth/presentation/providers/auth_controller.dart';
import '../providers/bookings_provider.dart';
import 'booking_status_badge.dart';
import 'cod_cash_confirmation_dialog.dart';
import 'dispatch_countdown_timer.dart';
import 'reject_dialog.dart';
import 'service_photo_sheet.dart';
import '../../../call_bridge/services/call_bridge_service.dart';
import '../../../call_bridge/widgets/call_bridge_dialog.dart';
import '../../../../core/services/local_notification_service.dart';
import 'instahelp_timer_widget.dart';

class BookingCard extends ConsumerStatefulWidget {
  const BookingCard({super.key, required this.booking});

  final Booking booking;

  @override
  ConsumerState<BookingCard> createState() => _BookingCardState();
}

class _BookingCardState extends ConsumerState<BookingCard> {
  bool _updating = false;
  bool _rejecting = false;
  bool _calling = false;

  // Mirrors the booking's new status immediately after any successful API call,
  // so the correct next-step UI appears without waiting for the provider refetch.
  Booking? _localBooking;

  // Prefers locally-set state; falls back to the parent-supplied booking.
  Booking get _booking => _localBooking ?? widget.booking;

  // True while any async action is in-flight — prevents double-taps.
  bool get _busy => _updating || _rejecting;

  // Called by every handler after a successful API call.
  // Updates local state immediately and invalidates the provider in the background.
  void _applyStatusUpdate(String newStatus) {
    if (!mounted) return;
    setState(() => _localBooking = _booking.copyWith(
      status: newStatus,
      dispatchStatus: newStatus == 'accepted' ? 'accepted' : _booking.dispatchStatus,
    ));
    ref.invalidate(vendorBookingsProvider);
  }

  // Returns "#<booking_number>" when available, otherwise "#<first-8-uuid-chars>".
  String get _bookingRef {
    final num = _booking.bookingNumber;
    if (num.isNotEmpty) return '#$num';
    final id = _booking.id;
    return '#${id.length > 8 ? id.substring(0, 8) : id}';
  }

  // Vendor's business name from the auth session, with phone as fallback.
  String get _vendorName {
    final v = ref.read(currentVendorUserProvider);
    return v?.name ?? v?.phone ?? 'Vendor';
  }

  // ── Accept / Start Service ────────────────────────────────────────────────
  // External vendor flow: assigned → Accept Service → accepted → Start Service
  // → in_progress → Complete Service → awaiting_verification → OTP → completed.
  // DODO Team bookings skip accept/start (admin starts the service).

  bool get _isDodoBooking => _booking.isDodoTeam;

  // True when the booking date is still in the future (device local date).
  // Acceptance is blocked until the actual booking date arrives.
  bool get _isBeforeBookingDate {
    final sd = _booking.serviceDate;
    if (sd == null) return false;
    final now = DateTime.now();
    final todayMidnight = DateTime(now.year, now.month, now.day);
    final serviceDay = DateTime(sd.year, sd.month, sd.day);
    return serviceDay.isAfter(todayMidnight);
  }

  String? get _actionLabel {
    if (_isDodoBooking) return null;
    return switch (_booking.status) {
      'pending' || 'assigned' => _booking.isWarrantyRework ? 'Accept Rework' : 'Accept Service',
      'accepted' => "I'm On My Way",
      'en_route' => _booking.isWarrantyRework ? 'Start Rework' : 'Start Service',
      _ => null,
    };
  }

  String? get _targetStatus {
    if (_isDodoBooking) return null;
    return switch (_booking.status) {
      'pending' || 'assigned' => 'accepted',
      'accepted' => 'en_route',
      'en_route' => 'in_progress',
      _ => null,
    };
  }

  Future<void> _handleAction() async {
    final targetStatus = _targetStatus;
    final label = _actionLabel;
    if (targetStatus == null || label == null) return;

    final (title, message, confirmColor) = switch (targetStatus) {
      'accepted' => (
          _booking.isWarrantyRework ? 'Accept Warranty Rework' : 'Accept Service',
          'Accept ${_booking.isWarrantyRework ? "warranty rework " : ""}booking #${_booking.bookingNumber}?\n\n'
              'Confirm that you are available to carry out this service.',
          AppColors.primary,
        ),
      'en_route' => (
          "I'm On My Way",
          'Confirm you are heading to the customer\'s location for booking #${_booking.bookingNumber}.\n\n'
              'The customer will be notified that you are on the way.',
          AppColors.primary,
        ),
      'in_progress' => (
          _booking.isWarrantyRework ? 'Start Warranty Rework' : 'Start Service',
          'Start ${_booking.isWarrantyRework ? "warranty rework " : ""}service for booking #${_booking.bookingNumber}?\n\n'
              'Status will change to In Progress.',
          AppColors.primary,
        ),
      'completed' => (
          'Mark Complete',
          'Mark booking #${_booking.bookingNumber} as complete?\n\n'
              'This action cannot be undone.',
          AppColors.success,
        ),
      _ => ('Confirm', 'Are you sure?', AppColors.primary),
    };

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _ConfirmDialog(
        title: title,
        message: message,
        confirmLabel: label,
        confirmColor: confirmColor,
      ),
    );
    if (confirmed != true || !mounted) return;

    // Starting the service requires at least one "before" photo.
    if (targetStatus == 'in_progress') {
      final photoDone = await ServicePhotoSheet.show(
        context,
        bookingId: _booking.id,
        imageType: 'before',
      );
      if (photoDone != true || !mounted) return;
    }

    setState(() => _updating = true);
    try {
      await ref
          .read(updateBookingStatusUseCaseProvider)
          .call(_booking.id, targetStatus);

      if (targetStatus == 'in_progress') {
        final startTime = DateTime.now();
        if (!mounted) return;
        setState(() => _localBooking = _booking.copyWith(
          status: 'in_progress',
          serviceStartedAt: startTime,
        ));
        ref.invalidate(vendorBookingsProvider);
        // Schedule background alarm notification for instahelp bookings.
        if (_booking.isInstaHelp && _booking.durationMinutes != null) {
          LocalNotificationService.scheduleTimerAlarm(
            bookingId: _booking.id,
            endTime: startTime.add(Duration(minutes: _booking.durationMinutes!)),
            bookingNumber: _booking.bookingNumber,
          ).ignore();
        }
      } else {
        _applyStatusUpdate(targetStatus);
      }

      // Notifications — fire-and-forget; must not block the status update.
      if (targetStatus == 'accepted') {
        final titleAdmin = _booking.isWarrantyRework ? 'Vendor Accepted Warranty Rework' : 'Vendor Accepted Booking';
        final msgAdmin = _booking.isWarrantyRework
            ? 'Vendor $_vendorName accepted warranty rework for booking $_bookingRef.'
            : 'Vendor $_vendorName accepted booking $_bookingRef.';
        ref.read(bookingsRepositoryProvider).createAdminNotification(
          title: titleAdmin,
          message: msgAdmin,
          notificationType: 'vendor_accepted',
          entityId: _booking.id,
        ).ignore();

        final titleCust = _booking.isWarrantyRework ? 'Warranty Rework Accepted' : 'Service Accepted';
        final msgCust = _booking.isWarrantyRework
            ? 'Your technician has accepted the warranty rework request.'
            : 'Your service provider has accepted your booking and will start soon.';
        ref.read(bookingsRepositoryProvider).createCustomerNotification(
          customerId: _booking.customerId,
          title: titleCust,
          message: msgCust,
          notificationType: 'vendor_accepted',
          entityId: _booking.id,
        ).ignore();
      } else if (targetStatus == 'en_route') {
        ref.read(bookingsRepositoryProvider).createAdminNotification(
          title: 'Vendor On the Way',
          message: 'Vendor $_vendorName is on the way to booking $_bookingRef.',
          notificationType: 'vendor_en_route',
          entityId: _booking.id,
        ).ignore();

        ref.read(bookingsRepositoryProvider).createCustomerNotification(
          customerId: _booking.customerId,
          title: 'Technician On The Way',
          message: 'Your technician is heading to your location for booking $_bookingRef.',
          notificationType: 'vendor_en_route',
          entityId: _booking.id,
        ).ignore();
      } else if (targetStatus == 'in_progress') {
        final titleAdmin = _booking.isWarrantyRework ? 'Vendor Started Warranty Rework' : 'Vendor Started Service';
        final msgAdmin = _booking.isWarrantyRework
            ? 'Vendor $_vendorName started work on warranty rework $_bookingRef.'
            : 'Vendor $_vendorName started work on booking $_bookingRef.';
        ref.read(bookingsRepositoryProvider).createAdminNotification(
          title: titleAdmin,
          message: msgAdmin,
          notificationType: 'vendor_started',
          entityId: _booking.id,
        ).ignore();

        final titleCust = _booking.isWarrantyRework ? 'Warranty Rework Started' : 'Service Started';
        final msgCust = _booking.isWarrantyRework
            ? 'Your warranty rework service is now in progress.'
            : 'Your service is now in progress.';
        ref.read(bookingsRepositoryProvider).createCustomerNotification(
          customerId: _booking.customerId,
          title: titleCust,
          message: msgCust,
          notificationType: 'vendor_started',
          entityId: _booking.id,
        ).ignore();
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Booking #${_booking.bookingNumber} updated successfully.',
            ),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Update failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  // ── Initiate OTP completion ───────────────────────────────────────────────

  Future<void> _handleInitiateCompletion() async {
    debugPrint('[OTP] Complete Service tapped — bookingId=${_booking.id}');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const _ConfirmDialog(
        title: 'Complete Service',
        message: 'An OTP will be generated and shown to the customer.\n\n'
            'Ask them to share it with you to confirm service completion.',
        confirmLabel: 'Generate OTP',
        confirmColor: AppColors.success,
      ),
    );
    if (confirmed != true || !mounted) {
      debugPrint('[OTP] Initiate cancelled by user');
      return;
    }

    // Require at least one "after" photo before generating the OTP.
    if (!mounted) return;
    final photoDone = await ServicePhotoSheet.show(
      context,
      bookingId: _booking.id,
      imageType: 'after',
    );
    if (photoDone != true || !mounted) return;

    setState(() => _updating = true);
    try {
      debugPrint('[OTP] Calling initiateCompletion…');
      await ref
          .read(initiateCompletionUseCaseProvider)
          .call(_booking.id);
      debugPrint('[OTP] initiateCompletion succeeded — status=awaiting_verification');
      _applyStatusUpdate('awaiting_verification');

      final providerLabel = _isDodoBooking ? 'DODO Team' : 'the vendor';
      ref.read(bookingsRepositoryProvider).createCustomerNotification(
        customerId: _booking.customerId,
        title: 'OTP for Service Completion',
        message: 'Your service is complete. Open your booking to view the OTP '
            'and share it with $providerLabel.',
        notificationType: 'otp_generated',
        entityId: _booking.id,
      ).ignore();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('OTP sent to customer. Enter it below to complete.'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      debugPrint('[OTP] initiateCompletion ERROR: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to generate OTP: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  // ── Verify customer OTP via dialog ────────────────────────────────────────

  Future<void> _handleShowOtpDialog() async {
    debugPrint('[OTP][DIALOG] Opening — bookingId=${_booking.id}');
    final verified = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _OtpVerifyDialog(
        onVerify: (otp) => ref
            .read(verifyCompletionOtpUseCaseProvider)
            .call(_booking.id, otp),
      ),
    );
    if (verified != true || !mounted) {
      debugPrint('[OTP][DIALOG] Cancelled or unmounted');
      return;
    }

    // COD bookings: datasource only stamped otp_verified_at.
    // Show the cash confirmation dialog before completing the booking.
    if (_booking.isCod && !_booking.isWarrantyRework) {
      debugPrint('[OTP][DIALOG] ✓ OTP verified (COD) — showing cash confirmation');
      await _handleCodCashConfirmationAfterOtp();
      return;
    }

    // Non-COD / warranty rework: datasource already set status=completed.
    debugPrint('[OTP][DIALOG] ✓ Verified — applying completed status');
    _applyStatusUpdate('completed');
    _sendCompletionNotifications();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Booking $_bookingRef completed successfully.'),
          backgroundColor: AppColors.success,
        ),
      );
    }
  }

  // Called immediately after OTP verification for COD bookings.
  // Shows cash confirmation dialog. Dismissal leaves booking in awaiting_verification.
  Future<void> _handleCodCashConfirmationAfterOtp() async {
    if (!mounted) return;
    final collectionMode = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CodCashConfirmationDialog(
        bookingNumber: _booking.bookingNumber,
        totalAmount: _booking.totalAmount,
      ),
    );

    if (collectionMode == null || !mounted) {
      debugPrint('[COD][OTP] Cash dialog dismissed — booking stays in awaiting_verification');
      return;
    }

    setState(() => _updating = true);
    try {
      await ref.read(bookingsRepositoryProvider).completeCodBookingAfterOtp(
            bookingId: _booking.id,
            collectionMode: collectionMode,
          );

      _applyStatusUpdate('completed');

      if (mounted) {
        setState(() {
          _localBooking = _booking.copyWith(
            codCashCollected: true,
            codConfirmedAt: DateTime.now(),
          );
        });
      }

      _sendCompletionNotifications();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Booking $_bookingRef completed and payment collection recorded.'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      debugPrint('[COD][OTP] completeCodBookingAfterOtp ERROR: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to complete booking: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  void _sendCompletionNotifications() {
    final completedBy =
        _isDodoBooking ? 'DODO Team ($_vendorName)' : 'Vendor $_vendorName';
    final titleAdmin = _booking.isWarrantyRework
        ? 'Warranty Rework Completed'
        : 'Booking Completed';
    final msgAdmin = _booking.isWarrantyRework
        ? 'Vendor $_vendorName completed warranty rework $_bookingRef via OTP.'
        : '$completedBy completed booking $_bookingRef via OTP.';
    ref.read(bookingsRepositoryProvider).createAdminNotification(
      title: titleAdmin,
      message: msgAdmin,
      notificationType: 'booking_completed',
      entityId: _booking.id,
    ).ignore();

    final titleCust = _booking.isWarrantyRework
        ? 'Warranty Rework Completed'
        : 'Service Completed';
    final msgCust = _booking.isWarrantyRework
        ? 'Your warranty rework has been completed. Tap to rate your experience.'
        : 'Your service has been completed. Tap to rate your experience.';
    ref.read(bookingsRepositoryProvider).createCustomerNotification(
      customerId: _booking.customerId,
      title: titleCust,
      message: msgCust,
      notificationType: 'booking_completed',
      entityId: _booking.id,
    ).ignore();
  }

  Future<void> _showCodCashConfirmationDialog() async {
    final collectionMode = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CodCashConfirmationDialog(
        bookingNumber: _booking.bookingNumber,
        totalAmount: _booking.totalAmount,
      ),
    );

    if (collectionMode == null || !mounted) return;

    try {
      await ref.read(bookingsRepositoryProvider).completeCodBookingAfterOtp(
            bookingId: _booking.id,
            collectionMode: collectionMode,
          );
      if (mounted) {
        setState(() {
          _localBooking = _booking.copyWith(
            codCashCollected: true,
            codConfirmedAt: DateTime.now(),
          );
        });
        ref.invalidate(vendorBookingsProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('COD cash collection recorded.'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      debugPrint('[COD] completeCodBookingAfterOtp ERROR: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to record cash collection: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  // ── Reject Service ────────────────────────────────────────────────────────

  Future<void> _handleReject() async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) =>
          RejectDialog(bookingNumber: _booking.bookingNumber),
    );
    if (reason == null || !mounted) return;

    setState(() => _rejecting = true);
    try {
      await ref.read(rejectBookingUseCaseProvider).call(
            bookingId: _booking.id,
            rejectionReason: reason,
          );
      _applyStatusUpdate('rejected');

      // Notifications — fire-and-forget; must not block the rejection.
      final titleRejAdmin = _booking.isWarrantyRework ? 'Vendor Rejected Warranty Rework' : 'Vendor Rejected Booking';
      final msgRejAdmin = _booking.isWarrantyRework
          ? 'Vendor $_vendorName rejected warranty rework $_bookingRef.\nReason: $reason'
          : 'Vendor $_vendorName rejected booking $_bookingRef.\nReason: $reason';
      ref.read(bookingsRepositoryProvider).createAdminNotification(
        title: titleRejAdmin,
        message: msgRejAdmin,
        notificationType: 'vendor_rejected',
        entityId: _booking.id,
      ).ignore();

      final titleRejCust = _booking.isWarrantyRework ? 'Warranty Rework Cancelled' : 'Booking Cancelled by Vendor';
      final msgRejCust = _booking.isWarrantyRework
          ? 'Your warranty rework booking $_bookingRef was cancelled by the technician. Reason: $reason'
          : 'Your booking $_bookingRef was cancelled by the vendor. Reason: $reason';
      ref.read(bookingsRepositoryProvider).createCustomerNotification(
        customerId: _booking.customerId,
        title: titleRejCust,
        message: msgRejCust,
        notificationType: 'vendor_rejected',
        entityId: _booking.id,
      ).ignore();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Booking #${_booking.bookingNumber} moved to Rejected.',
            ),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Reject failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _rejecting = false);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final callEnabled =
        ref.watch(callProviderEnabledProvider).valueOrNull ?? false;

    final isAutoDispatching = _booking.dispatchStatus == 'dispatching';

    // Check if dispatch timer has elapsed on client side (only relevant during auto-dispatch)
    final isTimerExpired = isAutoDispatching &&
        _booking.lastDispatchAttemptAt != null &&
        _booking.tierTimeoutSeconds > 0 &&
        DateTime.now().difference(_booking.lastDispatchAttemptAt!.toUtc()).inSeconds >=
            _booking.tierTimeoutSeconds;

    final isDispatchExhausted = _booking.dispatchStatus == 'exhausted';

    final isOfferExpired = isAutoDispatching &&
        _booking.status == 'assigned' &&
        !_isDodoBooking &&
        (isTimerExpired || isDispatchExhausted);

    // Active incoming auto-dispatch offer: ONLY when dispatch_status == 'dispatching'
    final isIncomingAutoDispatchOffer = isAutoDispatching &&
        _booking.status == 'assigned' &&
        !_isDodoBooking &&
        !isOfferExpired;

    // Normal assigned booking (either manual assignment or auto-dispatch offer)
    final isPendingOrAssignedRework = _booking.isWarrantyRework &&
        (_booking.status == 'pending' || _booking.status == 'assigned');
    final isAssigned = (isPendingOrAssignedRework || _booking.status == 'assigned') &&
        !_isDodoBooking &&
        !isOfferExpired;
    final isAccepted = _booking.status == 'accepted' && !_isDodoBooking;
    final isEnRoute = _booking.status == 'en_route' && !_isDodoBooking;
    final isInProgress = _booking.status == 'in_progress';
    final isAwaitingVerification = _booking.status == 'awaiting_verification';
    final showOtpPanel = isAwaitingVerification;
    final isRejected = _booking.status == 'rejected';

    if (isAwaitingVerification) {
      debugPrint('[OTP][BUILD] Card rebuilt — bookingId=${_booking.id} '
          '_busy=$_busy → OTP button ${_busy ? "DISABLED" : "ENABLED"}');
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: isAssigned ? 2 : 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isIncomingAutoDispatchOffer
              ? AppColors.primary
              : (isOfferExpired || isRejected
                  ? AppColors.error.withValues(alpha: 0.35)
                  : AppColors.border),
          width: isIncomingAutoDispatchOffer ? 1.5 : 1.0,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Text(
                    '#${_booking.bookingNumber}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_booking.isWarrantyRework)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFC53030).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFFFEB2B2)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.shield_rounded, size: 12, color: Color(0xFF9B2C2C)),
                              SizedBox(width: 4),
                              Text(
                                'WARRANTY REWORK',
                                style: TextStyle(
                                  color: Color(0xFF9B2C2C),
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (isIncomingAutoDispatchOffer)
                        DispatchCountdownTimer(
                          startTime: _booking.lastDispatchAttemptAt,
                          timeoutSeconds: _booking.tierTimeoutSeconds,
                          onExpired: () async {
                            if (mounted) setState(() {});
                            try {
                              await ref
                                  .read(bookingsRepositoryProvider)
                                  .dispatchBookingNextTier(_booking.id);
                            } catch (_) {}
                            ref.invalidate(vendorBookingsProvider);
                          },
                        ),
                      BookingStatusBadge(
                        status: isOfferExpired
                            ? 'offer_expired'
                            : (isIncomingAutoDispatchOffer ? 'incoming' : _booking.status),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_booking.isWarrantyRework)
              _WarrantyReworkCard(booking: _booking),
            if (isIncomingAutoDispatchOffer) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.bolt_rounded,
                        size: 16, color: AppColors.primary),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'INCOMING DISPATCH OFFER — Action Required',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (isOfferExpired) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.timer_off_outlined,
                        size: 16, color: AppColors.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isDispatchExhausted
                            ? 'OFFER EXPIRED — Dispatch process exhausted'
                            : 'OFFER EXPIRED — Time limit reached',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: AppColors.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),

            if (_booking.effectiveName != null &&
                _booking.effectiveName!.isNotEmpty)
              _CustomerRow(
                name: _booking.effectiveName!,
                phone: _booking.effectivePhone,
                status: _booking.status,
                isBookedForOther: _booking.bookedForPhone?.isNotEmpty == true ||
                    _booking.bookedForName?.isNotEmpty == true,
              ),

            if (_booking.items.isNotEmpty)
              _ServicesBlock(items: _booking.items)
            else if (_booking.notes != null &&
                _booking.notes!.isNotEmpty)
              _InfoRow(
                icon: Icons.home_repair_service_outlined,
                label: _booking.notes!,
              ),
            if (_booking.serviceDate != null)
              _InfoRow(
                icon: Icons.calendar_today_outlined,
                label: _booking.scheduledTime != null
                    ? '${AppDateUtils.formatDisplay(_booking.serviceDate!)}  •  ${_booking.scheduledTime!}'
                    : AppDateUtils.formatDisplay(_booking.serviceDate!),
                maxLines: 2,
              ),
            if (_booking.address != null &&
                _booking.address!.isNotEmpty)
              _InfoRow(
                icon: Icons.location_on_outlined,
                label: _booking.address!,
                maxLines: 2,
              ),

            if (callEnabled && ['accepted', 'en_route', 'in_progress'].contains(_booking.status.toLowerCase())) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.shield_rounded, size: 16, color: AppColors.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _booking.customerName ?? 'Customer',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const Text(
                                'Protected via DODO Virtual Call Bridge',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: AppColors.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _calling ? null : () async {
                          setState(() => _calling = true);
                          try {
                            await CallBridgeDialog.show(
                              context,
                              bookingId: _booking.id,
                              bookingNumber: _booking.bookingNumber,
                              callerRole: 'vendor',
                              recipientName: _booking.effectiveName ?? 'Customer',
                              bookingStatus: _booking.status,
                            );
                          } finally {
                            if (mounted) setState(() => _calling = false);
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          elevation: 0,
                        ),
                        icon: const Icon(Icons.phone_rounded, size: 14),
                        label: const Text(
                          'Call Customer',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // ── Rejection reason banner ───────────────────────────────────
            if (isRejected &&
                (_booking.rejectionReason?.isNotEmpty ?? false)) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.block_rounded,
                        size: 15, color: AppColors.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: RichText(
                        text: TextSpan(
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: AppColors.error),
                          children: [
                            const TextSpan(
                              text: 'Rejected  ',
                              style:
                                  TextStyle(fontWeight: FontWeight.w700),
                            ),
                            TextSpan(
                              text: _booking.rejectionReason ?? '',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            if (_booking.isAmc) ...[
              const SizedBox(height: 8),
              _VendorAmcSection(booking: _booking),
            ],

            const SizedBox(height: 10),
            const Divider(height: 1, color: AppColors.border),
            const SizedBox(height: 10),

            if (_booking.serviceChargeAmount > 0) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Service Charge',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  Text(
                    FormatUtils.currency(_booking.serviceChargeAmount),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    FormatUtils.currency(_booking.totalAmount),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isRejected
                          ? AppColors.textSecondary
                          : AppColors.primary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (isRejected && _booking.rejectedAt != null)
                  Flexible(
                    child: Text(
                      'Rejected ${AppDateUtils.relativeLabel(_booking.rejectedAt!)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.error.withValues(alpha: 0.8),
                      ),
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                    ),
                  )
                else if (_booking.createdAt != null)
                  Flexible(
                    child: Text(
                      AppDateUtils.relativeLabel(_booking.createdAt!),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textHint,
                      ),
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                    ),
                  ),
              ],
            ),

            // ── Actions: Assigned (vendor only) — Accept or Reject ────────
            if (isAssigned) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _handleAction,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: _updating
                      ? const _Spinner(color: Colors.white)
                      : Text(_booking.isWarrantyRework ? 'Accept Rework' : 'Accept Service'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _handleReject,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.error,
                    side: const BorderSide(color: AppColors.error),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: _rejecting
                      ? const _Spinner(color: AppColors.error)
                      : const Icon(Icons.cancel_outlined, size: 16),
                  label: Text(_booking.isWarrantyRework ? 'Reject Rework' : 'Reject Service'),
                ),
              ),
            ],

            // ── Actions: Accepted (vendor only) — I'm On My Way ──────────
            if (isAccepted) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: (_busy || _isBeforeBookingDate) ? null : _handleAction,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF5C6BC0),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: _updating
                      ? const _Spinner(color: Colors.white)
                      : const Icon(Icons.directions_bike_rounded, size: 18),
                  label: _updating
                      ? const SizedBox.shrink()
                      : const Text("I'm On My Way"),
                ),
              ),
              if (_isBeforeBookingDate && _booking.serviceDate != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Service is scheduled for ${AppDateUtils.formatDisplay(_booking.serviceDate!)}.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textHint,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ],

            // ── Actions: En Route (vendor only) — Start Service ───────────
            if (isEnRoute) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _handleAction,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: _updating
                      ? const _Spinner(color: Colors.white)
                      : Text(_booking.isWarrantyRework ? 'Start Rework' : 'Start Service'),
                ),
              ),
            ],

            // ── Actions: In Progress → Complete Service (vendor and DODO Team) ──
            // InstaHelp/Scheduled/CarWash: show countdown timer + End Early / End Service.
            // All other bookings: standard Complete Service button.
            if (isInProgress) ...[
              const SizedBox(height: 12),
              if (_booking.isInstaHelp &&
                  _booking.serviceStartedAt != null &&
                  _booking.durationMinutes != null)
                InstaHelpTimerWidget(
                  booking: _booking,
                  onComplete: _handleInitiateCompletion,
                  busy: _busy,
                )
              else
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy ? null : _handleInitiateCompletion,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.success,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: _updating
                        ? const _Spinner(color: Colors.white)
                        : Text(_booking.isWarrantyRework ? 'Complete Rework' : 'Complete Service'),
                  ),
                ),
            ],

            // ── Actions: Enter OTP (awaiting_verification — both roles) ──────
            if (showOtpPanel) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _handleShowOtpDialog,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.warning,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: const Icon(Icons.lock_clock_rounded, size: 16),
                  label: const Text('Enter Customer OTP'),
                ),
              ),
            ],

            // ── COD Cash Collection Status (completed COD bookings) ────
            if (_booking.status == 'completed' && _booking.isCod && !_booking.isWarrantyRework) ...[
              const SizedBox(height: 12),
              _CodStatusBanner(
                booking: _booking,
                onConfirm: _showCodCashConfirmationDialog,
              ),
            ],

            // Rejected / Completed / Cancelled: no action buttons.
            if (_booking.isCod && _booking.status == 'completed' && !_booking.isWarrantyRework) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _booking.codCashCollected == true
                      ? AppColors.success.withValues(alpha: 0.1)
                      : AppColors.warning.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _booking.codCashCollected == true
                        ? AppColors.success.withValues(alpha: 0.4)
                        : AppColors.warning.withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _booking.codCashCollected == true
                              ? Icons.check_circle_rounded
                              : Icons.pending_actions_rounded,
                          size: 18,
                          color: _booking.codCashCollected == true
                              ? AppColors.success
                              : AppColors.warning,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _booking.codCashCollected == true
                                ? 'COD Cash Collected (₹${_booking.totalAmount.toStringAsFixed(2)})'
                                : 'COD Cash Collection Pending',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: _booking.codCashCollected == true
                                  ? AppColors.success
                                  : AppColors.warning,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_booking.codCashCollected == true) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Confirmed on ${DateFormat('dd MMM yyyy, hh:mm a').format(_booking.codConfirmedAt!.toLocal())}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ] else ...[
                      const SizedBox(height: 8),
                      const Text(
                        'Please confirm once cash payment is collected from the customer.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _showCodCashConfirmationDialog,
                          icon: const Icon(Icons.payments_rounded, size: 16),
                          label: const Text('Confirm Payment Collection'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.warning,
                            side: const BorderSide(color: AppColors.warning),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── Shared widgets ────────────────────────────────────────────────────────────

class _Spinner extends StatelessWidget {
  const _Spinner({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(strokeWidth: 2, color: color),
    );
  }
}

class _CustomerRow extends StatelessWidget {
  const _CustomerRow({
    required this.name,
    required this.status,
    this.phone,
    this.isBookedForOther = false,
  });

  final String name;
  final String? phone;
  final String status;
  final bool isBookedForOther;

  static const _phoneStatuses = {
    'accepted', 'en_route', 'in_progress', 'awaiting_verification',
  };

  Future<void> _onPhoneTap(BuildContext context) async {
    final number = phone!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Call customer?'),
        content: Text('Call $number?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Call'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final uri = Uri(scheme: 'tel', path: number);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showPhone = _phoneStatuses.contains(status) &&
        (phone?.isNotEmpty ?? false);
    final prefix = isBookedForOther ? 'Booked for' : 'Customer';

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.person_outline_rounded, size: 16, color: AppColors.textHint),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$prefix: $name',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                if (showPhone)
                  GestureDetector(
                    onTap: () => _onPhoneTap(context),
                    child: Text(
                      'Ph no: ${phone!}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.primary,
                        decoration: TextDecoration.underline,
                        decorationColor: AppColors.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    this.maxLines = 1,
  });

  final IconData icon;
  final String label;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: AppColors.textHint),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

// Renders all booking items as labelled rows with icon.
class _ServicesBlock extends StatelessWidget {
  const _ServicesBlock({required this.items});
  final List<BookingItem> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.home_repair_service_outlined,
              size: 16, color: AppColors.textHint),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (items.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${items.length} services',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ...items.expand(
                  (item) => [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.displayLabel,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '₹${item.totalPrice.toStringAsFixed(0)}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (item.attributeLabel != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          'For: ${item.attributeLabel}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: AppColors.textHint,
                            fontSize: 10,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── AMC contract data model (vendor-local) ────────────────────────────────────

class _VAmcVisit {
  final int number;
  final String status;
  final DateTime? serviceDate;
  final String? vendorId;
  final String? vendorName;
  final DateTime? completedAt;

  const _VAmcVisit({
    required this.number,
    required this.status,
    this.serviceDate,
    this.vendorId,
    this.vendorName,
    this.completedAt,
  });
}

class _VAmcContract {
  final String planName;
  final String status;
  final String? packageDuration;
  final String? discountType;
  final double? discountValue;
  final double? discountAmount;
  final double? finalPrice;
  final int effectiveTotal;
  final int completedCount;
  final int quantity;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final List<_VAmcVisit> visits;

  const _VAmcContract({
    required this.planName,
    required this.status,
    this.packageDuration,
    this.discountType,
    this.discountValue,
    this.discountAmount,
    this.finalPrice,
    required this.effectiveTotal,
    required this.completedCount,
    this.quantity = 1,
    required this.createdAt,
    this.expiresAt,
    this.visits = const [],
  });

  int get remainingCount => (effectiveTotal - completedCount).clamp(0, 9999);
  bool get isExpired => status == 'expired' || (expiresAt != null && expiresAt!.isBefore(DateTime.now().toUtc()));
}

// Provider: fetches AMC contract + visits (with vendor names) for a contract ID.
final _vendorAmcContractProvider = FutureProvider.autoDispose
    .family<_VAmcContract?, String>((ref, contractId) async {
  if (contractId.isEmpty) return null;
  final client = Supabase.instance.client;

  final raw = await client
      .from('amc_contracts')
      .select(
        'plan_name, status, package_duration, '
        'num_visits, total_visits, quantity, '
        'discount_type, discount_value, discount_amount, final_price, '
        'created_at, expires_at',
      )
      .eq('id', contractId)
      .maybeSingle();

  if (raw == null) return null;

  final visitsRaw = await client
      .from('bookings')
      .select('id, status, service_date, vendor_id, otp_verified_at')
      .eq('amc_contract_id', contractId)
      .order('created_at', ascending: true);

  final rawVisits = visitsRaw as List<dynamic>;

  // Resolve vendor names in one round-trip
  final vendorIds = rawVisits
      .map((v) => (v as Map)['vendor_id'] as String?)
      .whereType<String>()
      .toSet()
      .toList();

  Map<String, String> vendorNames = {};
  if (vendorIds.isNotEmpty) {
    final vendorRows = await client
        .from('vendors')
        .select('id, business_name')
        .inFilter('id', vendorIds);
    for (final row in vendorRows as List) {
      final m = row as Map<String, dynamic>;
      final vid = m['id'] as String?;
      final name = m['business_name'] as String?;
      if (vid != null && name != null) vendorNames[vid] = name;
    }
  }

  final completedCount = rawVisits
      .where((v) => (v as Map)['status'] == 'completed')
      .length;

  final visits = rawVisits.asMap().entries.map((e) {
    final v = e.value as Map<String, dynamic>;
    final vid = v['vendor_id'] as String?;
    return _VAmcVisit(
      number: e.key + 1,
      status: v['status'] as String? ?? 'pending',
      serviceDate: v['service_date'] != null
          ? DateTime.tryParse(v['service_date'] as String)
          : null,
      vendorId: vid,
      vendorName: vid != null ? vendorNames[vid] : null,
      completedAt: v['otp_verified_at'] != null
          ? DateTime.tryParse(v['otp_verified_at'] as String)
          : null,
    );
  }).toList();

  final numVisits = (raw['num_visits'] as num?)?.toInt();
  final totalVisits = (raw['total_visits'] as num?)?.toInt() ?? 0;

  return _VAmcContract(
    planName: raw['plan_name'] as String? ?? '',
    status: raw['status'] as String? ?? 'active',
    packageDuration: raw['package_duration'] as String?,
    discountType: raw['discount_type'] as String?,
    discountValue: (raw['discount_value'] as num?)?.toDouble(),
    discountAmount: (raw['discount_amount'] as num?)?.toDouble(),
    finalPrice: (raw['final_price'] as num?)?.toDouble(),
    effectiveTotal: numVisits ?? totalVisits,
    completedCount: completedCount,
    quantity: (raw['quantity'] as num?)?.toInt() ?? 1,
    createdAt: DateTime.parse(raw['created_at'] as String),
    expiresAt: raw['expires_at'] != null
        ? DateTime.tryParse(raw['expires_at'] as String)
        : null,
    visits: visits,
  );
});

// ── Vendor AMC section widget ─────────────────────────────────────────────────

class _VendorAmcSection extends ConsumerWidget {
  final Booking booking;

  const _VendorAmcSection({required this.booking});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contractId = booking.amcContractId ?? '';
    final contractAsync = contractId.isNotEmpty
        ? ref.watch(_vendorAmcContractProvider(contractId))
        : null;

    return Card(
      elevation: 0,
      color: const Color(0xFFF0F8FF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: const Color(0xFF3182CE).withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ───────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3182CE).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.autorenew_rounded,
                      size: 18, color: Color(0xFF3182CE)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AMC CONTRACT',
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(
                              color: const Color(0xFF3182CE),
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                            ),
                      ),
                      if (booking.amcPlanName != null &&
                          booking.amcPlanName!.isNotEmpty)
                        Text(
                          booking.amcPlanName!,
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF1A365D),
                              ),
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          if (contractAsync == null)
            _AmcBasicRows(booking: booking)
          else
            contractAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SizedBox(
                  height: 20,
                  width: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
              error: (_, __) => _AmcBasicRows(booking: booking),
              data: (contract) => contract != null
                  ? _AmcDetailRows(contract: contract)
                  : _AmcBasicRows(booking: booking),
            ),
        ],
      ),
    );
  }
}

class _AmcBasicRows extends StatelessWidget {
  final Booking booking;
  const _AmcBasicRows({required this.booking});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (booking.amcRecurrenceInterval != null &&
              booking.amcRecurrenceInterval!.isNotEmpty)
            _VRow(
              icon: Icons.repeat_rounded,
              label: booking.amcRecurrenceInterval!,
            ),
        ],
      ),
    );
  }
}

class _AmcDetailRows extends StatelessWidget {
  final _VAmcContract contract;
  const _AmcDetailRows({required this.contract});

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _fmtDate(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';

  String _discountLabel() {
    final amt = contract.discountAmount ?? 0;
    if (contract.discountType == 'percentage' &&
        contract.discountValue != null) {
      return '${contract.discountValue!.toStringAsFixed(0)}% off  (−₹${amt.toStringAsFixed(0)})';
    }
    if (amt > 0) return '−₹${amt.toStringAsFixed(0)}';
    return 'None';
  }

  @override
  Widget build(BuildContext context) {
    final expiresAt = contract.expiresAt;
    final tt = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Progress ─────────────────────────────────────────────────
        const Divider(height: 1, indent: 16, endIndent: 16,
            color: Color(0xFFBEE3F8)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _StatusBadge(status: contract.status),
                  const Spacer(),
                  Text(
                    '${contract.completedCount} of ${contract.effectiveTotal} visits',
                    style: tt.labelSmall?.copyWith(
                      color: const Color(0xFF2B6CB0),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _VisitStat(
                    value: '${contract.effectiveTotal}',
                    label: 'Total',
                    color: const Color(0xFF3182CE),
                  ),
                  const SizedBox(width: 24),
                  _VisitStat(
                    value: '${contract.completedCount}',
                    label: 'Done',
                    color: const Color(0xFF276749),
                  ),
                  const SizedBox(width: 24),
                  _VisitStat(
                    value: '${contract.remainingCount}',
                    label: 'Left',
                    color: contract.remainingCount > 0
                        ? const Color(0xFFDD6B20)
                        : const Color(0xFF718096),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: contract.effectiveTotal > 0
                      ? (contract.completedCount / contract.effectiveTotal)
                          .clamp(0.0, 1.0)
                      : 0.0,
                  minHeight: 7,
                  backgroundColor: const Color(0xFFBEE3F8),
                  color: const Color(0xFF3182CE),
                ),
              ),
            ],
          ),
        ),

        // ── Contract Info ─────────────────────────────────────────────
        const Divider(height: 1, indent: 16, endIndent: 16,
            color: Color(0xFFBEE3F8)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _AmcInfoRow(
                icon: Icons.local_offer_outlined,
                label: 'Discount',
                value: _discountLabel(),
              ),
              const SizedBox(height: 8),
              _AmcInfoRow(
                icon: Icons.calendar_today_rounded,
                label: 'Started',
                value: _fmtDate(contract.createdAt.toLocal()),
              ),
              if (contract.quantity > 1) ...[
                const SizedBox(height: 8),
                _AmcInfoRow(
                  icon: Icons.devices_rounded,
                  label: 'Units',
                  value: '${contract.quantity}',
                ),
              ],
              if (expiresAt != null) ...[
                const SizedBox(height: 8),
                _AmcInfoRow(
                  icon: Icons.event_rounded,
                  label: contract.isExpired ? 'Expired on' : 'Valid till',
                  value: _fmtDate(expiresAt.toLocal()),
                ),
              ],
            ],
          ),
        ),

        // ── Visit History ─────────────────────────────────────────────
        if (contract.visits.isNotEmpty) ...[
          const Divider(height: 1, indent: 16, endIndent: 16,
              color: Color(0xFFBEE3F8)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              'VISIT HISTORY',
              style: tt.labelSmall?.copyWith(
                color: const Color(0xFF3182CE),
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
          ),
          ...contract.visits.map((v) => _VVisitRow(visit: v)),
          const SizedBox(height: 8),
        ] else
          const SizedBox(height: 4),
      ],
    );
  }
}

class _VisitStat extends StatelessWidget {
  final String value;
  final String label;
  final Color color;

  const _VisitStat({
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: color,
            height: 1.1,
          ),
        ),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            color: Color(0xFF718096),
          ),
        ),
      ],
    );
  }
}

class _AmcInfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _AmcInfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: const Color(0xFF3182CE)),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: const TextStyle(fontSize: 12, color: Color(0xFF718096)),
        ),
        Flexible(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF2D3748),
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;
  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color, bg) = switch (status) {
      'active' => ('Active', const Color(0xFF276749), const Color(0xFFF0FFF4)),
      'completed' =>
        ('Completed', const Color(0xFF2B6CB0), const Color(0xFFEBF8FF)),
      'paused' =>
        ('Paused', const Color(0xFF744210), const Color(0xFFFEFCBF)),
      'cancelled' =>
        ('Cancelled', const Color(0xFFC53030), const Color(0xFFFFF5F5)),
      _ => ('Unknown', const Color(0xFF718096), const Color(0xFFF7FAFC)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _VRow extends StatelessWidget {
  final IconData icon;
  final String label;
  const _VRow({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Icon(icon, size: 13, color: AppColors.textSecondary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(
                  fontSize: 12, color: AppColors.textSecondary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _VVisitRow extends StatelessWidget {
  final _VAmcVisit visit;
  const _VVisitRow({required this.visit});

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String? _fmtDate(DateTime? d) {
    if (d == null) return null;
    return '${d.day} ${_months[d.month - 1]} ${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final (statusLabel, statusColor, statusBg) = switch (visit.status) {
      'completed' =>
        ('Done', const Color(0xFF276749), const Color(0xFFF0FFF4)),
      'cancelled' =>
        ('Cancelled', const Color(0xFFC53030), const Color(0xFFFFF5F5)),
      'in_progress' || 'started' =>
        ('In Progress', const Color(0xFF805AD5), const Color(0xFFFAF5FF)),
      'assigned' || 'accepted' =>
        ('Assigned', const Color(0xFF2C7A7B), const Color(0xFFE6FFFA)),
      _ => ('Pending', const Color(0xFFDD6B20), const Color(0xFFFEEBC8)),
    };
    final dateStr = _fmtDate(visit.serviceDate?.toLocal());
    final completedStr = _fmtDate(visit.completedAt?.toLocal());

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Visit number
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: const Color(0xFFBEE3F8),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Text(
                '${visit.number}',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF2B6CB0),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Info
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (visit.vendorName != null &&
                    visit.vendorName!.isNotEmpty)
                  Text(
                    visit.vendorName!,
                    style: tt.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF1A365D),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                if (dateStr != null)
                  Text(
                    dateStr,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF4A5568),
                    ),
                  ),
                if (completedStr != null)
                  Text(
                    'Completed $completedStr',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF276749),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Status badge
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                color: statusBg,
                borderRadius: BorderRadius.circular(20)),
            child: Text(
              statusLabel,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: statusColor,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── COD status banner ─────────────────────────────────────────────────────────

class _CodStatusBanner extends StatelessWidget {
  const _CodStatusBanner({required this.booking, required this.onConfirm});

  final Booking booking;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (booking.codCashCollected == true) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.success.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.success.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            const Icon(Icons.check_circle_outline_rounded,
                size: 16, color: AppColors.success),
            const SizedBox(width: 8),
            Text(
              'Cash Collected',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.success,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    // Pending confirmation
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.payments_outlined,
              size: 16, color: AppColors.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Cash collection not yet confirmed',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.warning,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onConfirm,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.warning,
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Confirm',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Confirm dialog ─────────────────────────────────────────────────────────────

class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.confirmColor,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final Color confirmColor;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final dialogW = (MediaQuery.sizeOf(context).width - 32).clamp(260.0, 360.0);
    // Use Center+Material+SizedBox instead of Dialog so the column receives a
    // TIGHT width constraint — Expanded then divides it equally between buttons.
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Material(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: dialogW,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: tt.headlineSmall),
                  const SizedBox(height: 14),
                  Text(message, style: tt.bodyMedium),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(false),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 48),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                          ),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.of(context).pop(true),
                          style: FilledButton.styleFrom(
                            backgroundColor: confirmColor,
                            minimumSize: const Size(double.infinity, 48),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                          ),
                          child: Text(confirmLabel),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── OTP verification dialog ────────────────────────────────────────────────────

class _OtpVerifyDialog extends StatefulWidget {
  const _OtpVerifyDialog({required this.onVerify});

  final Future<bool> Function(String otp) onVerify;

  @override
  State<_OtpVerifyDialog> createState() => _OtpVerifyDialogState();
}

class _OtpVerifyDialogState extends State<_OtpVerifyDialog> {
  final _ctrl = TextEditingController();
  String? _error;
  bool _verifying = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final otp = _ctrl.text.trim();
    debugPrint('[OTP][DIALOG] _submit — raw="${_ctrl.text}" trim="$otp" len=${otp.length}');
    if (otp.length != 6) {
      setState(() => _error = 'Enter the 6-digit OTP');
      return;
    }
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      final ok = await widget.onVerify(otp);
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _error = 'Incorrect OTP. Please try again.';
          _verifying = false;
        });
      }
    } catch (e) {
      debugPrint('[OTP][DIALOG] onVerify ERROR: $e');
      if (!mounted) return;
      setState(() {
        _error = 'Verification failed: $e';
        _verifying = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dialogW = (MediaQuery.sizeOf(context).width - 32).clamp(260.0, 360.0);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 24, 16, 24 + bottomInset),
        child: Material(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: dialogW,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.lock_clock_rounded,
                          color: AppColors.warning, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('Enter Customer OTP',
                            style: theme.textTheme.headlineSmall),
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                Text(
                  'Ask the customer for their 6-digit OTP to confirm service completion.',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _ctrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  textAlign: TextAlign.center,
                  autofocus: true,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: 10,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: '_ _ _ _ _ _',
                    hintStyle: TextStyle(
                      letterSpacing: 6,
                      color: AppColors.textHint,
                    ),
                    errorText: _error,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _verifying
                            ? null
                            : () => Navigator.of(context).pop(null),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: _verifying ? null : _submit,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.success,
                          minimumSize: const Size(double.infinity, 48),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        child: _verifying
                            ? const _Spinner(color: Colors.white)
                            : const Text('Verify & Complete'),
                      ),
                    ),
                  ],
                ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Warranty Rework Card ──────────────────────────────────────────────────────

class _WarrantyReworkCard extends ConsumerWidget {
  final Booking booking;

  const _WarrantyReworkCard({required this.booking});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final origNum = booking.originalBookingNumber ?? '—';
    final issue = booking.reworkIssueDescription ?? 'No description provided.';
    final imagesAsync = ref.watch(reworkEvidenceImagesProvider(booking.id));

    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF5F5),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFEB2B2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.shield_rounded, color: Color(0xFFC53030), size: 18),
              SizedBox(width: 8),
              Text(
                'WARRANTY REWORK DETAILS',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: Color(0xFF9B2C2C),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Original Booking: #$origNum',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(
            'Customer Issue: $issue',
            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 10),
          imagesAsync.when(
            data: (urls) {
              if (urls.isEmpty) {
                return const Text(
                  'No customer evidence photos attached.',
                  style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: AppColors.textSecondary),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Customer Evidence Photos:',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 70,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: urls.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (ctx, index) {
                        final url = urls[index];
                        return GestureDetector(
                          onTap: () {
                            showDialog(
                              context: ctx,
                              builder: (_) => Dialog(
                                child: Padding(
                                  padding: const EdgeInsets.all(8.0),
                                  child: Image.network(url, fit: BoxFit.contain),
                                ),
                              ),
                            );
                          },
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.network(
                              url,
                              width: 70,
                              height: 70,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 70,
                                height: 70,
                                color: Colors.grey.shade300,
                                child: const Icon(Icons.broken_image, size: 20),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
            loading: () => const SizedBox(
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            error: (_, __) => const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
