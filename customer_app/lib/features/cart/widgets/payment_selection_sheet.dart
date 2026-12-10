import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/constants/app_colors.dart';

/// Bottom sheet that lets the user pick a payment method before checkout.
/// Returns the selected payment method key (e.g. 'cash'), or null if dismissed.
class PaymentSelectionSheet extends StatefulWidget {
  const PaymentSelectionSheet({
    super.key,
    this.isAmc = false,
    this.codAllowed = true,
    this.onlineAllowed = true,
    this.vendorId,
  });

  final bool isAmc;

  /// When false the Cash option is hidden entirely (vendor wallet insufficient).
  final bool codAllowed;

  /// When false the Pay Online option is hidden (VCS online payment disabled).
  final bool onlineAllowed;

  /// Optional vendor ID to watch in Realtime so COD availability updates
  /// instantly while the sheet is open if the vendor tops up their wallet.
  final String? vendorId;

  @override
  State<PaymentSelectionSheet> createState() => _PaymentSelectionSheetState();
}

class _PaymentSelectionSheetState extends State<PaymentSelectionSheet> {
  late bool _codAllowed;
  late String _selected;
  RealtimeChannel? _walletChannel;

  @override
  void initState() {
    super.initState();
    _codAllowed = widget.codAllowed;
    // If online is disabled for VCS, default to cash; otherwise prefer online
    // when cod is blocked or booking is AMC.
    _selected = (!widget.onlineAllowed)
        ? 'cash'
        : (widget.isAmc || !_codAllowed)
            ? 'online'
            : 'cash';
    if (widget.vendorId != null) {
      _subscribeWalletRealtime(widget.vendorId!);
      _refreshCodAllowed(widget.vendorId!);
    }
  }

  void _subscribeWalletRealtime(String vendorId) {
    _walletChannel = Supabase.instance.client
        .channel('payment_sheet_wallet_$vendorId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_wallets',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: vendorId,
          ),
          callback: (_) => _refreshCodAllowed(vendorId),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'wallet_transactions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: vendorId,
          ),
          callback: (_) => _refreshCodAllowed(vendorId),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendors',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: vendorId,
          ),
          callback: (_) => _refreshCodAllowed(vendorId),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'settings',
          callback: (_) => _refreshCodAllowed(vendorId),
        )
        .subscribe();
  }

  Future<void> _refreshCodAllowed(String vendorId) async {
    try {
      final result = await Supabase.instance.client.rpc(
        'get_vendor_wallet_cod_allowed',
        params: {'p_vendor_id': vendorId},
      );
      if (!mounted) return;
      final allowed = result as bool? ?? true;
      if (allowed != _codAllowed) {
        setState(() {
          final wasAllowed = _codAllowed;
          _codAllowed = allowed;
          if (!_codAllowed && _selected == 'cash' && widget.onlineAllowed) {
            _selected = 'online';
          } else if (_codAllowed && !wasAllowed && !widget.isAmc) {
            _selected = 'cash';
          }
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    if (_walletChannel != null) {
      Supabase.instance.client.removeChannel(_walletChannel!);
      _walletChannel = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final bottom = MediaQuery.of(context).padding.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Select Payment Method',
            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 20),
          if (_codAllowed) ...[
            _PaymentOption(
              selected: _selected == 'cash',
              icon: Icons.payments_outlined,
              title: 'Cash After Service',
              subtitle: 'Pay with cash when your service is complete.',
              disabled: widget.isAmc,
              disabledReason: widget.isAmc ? 'Not available for AMC bookings.' : null,
              onTap: widget.isAmc ? null : () => setState(() => _selected = 'cash'),
            ),
            if (widget.onlineAllowed) const SizedBox(height: 12),
          ],
          if (widget.onlineAllowed)
            _PaymentOption(
              selected: _selected == 'online',
              icon: Icons.credit_card_outlined,
              title: 'Pay Online',
              subtitle: 'Card, UPI, Net Banking.',
              onTap: () => setState(() => _selected = 'online'),
            ),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(_selected),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: const Text('Continue'),
            ),
          ),
        ],
      ),
    );
  }
}

class _PaymentOption extends StatelessWidget {
  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool disabled;
  final String? disabledReason;

  const _PaymentOption({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.disabled = false,
    this.disabledReason,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final iconColor =
        disabled ? AppColors.textHint : (selected ? AppColors.primary : AppColors.textSecondary);
    return GestureDetector(
      onTap: disabled ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: disabled ? AppColors.border : (selected ? AppColors.primary : AppColors.border),
            width: selected && !disabled ? 1.5 : 1.0,
          ),
          color: disabled
              ? AppColors.surface
              : (selected ? AppColors.surfaceVariant : AppColors.surface),
        ),
        child: Row(
          children: [
            Icon(icon, size: 24, color: iconColor),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: tt.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: disabled ? AppColors.textHint : AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: tt.bodySmall?.copyWith(color: AppColors.textHint),
                  ),
                  if (disabledReason != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      disabledReason!,
                      style: tt.bodySmall?.copyWith(
                        color: AppColors.error,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (selected && !disabled)
              const Icon(Icons.check_circle_rounded, size: 20, color: AppColors.primary)
            else
              const SizedBox(width: 20),
          ],
        ),
      ),
    );
  }
}
