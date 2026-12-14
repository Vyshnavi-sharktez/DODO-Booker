import 'package:flutter/foundation.dart';

import 'address_model.dart';
import 'booking_item.dart';
import 'booking_status_event.dart';

class BookingAddonItem {
  final String addonId;
  final String name;
  final double price;

  const BookingAddonItem({
    required this.addonId,
    required this.name,
    required this.price,
  });

  factory BookingAddonItem.fromJson(Map<String, dynamic> json) {
    return BookingAddonItem(
      addonId: json['addon_id'] as String? ?? '',
      name: json['addon_name'] as String? ?? '',
      price: (json['addon_price'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class BookingStatus {
  static const String pending = 'pending';
  static const String assigned = 'assigned';
  static const String assignedToDodoTeam = 'assigned_to_dodo_team';
  static const String accepted = 'accepted';
  static const String enRoute = 'en_route';
  static const String inProgress = 'in_progress';
  static const String started = 'started';
  static const String awaitingVerification = 'awaiting_verification';
  static const String completed = 'completed';
  static const String cancelled = 'cancelled';

  /// Statuses that indicate the vendor is actively serving a booking right now.
  static const Set<String> busyStatuses = {
    assigned,
    accepted,
    enRoute,
    started,
    inProgress,
    awaitingVerification,
  };

  // Stages shown for bookings handled by an external vendor.
  static const List<(String, String)> orderedStages = [
    (pending, 'Booking Placed'),
    (assigned, 'Vendor Assigned'),
    (accepted, 'Vendor Accepted'),
    (enRoute, 'Technician On the Way'),
    (inProgress, 'Service In Progress'),
    (awaitingVerification, 'OTP Verification'),
    (completed, 'Service Completed'),
  ];

  // Stages shown for bookings handled by DODO Team (no vendor accept step).
  static const List<(String, String)> dodoOrderedStages = [
    (pending, 'Booking Placed'),
    (assignedToDodoTeam, 'Assigned to DODO Team'),
    (inProgress, 'Service Started'),
    (awaitingVerification, 'OTP Verification'),
    (completed, 'Service Completed'),
  ];

  static String labelFor(String status, {String assignmentType = 'External Vendor'}) {
    final stages = assignmentType == 'DODO Team' ? dodoOrderedStages : orderedStages;
    for (final (s, label) in stages) {
      if (s == status) return label;
    }
    if (status == cancelled) return 'Cancelled';
    return status;
  }

  static List<BookingStatusEvent> buildTimeline(
    String currentStatus,
    DateTime base, {
    String assignmentType = 'External Vendor',
  }) {
    final isDodo = assignmentType == 'DODO Team';
    final stages = isDodo ? dodoOrderedStages : orderedStages;
    // 'started' is the vendor-app alias for 'in_progress'; treat identically.
    final lookupStatus = currentStatus == started ? inProgress : currentStatus;
    final currentIdx = stages.indexWhere((s) => s.$1 == lookupStatus);

    return List.generate(stages.length, (i) {
      final (status, label) = stages[i];
      final isReached =
          currentStatus != cancelled ? i <= currentIdx : i == 0;
      return BookingStatusEvent(
        status: status,
        label: label,
        isReached: isReached,
        // Only the first step (Booking Placed) uses the real createdAt timestamp.
        timestamp: isReached && i == 0 ? base : null,
      );
    });
  }
}

class MyBookingModel {
  final String id;
  final String? bookingNumber;
  final String serviceId;
  final String serviceName;
  final String? categoryName;
  final String? categoryIconKey;
  final String? subcategoryName;
  final List<BookingItem> items;
  final List<BookingAddonItem> addons;
  final AddressModel address;
  final DateTime scheduledDate;
  final String timeSlot;
  final double baseAmount;
  final double taxAmount;
  final double serviceChargeAmount;
  final double surgeAmount;
  final double totalAmount;
  final String status;
  final String assignmentType; // 'Unassigned' | 'External Vendor' | 'DODO Team'
  final String paymentMethod;  // 'cash' | 'cod' | 'online'
  final String? paymentStatus; // 'pending' | 'success' | 'failed' | null for COD
  final DateTime createdAt;
  final String? customerId;
  final String? vendorId;
  final String? vendorName;
  final String? vendorPhone;
  final String? completionOtp;
  final List<BookingStatusEvent> timeline;
  final bool hasReview;
  final bool isAmc;
  final bool isInstaHelp;
  final String? amcContractId;
  final String? amcPlanName;
  final String? amcRecurrenceInterval;
  final int? amcVisitNumber;
  final DateTime? serviceDate;
  final String? cancelledBy;
  final String? cancellationReason;
  final String? bookingNotes;
  final double cancellationFeeAmount;
  final String? bookingSource;

  const MyBookingModel({
    required this.id,
    this.bookingNumber,
    required this.serviceId,
    required this.serviceName,
    this.categoryName,
    this.categoryIconKey,
    this.subcategoryName,
    this.items = const [],
    this.addons = const [],
    required this.address,
    required this.scheduledDate,
    required this.timeSlot,
    required this.baseAmount,
    required this.taxAmount,
    this.serviceChargeAmount = 0.0,
    this.surgeAmount = 0.0,
    required this.totalAmount,
    required this.status,
    this.assignmentType = 'Unassigned',
    this.paymentMethod = 'cash',
    this.paymentStatus,
    required this.createdAt,
    this.customerId,
    this.vendorId,
    this.vendorName,
    this.vendorPhone,
    this.completionOtp,
    this.timeline = const [],
    this.hasReview = false,
    this.isAmc = false,
    this.isInstaHelp = false,
    this.amcContractId,
    this.amcPlanName,
    this.amcRecurrenceInterval,
    this.amcVisitNumber,
    this.serviceDate,
    this.cancelledBy,
    this.cancellationReason,
    this.bookingNotes,
    this.cancellationFeeAmount = 0.0,
    this.bookingSource,
  });

  String get displayBookingNumber {
    if (bookingNumber != null && bookingNumber!.isNotEmpty) return bookingNumber!;
    if (id.length > 8) return 'DODO${id.substring(0, 8).toUpperCase()}';
    return id;
  }

  bool get isDodoTeam => assignmentType == 'DODO Team';

  bool get isVcsCatalogBooking => bookingSource == 'catalog_vendor';

  // 'cash' is the canonical COD value; 'cod' is accepted as alias.
  bool get isCod => paymentMethod == 'cash' || paymentMethod == 'cod';
  String get paymentMethodLabel => isCod ? 'COD' : 'Online';

  bool get isUpcoming =>
      status == BookingStatus.pending ||
      status == BookingStatus.assigned ||
      status == BookingStatus.assignedToDodoTeam ||
      status == BookingStatus.accepted;

  bool get isOngoing =>
      status == BookingStatus.enRoute ||
      status == BookingStatus.inProgress ||
      status == BookingStatus.started ||
      status == BookingStatus.awaitingVerification;

  bool get isCompleted => status == BookingStatus.completed;

  // True only when the Razorpay/online payment definitively failed and the DB
  // trigger auto-cancelled the booking (payment_status = 'failed').
  // These appear under the Failed tab, not the Cancelled tab.
  bool get isPaymentFailed =>
      !isCod &&
      status == BookingStatus.cancelled &&
      paymentStatus == 'failed';

  // Regular cancellations (customer/admin initiated, or app-cancelled without a
  // confirmed failure signal).  Excludes payment-failed auto-cancellations.
  bool get isCancelled => status == BookingStatus.cancelled && !isPaymentFailed;

  bool get canCancel => isUpcoming;
  bool get canRebook => isCompleted || isCancelled || isPaymentFailed;
  bool get canReview => isCompleted;

  // True for online bookings whose payment outcome has not been confirmed:
  // checkout was interrupted (refresh, timeout, bank delay) and neither
  // verified nor definitively failed.  These must not appear as normal
  // Upcoming bookings and cannot be dispatched to vendors.
  bool get isPaymentUncertain =>
      !isCod &&
      status == BookingStatus.pending &&
      paymentStatus != 'success';

  // Label for the payment-status badge on My Bookings cards.
  // Returns null for COD bookings (no online-payment status to surface).
  String? get paymentStatusBadgeLabel {
    if (isCod) return null;
    switch (paymentStatus) {
      case 'success': return 'Paid';
      case 'failed':  return 'Payment Failed';
      default:        return 'Payment Pending'; // 'pending' or null
    }
  }

  factory MyBookingModel.fromJson(Map<String, dynamic> json) {
    final createdAtStr = json['created_at'] as String;

    // ── Parse all booking_items ───────────────────────────────────────────
    final rawItems = json['booking_items'] as List<dynamic>? ?? [];
    final bookingItems = rawItems
        .map((e) => BookingItem.fromJson(e as Map<String, dynamic>))
        .toList();

    // ── Parse booking_addons ──────────────────────────────────────────────
    final rawAddons = json['booking_addons'] as List<dynamic>? ?? [];
    final bookingAddons = rawAddons
        .map((e) => BookingAddonItem.fromJson(e as Map<String, dynamic>))
        .toList();

    final firstItem =
        rawItems.isNotEmpty ? rawItems[0] as Map<String, dynamic> : null;
    // Key is 'catalog_nodes' after FK retargeting; fall back to 'services' for
    // any cached rows loaded before the migration applied.
    final serviceData =
        (firstItem?['catalog_nodes'] ?? firstItem?['services']) as Map<String, dynamic>?;
    // Category/subcategory not available from catalog_nodes embedded join.
    const categoryData = null;
    const subCategoryData = null;

    final notes = json['notes'] as String?;
    final serviceId = serviceData?['id'] as String? ??
        (json['service_id'] as String?) ??
        json['id'] as String;

    // For multi-item bookings: "AC Service + 2 more"
    const _unavailable = 'Service details unavailable';
    final String serviceName;
    if (bookingItems.isEmpty) {
      serviceName = _serviceNameFromNotes(notes) ?? _unavailable;
    } else if (bookingItems.length == 1) {
      serviceName = bookingItems.first.serviceName.isNotEmpty
          ? bookingItems.first.serviceName
          : (_serviceNameFromNotes(notes) ?? _unavailable);
    } else {
      final first = bookingItems.first.serviceName;
      serviceName = first.isNotEmpty
          ? '$first + ${bookingItems.length - 1} more'
          : _unavailable;
    }

    // ── Time slot from notes: "Service Name - 10:00 AM" or just the slot ─
    final timeSlot =
        (json['time_slot'] as String?) ??
        (json['scheduled_time'] as String?) ??
        _timeSlotFromNotes(notes) ??
        '';

    // ── Address from text column ──────────────────────────────────────────
    final rawAddress = json['address'];
    final address = rawAddress is Map<String, dynamic>
        ? AddressModel.fromJson(rawAddress)
        : _parseTextAddress((rawAddress as String?) ?? '');

    final assignmentType =
        json['assignment_type'] as String? ?? 'Unassigned';
    final status = json['status'] as String;
    final rawOtp = json['completion_otp'];
    debugPrint('[OTP][Model] id=${json['id']}  status=$status  '
        'json[completion_otp]=$rawOtp  (type: ${rawOtp.runtimeType})');

    return MyBookingModel(
      id: json['id'] as String,
      bookingNumber: json['booking_number'] as String?,
      serviceId: serviceId,
      serviceName: serviceName,
      categoryName: categoryData?['name'] as String?,
      subcategoryName: subCategoryData?['name'] as String?,
      items: bookingItems,
      addons: bookingAddons,
      address: address,
      scheduledDate: DateTime.parse(
        ((json['scheduled_date'] ?? json['service_date']) as String?) ??
            DateTime.now().toIso8601String(),
      ),
      timeSlot: timeSlot,
      baseAmount:
          ((json['base_amount'] ?? json['subtotal']) as num?)?.toDouble() ??
              0.0,
      taxAmount: (json['tax_amount'] as num?)?.toDouble() ?? 0.0,
      serviceChargeAmount: (() {
        final mainSC = (json['service_charge_amount'] as num?)?.toDouble() ?? 0.0;
        if (mainSC > 0) return mainSC;
        final ih = json['instahelp_bookings'];
        if (ih is Map) return (ih['service_charge_amount'] as num?)?.toDouble() ?? 0.0;
        if (ih is List && (ih as List).isNotEmpty) return (ih.first['service_charge_amount'] as num?)?.toDouble() ?? 0.0;
        return 0.0;
      })(),
      surgeAmount: (() {
        // Regular bookings store surge_fee_amount on the bookings row itself.
        final mainSurge = (json['surge_fee_amount'] as num?)?.toDouble() ?? 0.0;
        if (mainSurge > 0) return mainSurge;
        // InstaHelp bookings store it on the joined instahelp_bookings row.
        final ih = json['instahelp_bookings'];
        if (ih is Map) return (ih['surge_fee_amount'] as num?)?.toDouble() ?? 0.0;
        if (ih is List && (ih as List).isNotEmpty) return (ih.first['surge_fee_amount'] as num?)?.toDouble() ?? 0.0;
        return 0.0;
      })(),
      totalAmount: (json['total_amount'] as num?)?.toDouble() ?? 0.0,
      status: status,
      assignmentType: assignmentType,
      paymentMethod: json['payment_method'] as String? ?? 'cash',
      paymentStatus: json['payment_status'] as String?,
      createdAt: DateTime.parse(createdAtStr),
      customerId: json['customer_id'] as String?,
      vendorId: json['vendor_id'] as String?,
      vendorName: (json['vendors'] as Map<String, dynamic>?)?['business_name'] as String? ??
          json['vendor_name'] as String?,
      vendorPhone: (json['vendors'] as Map<String, dynamic>?)?['phone'] as String? ??
          json['vendor_phone'] as String?,
      completionOtp: rawOtp as String?,
      timeline: (json['timeline'] as List<dynamic>?)
              ?.map((e) =>
                  BookingStatusEvent.fromJson(e as Map<String, dynamic>))
              .toList() ??
          BookingStatus.buildTimeline(
            status,
            DateTime.parse(createdAtStr),
            assignmentType: assignmentType,
          ),
      hasReview: json['has_review'] as bool? ?? false,
      isAmc: json['is_amc'] as bool? ?? false,
      isInstaHelp: (() {
        final ih = json['instahelp_bookings'];
        if (ih is Map) return true;
        if (ih is List) return (ih as List).isNotEmpty;
        return false;
      })(),
      amcContractId: json['amc_contract_id'] as String?,
      amcPlanName: json['amc_plan_name'] as String?,
      amcRecurrenceInterval: json['amc_recurrence_interval'] as String?,
      amcVisitNumber: (json['amc_visit_number'] as num?)?.toInt(),
      serviceDate: json['service_date'] != null
          ? DateTime.tryParse(json['service_date'] as String)
          : null,
      cancelledBy: json['cancelled_by'] as String?,
      cancellationReason: json['cancellation_reason'] as String?,
      bookingNotes: notes,
      cancellationFeeAmount: (json['cancellation_fee_amount'] as num?)?.toDouble() ?? 0.0,
      bookingSource: json['booking_source'] as String?,
    );
  }

  // "Service Name - 10:00 AM" → "10:00 AM"
  static String? _timeSlotFromNotes(String? notes) {
    if (notes == null || !notes.contains(' - ')) return null;
    final parts = notes.split(' - ');
    return parts.length >= 2 ? parts.last : null;
  }

  // "Service Name - 10:00 AM" → "Service Name"
  static String? _serviceNameFromNotes(String? notes) {
    if (notes == null || !notes.contains(' - ')) return null;
    return notes.split(' - ').first;
  }

  // Parse fullAddress text format: "line1[, line2], city, state, pincode"
  // The last 3 comma-separated parts are always city, state, pincode.
  static AddressModel _parseTextAddress(String text) {
    if (text.isEmpty) {
      return const AddressModel(
          id: '', label: '', line1: '', city: '', state: '', pincode: '');
    }
    final parts = text.split(', ');
    if (parts.length >= 3) {
      final pincode = parts.last;
      final state = parts[parts.length - 2];
      final city = parts[parts.length - 3];
      final line1 = parts.sublist(0, parts.length - 3).join(', ');
      return AddressModel(
        id: '',
        label: '',
        line1: line1.isNotEmpty ? line1 : text,
        city: city,
        state: state,
        pincode: pincode,
      );
    }
    return AddressModel(
        id: '', label: '', line1: text, city: '', state: '', pincode: '');
  }
}
