import 'package:flutter/material.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/utils/icon_registry.dart';
import '../../../models/my_booking_model.dart';
import '../../warranties/widgets/warranty_card.dart';

class BookingCard extends StatelessWidget {
  final MyBookingModel booking;
  final VoidCallback onTap;

  const BookingCard({super.key, required this.booking, required this.onTap});

  static const _monthAbbrevs = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String get _formattedDate {
    final d = booking.scheduledDate;
    return '${d.day} ${_monthAbbrevs[d.month - 1]} ${d.year}';
  }

  String get _addressLine {
    final addr = booking.address;
    if (addr.label.isNotEmpty && addr.city.isNotEmpty) {
      return '${addr.label}, ${addr.city}';
    }
    if (addr.city.isNotEmpty) return addr.city;
    return addr.line1;
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final (statusColor, statusLabel) = booking.isPaymentFailed
        ? (AppColors.error, 'Payment Failed')
        : _statusMeta(booking.status, isVcs: booking.isVcsCatalogBooking);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: service name + status chip
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: statusColor.withAlpha(25),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      IconRegistry.resolve(booking.categoryIconKey, booking.categoryName),
                      size: 18,
                      color: statusColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          booking.serviceName,
                          style: tt.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (booking.items.length > 1) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.primaryLight,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '${booking.items.length} services',
                                style: tt.labelSmall?.copyWith(
                                  color: AppColors.primary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 3),
                          ...booking.items.take(2).expand(
                                (item) => [
                                  Text(
                                    item.serviceName,
                                    style: tt.labelSmall?.copyWith(
                                        color: AppColors.textSecondary),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (item.attributeLabel != null)
                                    Text(
                                      'For: ${item.attributeLabel}',
                                      style: tt.labelSmall?.copyWith(
                                          color: AppColors.textHint,
                                          fontSize: 10),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                ],
                              ),
                          if (booking.items.length > 2)
                            Text(
                              '+${booking.items.length - 2} more',
                              style: tt.labelSmall
                                  ?.copyWith(color: AppColors.textHint),
                            ),
                        ] else if (booking.subcategoryName != null)
                          Text(
                            booking.subcategoryName!,
                            style: tt.labelSmall?.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _StatusChip(label: statusLabel, color: statusColor),
                      if (booking.hasReview) ...[
                        const SizedBox(height: 4),
                        const _ReviewedChip(),
                      ] else if (booking.canReview) ...[
                        const SizedBox(height: 4),
                        const _RateNowChip(),
                      ],
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 10),

              // Booking details row
              Row(
                children: [
                  // Left: date, time, address
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _InfoRow(
                          icon: Icons.confirmation_number_outlined,
                          text: booking.displayBookingNumber,
                          textStyle: tt.labelSmall?.copyWith(
                            color: AppColors.textSecondary,
                            fontFamily: 'monospace',
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 3),
                        _PaymentMethodBadge(booking: booking),
                        const SizedBox(height: 4),
                        _InfoRow(
                          icon: Icons.calendar_today_rounded,
                          text: '$_formattedDate  -  ${booking.timeSlot}',
                        ),
                        const SizedBox(height: 4),
                        _InfoRow(
                          icon: Icons.location_on_outlined,
                          text: _addressLine,
                        ),
                      ],
                    ),
                  ),
                  // Right: amount
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₹${booking.totalAmount.toStringAsFixed(0)}',
                        style: tt.titleMedium?.copyWith(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'incl. tax',
                        style: tt.labelSmall?.copyWith(
                          color: AppColors.textHint,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              if (booking.isCompleted) WarrantyCard(booking: booking),

              const SizedBox(height: 10),

              // View details link
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    'View Details',
                    style: tt.labelSmall?.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(
                    Icons.arrow_forward_rounded,
                    size: 12,
                    color: AppColors.primary,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

(Color, String) _statusMeta(String status, {bool isVcs = false}) {
  switch (status) {
    case BookingStatus.pending:
      if (isVcs) return (AppColors.error, 'Cancelled');
      return (AppColors.warning, 'Pending');
    case BookingStatus.assigned:
      return (AppColors.primary, 'Assigned');
    case BookingStatus.assignedToDodoTeam:
      return (AppColors.warning, 'DODO Team Assigned');
    case BookingStatus.accepted:
      return (const Color(0xFF00ACC1), 'Accepted');
    case BookingStatus.enRoute:
      return (const Color(0xFF5C6BC0), 'On the Way');
    case BookingStatus.inProgress:
    case BookingStatus.started:
      return (const Color(0xFFFF6D00), 'In Progress');
    case BookingStatus.awaitingVerification:
      return (AppColors.primary, 'OTP Verification');
    case BookingStatus.completed:
      return (AppColors.textSecondary, 'Completed');
    case BookingStatus.cancelled:
      return (AppColors.error, 'Cancelled');
    default:
      return (AppColors.textHint, status);
  }
}


class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(70)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _ReviewedChip extends StatelessWidget {
  const _ReviewedChip();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.goldLight,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.gold.withAlpha(100)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: 11, color: AppColors.gold),
          SizedBox(width: 3),
          Text(
            'Reviewed',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.gold,
            ),
          ),
        ],
      ),
    );
  }
}

class _RateNowChip extends StatelessWidget {
  const _RateNowChip();

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.primary.withAlpha(20),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.primary.withAlpha(80)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star_border_rounded, size: 11, color: AppColors.primary),
            SizedBox(width: 3),
            Text(
              'Rate Now',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentMethodBadge extends StatelessWidget {
  final MyBookingModel booking;
  const _PaymentMethodBadge({required this.booking});

  @override
  Widget build(BuildContext context) {
    final badgeLabel = booking.paymentStatusBadgeLabel;

    final Color color;
    final IconData? icon;
    final String label;

    if (badgeLabel == null) {
      color = AppColors.textSecondary;
      icon = null;
      label = 'COD';
    } else {
      switch (badgeLabel) {
        case 'Paid':
          color = AppColors.success;
          icon = Icons.check_circle_outline_rounded;
          label = 'Paid';
        case 'Payment Failed':
          color = AppColors.error;
          icon = Icons.error_outline_rounded;
          label = 'Payment Failed';
        default: // 'Payment Pending'
          color = AppColors.error;
          icon = Icons.schedule_rounded;
          label = 'Payment Pending';
      }
    }

    return Row(
      children: [
        const SizedBox(width: 17), // aligns with _InfoRow text
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: color.withAlpha(20),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: color.withAlpha(70)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 10, color: color),
                const SizedBox(width: 3),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final TextStyle? textStyle;

  const _InfoRow({required this.icon, required this.text, this.textStyle});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 12, color: AppColors.textHint),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            text,
            style: textStyle ??
                Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
