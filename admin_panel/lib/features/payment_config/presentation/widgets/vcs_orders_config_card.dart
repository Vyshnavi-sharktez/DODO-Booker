import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../../core/theme/app_theme.dart';
import '../../../settings/application/providers/settings_providers.dart';
import '../../../settings/domain/models/settings_defaults.dart';

class VcsOrdersConfigCard extends ConsumerStatefulWidget {
  const VcsOrdersConfigCard({super.key});

  @override
  ConsumerState<VcsOrdersConfigCard> createState() => _VcsOrdersConfigCardState();
}

class _VcsOrdersConfigCardState extends ConsumerState<VcsOrdersConfigCard> {
  bool? _onlineEnabled;
  bool? _instaHelpOnlineEnabled;
  bool _dirty = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // Read synchronously — settings are almost always loaded before this page
    // opens, so this avoids the addPostFrameCallback two-frame flicker.
    ref.read(settingsNotifierProvider).whenOrNull(data: (settings) {
      _onlineEnabled = SettingsNotifier.effectiveValue(settings, 'vcs_online_payment_enabled') != 'false';
      _instaHelpOnlineEnabled = SettingsNotifier.effectiveValue(settings, 'vcs_instahelp_online_payment_enabled') != 'false';
    });
  }

  Future<void> _save() async {
    final online = _onlineEnabled;
    final ihOnline = _instaHelpOnlineEnabled;
    if (online == null || ihOnline == null) return;
    setState(() => _saving = true);
    try {
      await ref.read(settingsNotifierProvider.notifier).saveSection({
        'vcs_online_payment_enabled': online ? 'true' : 'false',
        'vcs_instahelp_online_payment_enabled': ihOnline ? 'true' : 'false',
      });
      if (mounted) {
        setState(() { _dirty = false; _saving = false; });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Vendor orders payment settings saved'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
          width: 360,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Save failed: $e'),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
          width: 360,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<Map<String, String>>>(settingsNotifierProvider, (_, next) {
      next.whenOrNull(data: (settings) {
        if (!_dirty && mounted) {
          final val = SettingsNotifier.effectiveValue(settings, 'vcs_online_payment_enabled');
          final ihVal = SettingsNotifier.effectiveValue(settings, 'vcs_instahelp_online_payment_enabled');
          setState(() {
            _onlineEnabled = val != 'false';
            _instaHelpOnlineEnabled = ihVal != 'false';
          });
        }
      });
    });

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(),
          _buildBody(),
          _buildActions(),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFF6B46C1).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.store_outlined, color: Color(0xFF6B46C1), size: 20),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Vendor Orders',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                Text(
                  'Control online payment availability for Vendor Catalog Service bookings',
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          if (_dirty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                'Unsaved',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.warning,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Column(
        children: [
          _buildToggle(
            label: 'Enable Online Payments for VCS Bookings',
            hint: 'When off, customers can only pay with cash for vendor catalog service orders',
            value: _onlineEnabled,
            onChanged: (v) => setState(() { _onlineEnabled = v; _dirty = true; }),
          ),
          const SizedBox(height: 10),
          _buildToggle(
            label: 'Enable Online Payments for InstaHelp Orders',
            hint: 'When off, customers can only pay with cash for VCS InstaHelp service orders',
            value: _instaHelpOnlineEnabled,
            onChanged: (v) => setState(() { _instaHelpOnlineEnabled = v; _dirty = true; }),
          ),
        ],
      ),
    );
  }

  Widget _buildActions() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FilledButton.icon(
            onPressed: (_dirty && !_saving && _onlineEnabled != null && _instaHelpOnlineEnabled != null) ? _save : null,
            icon: _saving
                ? const SizedBox(
                    width: 15, height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.save_rounded, size: 16),
            label: const Text('Save Changes'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              disabledBackgroundColor: AppColors.border,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToggle({
    required String label,
    required String hint,
    required bool? value,
    required ValueChanged<bool> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textPrimary)),
                const SizedBox(height: 2),
                Text(hint,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary)),
              ],
            ),
          ),
          Switch(
            value: value ?? false,
            onChanged: value == null ? null : onChanged,
            activeThumbColor: AppColors.success,
          ),
        ],
      ),
    );
  }
}
