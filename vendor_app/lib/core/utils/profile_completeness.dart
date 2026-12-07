import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../features/profile/domain/models/vendor_profile.dart';
import '../constants/app_colors.dart';
import '../routes/route_names.dart';

bool isProfileComplete(VendorProfile p) =>
    p.businessName.trim().isNotEmpty &&
    (p.ownerName != null && p.ownerName!.trim().isNotEmpty) &&
    (p.email != null && p.email!.trim().isNotEmpty) &&
    (p.address != null && p.address!.trim().isNotEmpty);

/// Shows the standard "Complete Your Profile" dialog.
/// Returns true if the profile is already complete (caller may proceed),
/// false if the dialog was shown (caller should abort).
bool guardProfileComplete(
  BuildContext context,
  VendorProfile? profile, {
  String? actionLabel,
}) {
  if (profile != null && isProfileComplete(profile)) return true;

  final message = actionLabel != null
      ? 'Please complete your profile before $actionLabel.'
      : 'Please fill in your business details before proceeding.';

  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.person_outline_rounded, size: 22, color: AppColors.primary),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Complete Your Profile First',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: Text(
        message,
        style: const TextStyle(
            fontSize: 13, color: AppColors.textSecondary, height: 1.5),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Later'),
        ),
        FilledButton.icon(
          onPressed: () {
            Navigator.of(ctx).pop();
            if (profile != null) {
              context.pushNamed(RouteNames.editProfile, extra: profile);
            } else {
              context.push(RoutePaths.profile);
            }
          },
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primary,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          icon: const Icon(Icons.edit_outlined, size: 16),
          label: const Text('Complete Profile'),
        ),
      ],
    ),
  );
  return false;
}
