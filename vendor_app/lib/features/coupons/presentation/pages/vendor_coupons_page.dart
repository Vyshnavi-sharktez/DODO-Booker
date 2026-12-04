import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../domain/models/vendor_coupon_model.dart';
import '../providers/vendor_coupons_providers.dart';
import '../widgets/vendor_coupon_form_dialog.dart';

class VendorCouponsPage extends ConsumerWidget {
  const VendorCouponsPage({super.key});

  Future<void> _openForm(BuildContext context, WidgetRef ref,
      {VendorCouponModel? existing}) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => VendorCouponFormDialog(existing: existing),
    );
    if (result == null) return;

    final notifier = ref.read(vendorCouponsProvider.notifier);
    try {
      if (existing != null) {
        await notifier.updateCoupon(
          couponId: existing.id,
          code: result['code'] as String,
          discountType: result['discount_type'] as String,
          discountValue: result['discount_value'] as double,
          description: result['description'] as String?,
          minOrderAmount: result['min_order_amount'] as double?,
          maxDiscountAmount: result['max_discount_amount'] as double?,
          usageLimit: result['usage_limit'] as int?,
          validFrom: result['valid_from'] as DateTime?,
          validTo: result['valid_to'] as DateTime?,
          isActive: result['is_active'] as bool,
          customerEligibility: result['customer_eligibility'] as String? ?? 'all_customers',
          maxOrderWiseLimit: result['max_order_wise_limit'] as int?,
          selectedCustomerIds: (result['selected_customer_ids'] as List?)
                  ?.cast<String>() ??
              [],
        );
      } else {
        await notifier.createCoupon(
          code: result['code'] as String,
          discountType: result['discount_type'] as String,
          discountValue: result['discount_value'] as double,
          description: result['description'] as String?,
          minOrderAmount: result['min_order_amount'] as double?,
          maxDiscountAmount: result['max_discount_amount'] as double?,
          usageLimit: result['usage_limit'] as int?,
          validFrom: result['valid_from'] as DateTime?,
          validTo: result['valid_to'] as DateTime?,
          isActive: result['is_active'] as bool,
          customerEligibility: result['customer_eligibility'] as String? ?? 'all_customers',
          maxOrderWiseLimit: result['max_order_wise_limit'] as int?,
          selectedCustomerIds: (result['selected_customer_ids'] as List?)
                  ?.cast<String>() ??
              [],
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _confirmDelete(
      BuildContext context, WidgetRef ref, VendorCouponModel coupon) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Coupon'),
        content: Text('Delete coupon "${coupon.code}"? This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await ref.read(vendorCouponsProvider.notifier).deleteCoupon(coupon.id);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final couponsAsync = ref.watch(vendorCouponsProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: couponsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Failed to load coupons',
                  style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  e.toString().replaceFirst('Exception: ', ''),
                  style: TextStyle(
                      fontSize: 11, color: AppColors.textHint),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () =>
                    ref.read(vendorCouponsProvider.notifier).refresh(),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
        data: (coupons) => coupons.isEmpty
            ? _buildEmpty(context)
            : _buildList(context, ref, coupons),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(context, ref),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New Coupon'),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.discount_outlined, size: 56, color: AppColors.textHint),
          const SizedBox(height: 12),
          Text(
            'No coupons yet',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: AppColors.textSecondary,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            'Create coupon codes for your customers',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: AppColors.textHint),
          ),
        ],
      ),
    );
  }

  Widget _buildList(
      BuildContext context, WidgetRef ref, List<VendorCouponModel> coupons) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: coupons.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) => _CouponTile(
        coupon: coupons[i],
        onEdit: () => _openForm(context, ref, existing: coupons[i]),
        onDelete: () => _confirmDelete(context, ref, coupons[i]),
      ),
    );
  }
}

class _CouponTile extends StatelessWidget {
  final VendorCouponModel coupon;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _CouponTile({
    required this.coupon,
    required this.onEdit,
    required this.onDelete,
  });

  Color _statusColor(String status) => switch (status) {
        'Active' => AppColors.success,
        'Scheduled' => AppColors.info,
        'Exhausted' => AppColors.warning,
        'Expired' || 'Inactive' => AppColors.textHint,
        _ => AppColors.textHint,
      };

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final status = coupon.statusLabel;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Discount badge
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.07),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.discount_outlined,
                      size: 20, color: AppColors.primary),
                ],
              ),
            ),
            const SizedBox(width: 12),

            // Details
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        coupon.code,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _StatusChip(label: status, color: _statusColor(status)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    coupon.discountLabel,
                    style: tt.bodyMedium?.copyWith(
                        color: AppColors.accent, fontWeight: FontWeight.w600),
                  ),
                  if (coupon.description != null &&
                      coupon.description!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(coupon.description!,
                        style:
                            tt.bodySmall?.copyWith(color: AppColors.textHint),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (coupon.usageLimit != null)
                        _MetaChip(
                            '${coupon.usedCount}/${coupon.usageLimit} used'),
                      if (coupon.minOrderAmount != null)
                        _MetaChip('Min ₹${coupon.minOrderAmount!.toStringAsFixed(0)}'),
                      if (coupon.validTo != null)
                        _MetaChip(
                            'Expires ${coupon.validTo!.day}/${coupon.validTo!.month}/${coupon.validTo!.year}'),
                    ],
                  ),
                ],
              ),
            ),

            // Actions
            Column(
              children: [
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  onPressed: onEdit,
                  color: AppColors.textSecondary,
                  tooltip: 'Edit',
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 20),
                  onPressed: onDelete,
                  color: AppColors.error,
                  tooltip: 'Delete',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;
  const _StatusChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 10, color: color, fontWeight: FontWeight.w600)),
    );
  }
}

class _MetaChip extends StatelessWidget {
  final String text;
  const _MetaChip(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(text,
          style: const TextStyle(
              fontSize: 10, color: AppColors.textSecondary)),
    );
  }
}
