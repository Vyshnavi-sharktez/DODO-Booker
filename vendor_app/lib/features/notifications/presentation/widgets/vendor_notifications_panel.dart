import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/routes/route_names.dart';
import '../providers/notifications_provider.dart';
import 'notification_tile.dart';

class VendorNotificationsPanelDialog extends ConsumerStatefulWidget {
  const VendorNotificationsPanelDialog({super.key});

  @override
  ConsumerState<VendorNotificationsPanelDialog> createState() =>
      _VendorNotificationsPanelDialogState();
}

class _VendorNotificationsPanelDialogState
    extends ConsumerState<VendorNotificationsPanelDialog> {
  final _locallyRead = <String>{};

  bool _isRead(VendorNotification n) {
    return n.isRead || _locallyRead.contains(n.id);
  }

  Future<void> _markRead(VendorNotification n) async {
    if (_isRead(n)) return;
    setState(() => _locallyRead.add(n.id));
    try {
      await ref.read(notificationsRepositoryProvider).markAsRead(n.id);
      ref.invalidate(vendorNotificationsProvider);
    } catch (_) {}
  }

  void _handleTap(VendorNotification n) {
    _markRead(n);
    final router = GoRouter.of(context);

    if ((n.entityType == 'booking' ||
            n.notificationType == 'vendor_assigned' ||
            n.notificationType == 'new_dispatch_offer' ||
            n.notificationType == 'vendor_reassigned') &&
        n.entityId != null) {
      Navigator.of(context).pop();
      router.pushNamed(
        RouteNames.bookingDetail,
        pathParameters: {'id': n.entityId!},
      );
    } else if (n.entityType == 'vendor_wallet' ||
        n.entityType == 'wallet' ||
        n.notificationType == 'wallet_low_balance' ||
        n.notificationType == 'wallet_alert' ||
        n.notificationType == 'wallet_penalty') {
      Navigator.of(context).pop();
      router.pushNamed(RouteNames.wallet);
    } else if (n.entityType == 'vendor_service_request' ||
        n.notificationType == 'vendor_service_request') {
      Navigator.of(context).pop();
      router.pushNamed(
        RouteNames.services,
        queryParameters: {'tab': '2'},
      );
    } else if (n.notificationType == 'new_customer_question' ||
        n.entityType == 'customer_question') {
      Navigator.of(context).pop();
      router.pushNamed(
        RouteNames.services,
        queryParameters: {'tab': '0', 'subTab': '2'},
      );
    } else if (n.entityType == 'vendor_document' ||
        n.notificationType == 'document_approved' ||
        n.notificationType == 'document_rejected') {
      Navigator.of(context).pop();
      router.pushNamed(RouteNames.documents);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notificationsAsync = ref.watch(vendorNotificationsProvider);
    final mq = MediaQuery.of(context);
    final screenWidth = mq.size.width;
    final screenHeight = mq.size.height;
    final isCompact = screenWidth < 600;
    final topOffset = mq.padding.top + (isCompact ? kToolbarHeight + 8 : 68.0);
    final panelWidth = isCompact
        ? (screenWidth - 24).clamp(260.0, 390.0)
        : 390.0;
    final panelHeight =
        (screenHeight - topOffset - mq.padding.bottom - 16).clamp(260.0, 520.0);

    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: EdgeInsets.only(
          top: topOffset,
          left: isCompact ? 12 : 0,
          right: 12,
        ),
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: panelWidth,
            height: panelHeight,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Column(
                children: [
                  // ── Header ───────────────────────────────────────────────
                  Container(
                    color: AppColors.background,
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                    child: Row(
                      children: [
                        const Icon(Icons.notifications_rounded,
                            size: 18, color: AppColors.textSecondary),
                        const SizedBox(width: 8),
                        const Text(
                          'Notifications',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded, size: 18),
                          visualDensity: VisualDensity.compact,
                          color: AppColors.textSecondary,
                          tooltip: 'Close',
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),

                  // ── Body ─────────────────────────────────────────────────
                  Expanded(
                    child: notificationsAsync.when(
                      loading: () => const Padding(
                        padding: EdgeInsets.all(40),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                      error: (e, _) => const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(
                          child: Text(
                            'Failed to load notifications',
                            style: TextStyle(color: AppColors.error),
                          ),
                        ),
                      ),
                      data: (notifications) {
                        final visible = notifications;
                        if (visible.isEmpty) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 48),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.notifications_none_rounded,
                                      size: 40, color: AppColors.textHint),
                                  SizedBox(height: 10),
                                  Text(
                                    'No notifications',
                                    style: TextStyle(
                                        color: AppColors.textSecondary,
                                        fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }
                        return ListView.separated(
                          itemCount: visible.length,
                          separatorBuilder: (_, __) =>
                              const Divider(height: 1),
                          itemBuilder: (ctx, i) {
                            final n = visible[i];
                            return NotificationTile(
                              notification: n,
                              isRead: _isRead(n),
                              onTap: () => _handleTap(n),
                            );
                          },
                        );
                      },
                    ),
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
