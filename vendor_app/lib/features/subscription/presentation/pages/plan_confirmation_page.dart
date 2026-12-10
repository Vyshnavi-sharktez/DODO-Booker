import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/routes/route_names.dart';
import '../../../../core/utils/profile_completeness.dart';

import '../../../auth/presentation/providers/auth_controller.dart';
import '../../../profile/presentation/providers/profile_provider.dart';
import '../../domain/models/subscription_plan.dart';
import '../../domain/subscription_feature_registry.dart';
import '../providers/subscription_provider.dart';

class PlanConfirmationPage extends ConsumerStatefulWidget {
  const PlanConfirmationPage({super.key, required this.plan});
  final SubscriptionPlan plan;

  @override
  ConsumerState<PlanConfirmationPage> createState() =>
      _PlanConfirmationPageState();
}

class _PlanConfirmationPageState
    extends ConsumerState<PlanConfirmationPage> {
  bool _loading = false;
  String? _error;

  SubscriptionPlan get plan => widget.plan;

  double get _joiningFee => plan.isFree ? 0 : (plan.joiningFee ?? 0);
  double get _subscriptionFee => plan.isFree ? 0 : (plan.subscriptionFee ?? 0);
  double get _total => _joiningFee + _subscriptionFee;

  Future<void> _proceed() async {
    final vendor = ref.read(currentVendorUserProvider);
    if (vendor == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (plan.isFree) {
        await ref
            .read(subscriptionRepositoryProvider)
            .activateFreeSubscription(vendorId: vendor.id, plan: plan);
        if (!mounted) return;
        ref.invalidate(mySubscriptionProvider);
        ref.invalidate(myCatalogSubscriptionsProvider);
        _showSuccessDialog();
        return;
      }

      final profile = ref.read(vendorProfileProvider).valueOrNull;
      if (!guardProfileComplete(context, profile,
          actionLabel: 'making a payment')) {
        return;
      }

      final info = await ref
          .read(subscriptionRepositoryProvider)
          .purchasePlan(vendorId: vendor.id, plan: plan);

      if (!mounted) return;
      context.push(RoutePaths.payment, extra: info);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showSuccessDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => _SubscriptionSuccessDialog(
        planName: plan.name,
        onAddServices: () {
          Navigator.of(dialogCtx).pop();
          context.go(RoutePaths.services);
        },
        onLater: () {
          Navigator.of(dialogCtx).pop();
          context.go(RoutePaths.subscription);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Plan card
            _PlanSummary(plan: plan),
            const SizedBox(height: 20),

            // Fee breakdown
            _SectionLabel('Payment Summary'),
            const SizedBox(height: 10),
            _BreakdownCard(
              joiningFee: _joiningFee,
              subscriptionFee: _subscriptionFee,
              total: _total,
            ),
            const SizedBox(height: 20),

            // Benefits
            _SectionLabel('What\'s Included'),
            const SizedBox(height: 10),
            _BenefitsList(plan: plan),
            const SizedBox(height: 28),

            // Error
            if (_error != null) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: AppColors.error.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        size: 18, color: AppColors.error),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(_error!,
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.error)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // CTA
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _loading ? null : _proceed,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                icon: _loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : Icon(
                        plan.isFree
                            ? Icons.check_circle_rounded
                            : Icons.payment_rounded,
                        size: 20),
                label: Text(
                  _loading
                      ? (plan.isFree ? 'Activating…' : 'Creating order…')
                      : (plan.isFree
                          ? 'Register Subscription'
                          : 'Continue to Payment'),
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                plan.isFree
                    ? 'This plan is free — your subscription activates immediately.'
                    : 'You will be asked to complete payment on the next screen.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 11, color: AppColors.textHint),
              ),
            ),
          ],
        ),
      );
  }
}

// ── Supporting widgets ────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 3, height: 16,
          decoration: BoxDecoration(
              color: AppColors.primary,
              borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 8),
        Text(text,
            style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary)),
      ],
    );
  }
}

class _PlanSummary extends StatelessWidget {
  const _PlanSummary({required this.plan});
  final SubscriptionPlan plan;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.primary, AppColors.primary.withValues(alpha: 0.82)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 48, height: 48,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.workspace_premium_rounded,
                color: Colors.white, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(plan.name,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                if (plan.isCatalogPlan && plan.catalogNodeName != null) ...[
                  Row(
                    children: [
                      const Icon(Icons.folder_outlined,
                          size: 12, color: Colors.white60),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          plan.catalogNodeName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white60, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  '${plan.billingCycle[0].toUpperCase() + plan.billingCycle.substring(1)}  ·  ${plan.durationDays} days',
                  style: const TextStyle(
                      color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({
    required this.joiningFee,
    required this.subscriptionFee,
    required this.total,
  });
  final double joiningFee;
  final double subscriptionFee;
  final double total;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        children: [
          if (joiningFee > 0) ...[
            _Row('Joining Fee', '₹${joiningFee.toStringAsFixed(2)}',
                bold: false),
            const SizedBox(height: 10),
          ],
          _Row('Subscription Fee', '₹${subscriptionFee.toStringAsFixed(2)}',
              bold: false),
          const SizedBox(height: 10),
          const Divider(height: 1),
          const SizedBox(height: 10),
          _Row('Total Payable', '₹${total.toStringAsFixed(2)}', bold: true),
        ],
      ),
    );
  }

  Widget _Row(String label, String value, {required bool bold}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 13,
                color: bold
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
                fontWeight:
                    bold ? FontWeight.w700 : FontWeight.w400)),
        Text(value,
            style: TextStyle(
                fontSize: bold ? 16 : 13,
                fontWeight:
                    bold ? FontWeight.w800 : FontWeight.w600,
                color:
                    bold ? AppColors.primary : AppColors.textPrimary)),
      ],
    );
  }
}

IconData _featureIcon(String key) => switch (key) {
      SubscriptionFeatureKeys.allowCod => Icons.local_atm_rounded,
      SubscriptionFeatureKeys.allowBookingAssignment =>
        Icons.assignment_ind_rounded,
      SubscriptionFeatureKeys.priorityListing => Icons.star_rounded,
      SubscriptionFeatureKeys.reducedCommissionPct => Icons.percent_rounded,
      SubscriptionFeatureKeys.allowCustomPrice => Icons.price_change_rounded,
      _ => Icons.check_circle_outlined,
    };

class _SubscriptionSuccessDialog extends StatelessWidget {
  const _SubscriptionSuccessDialog({
    required this.planName,
    required this.onAddServices,
    required this.onLater,
  });
  final String planName;
  final VoidCallback onAddServices;
  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.check_circle_rounded,
                  size: 48, color: AppColors.success),
            ),
            const SizedBox(height: 20),
            const Text(
              'Subscription Activated!',
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary),
            ),
            const SizedBox(height: 10),
            Text(
              'You have successfully subscribed to $planName.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 13, color: AppColors.textSecondary, height: 1.5),
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onAddServices,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                label: const Text('Add Services Now',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: onLater,
              child: const Text('Maybe Later',
                  style: TextStyle(
                      color: AppColors.textSecondary, fontSize: 14)),
            ),
          ],
        ),
      ),
    );
  }
}

class _BenefitsList extends StatelessWidget {
  const _BenefitsList({required this.plan});
  final SubscriptionPlan plan;

  @override
  Widget build(BuildContext context) {
    final perms = plan.permissions;
    final benefits = <(IconData, String, bool)>[];
    for (final feature in kSubscriptionFeatures) {
      if (feature.type == SubscriptionFeatureType.toggle) {
        if (perms[feature.key] != true) continue;
        benefits.add((_featureIcon(feature.key), feature.label, true));
      } else if (feature.type == SubscriptionFeatureType.quantity) {
        if (!plan.isMaxCustomServicesEnabled) continue;
        final qty = plan.maxCustomServices;
        final label = qty == null
            ? '${feature.label} (Unlimited)'
            : '${feature.label}: $qty';
        benefits.add((_featureIcon(feature.key), label, true));
      } else {
        // percent
        final val = (perms[feature.key] as num?)?.toDouble() ?? 0.0;
        if (val > 0) {
          benefits.add((
            _featureIcon(feature.key),
            '${val.toStringAsFixed(0)}% ${feature.label}',
            true,
          ));
        }
      }
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        children: benefits.map((b) {
          final (icon, label, enabled) = b;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                Icon(icon,
                    size: 18,
                    color: enabled ? AppColors.primary : AppColors.textHint),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(label,
                      style: TextStyle(
                          fontSize: 13,
                          color: enabled
                              ? AppColors.textPrimary
                              : AppColors.textHint,
                          decoration:
                              enabled ? null : TextDecoration.lineThrough)),
                ),
                Icon(
                  enabled
                      ? Icons.check_circle_rounded
                      : Icons.cancel_outlined,
                  size: 18,
                  color:
                      enabled ? AppColors.success : AppColors.textHint,
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}
