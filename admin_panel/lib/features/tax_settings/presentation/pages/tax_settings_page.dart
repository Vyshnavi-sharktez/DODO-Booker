import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/theme/app_theme.dart';
import '../../data/tax_settings_repository.dart';

class TaxSettingsPage extends StatefulWidget {
  const TaxSettingsPage({super.key});

  @override
  State<TaxSettingsPage> createState() => _TaxSettingsPageState();
}

class _TaxSettingsPageState extends State<TaxSettingsPage> {
  // ── Tab ───────────────────────────────────────────────────────────────────────
  int _tab = 0; // 0 = DODO Catalog, 1 = Vendor Catalog (VCS)

  // ── DODO Catalog state ────────────────────────────────────────────────────────
  final _repo = TaxSettingsRepository(Supabase.instance.client);
  bool _loading = true;
  bool _saving = false;
  String? _error;
  TaxSettingsConfig? _current;
  bool _isEnabled = true;
  final _taxName = TextEditingController();
  String _taxType = 'percentage';
  final _taxValue = TextEditingController();
  bool _applyOnServices = true;
  bool _applyOnAddons = true;
  bool _applyOnPackages = false;
  bool _displaySeparately = true;

  // ── VCS state ─────────────────────────────────────────────────────────────────
  final _vcsRepo = VcsTaxRepository(Supabase.instance.client);
  bool _vcsLoading = true;
  bool _vcsSaving = false;
  String? _vcsError;
  VcsTaxConfig? _vcsCurrent;
  bool _vcsIsEnabled = false;
  final _vcsTaxName = TextEditingController();
  String _vcsTaxType = 'percentage';
  final _vcsTaxValue = TextEditingController();
  bool _vcsDisplaySeparately = true;

  @override
  void initState() {
    super.initState();
    _load();
    _loadVcs();
  }

  @override
  void dispose() {
    _taxName.dispose();
    _taxValue.dispose();
    _vcsTaxName.dispose();
    _vcsTaxValue.dispose();
    super.dispose();
  }

  // ── DODO Catalog load / save ──────────────────────────────────────────────────

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final cfg = await _repo.fetch();
      _apply(cfg);
    } catch (e) {
      if (mounted) setState(() => _error = 'Failed to load settings: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  void _apply(TaxSettingsConfig cfg) {
    _current = cfg;
    _isEnabled = cfg.isEnabled;
    _taxName.text = cfg.taxName;
    _taxType = cfg.taxType;
    _taxValue.text = cfg.taxValue == cfg.taxValue.truncateToDouble()
        ? cfg.taxValue.toInt().toString()
        : cfg.taxValue.toString();
    _applyOnServices = cfg.applyOnServices;
    _applyOnAddons = cfg.applyOnAddons;
    _applyOnPackages = cfg.applyOnPackages;
    _displaySeparately = cfg.displaySeparately;
  }

  Future<void> _save() async {
    final name = _taxName.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Tax name cannot be empty.');
      return;
    }
    final value = double.tryParse(_taxValue.text.trim());
    if (value == null || value < 0) {
      setState(() => _error = 'Tax value must be a valid non-negative number.');
      return;
    }
    if (_taxType == 'percentage' && value > 100) {
      setState(() => _error = 'Percentage cannot exceed 100.');
      return;
    }
    if (_isEnabled && !_applyOnServices && !_applyOnAddons && !_applyOnPackages) {
      setState(() => _error = 'Select at least one item type to apply tax on.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      final updated = TaxSettingsConfig(
        id: _current?.id,
        isEnabled: _isEnabled,
        taxName: name,
        taxType: _taxType,
        taxValue: value,
        applyOnServices: _applyOnServices,
        applyOnAddons: _applyOnAddons,
        applyOnPackages: _applyOnPackages,
        displaySeparately: _displaySeparately,
      );
      final saved = await _repo.save(updated);
      if (mounted) {
        setState(() => _current = saved);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('DODO Catalog tax settings saved.'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Save failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── VCS load / save ───────────────────────────────────────────────────────────

  Future<void> _loadVcs() async {
    setState(() => _vcsLoading = true);
    try {
      final cfg = await _vcsRepo.fetch();
      _applyVcs(cfg ?? VcsTaxConfig.empty());
    } catch (e) {
      if (mounted) setState(() => _vcsError = 'Failed to load VCS settings: $e');
    }
    if (mounted) setState(() => _vcsLoading = false);
  }

  void _applyVcs(VcsTaxConfig cfg) {
    _vcsCurrent = cfg;
    _vcsIsEnabled = cfg.isEnabled;
    _vcsTaxName.text = cfg.taxName;
    _vcsTaxType = cfg.taxType;
    _vcsTaxValue.text = cfg.taxValue == cfg.taxValue.truncateToDouble()
        ? cfg.taxValue.toInt().toString()
        : cfg.taxValue.toString();
    _vcsDisplaySeparately = cfg.displaySeparately;
  }

  Future<void> _saveVcs() async {
    if (_vcsIsEnabled) {
      final name = _vcsTaxName.text.trim();
      if (name.isEmpty) {
        setState(() => _vcsError = 'Tax name cannot be empty.');
        return;
      }
      final value = double.tryParse(_vcsTaxValue.text.trim());
      if (value == null || value < 0) {
        setState(() => _vcsError = 'Tax value must be a valid non-negative number.');
        return;
      }
      if (_vcsTaxType == 'percentage' && value > 100) {
        setState(() => _vcsError = 'Percentage cannot exceed 100.');
        return;
      }
    }
    setState(() { _vcsSaving = true; _vcsError = null; });
    try {
      final value = double.tryParse(_vcsTaxValue.text.trim()) ?? 0;
      final updated = VcsTaxConfig(
        id: _vcsCurrent?.id,
        isEnabled: _vcsIsEnabled,
        taxName: _vcsTaxName.text.trim().isEmpty ? 'GST' : _vcsTaxName.text.trim(),
        taxType: _vcsTaxType,
        taxValue: value,
        displaySeparately: _vcsDisplaySeparately,
      );
      final saved = await _vcsRepo.save(updated);
      if (mounted) {
        setState(() => _vcsCurrent = saved);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('VCS tax settings saved.'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) setState(() => _vcsError = 'Save failed: $e');
    } finally {
      if (mounted) setState(() => _vcsSaving = false);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Page header ──────────────────────────────────────────────────
              const Text(
                'Tax Settings',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Configure tax for DODO Catalog and Vendor Catalog Services independently.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 20),

              // ── Tab switcher ─────────────────────────────────────────────────
              _TaxTabSwitcher(
                selectedIndex: _tab,
                onChanged: (i) => setState(() => _tab = i),
              ),
              const SizedBox(height: 24),

              // ── Active section ───────────────────────────────────────────────
              if (_tab == 0) _buildDodoSection() else _buildVcsSection(),
            ],
          ),
        ),
      ),
    );
  }

  // ── DODO Catalog section ──────────────────────────────────────────────────────

  Widget _buildDodoSection() {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: CircularProgressIndicator(),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InfoBanner(children: [
          _BulletRow(text: 'Applies to bookings made through the DODO service catalog.'),
          const SizedBox(height: 4),
          _BulletRow(text: 'Percentage tax is calculated as a fraction of the subtotal (e.g. 18% GST).'),
          const SizedBox(height: 4),
          _BulletRow(text: 'Fixed tax adds a flat amount regardless of order size.'),
          const SizedBox(height: 4),
          _BulletRow(text: 'Disabling tax sets it to ₹0 at checkout without changing existing records.'),
        ]),
        const SizedBox(height: 24),

        _Card(
          title: 'Status',
          child: _StatusRow(
            isEnabled: _isEnabled,
            onChanged: (v) => setState(() => _isEnabled = v),
          ),
        ),
        const SizedBox(height: 16),

        _Card(
          title: 'Tax Name',
          child: TextFormField(
            controller: _taxName,
            decoration: InputDecoration(
              hintText: 'e.g. GST, VAT, Service Tax',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
        ),
        const SizedBox(height: 16),

        _Card(
          title: 'Tax Type',
          child: Row(
            children: [
              Expanded(
                child: _TypeButton(
                  label: 'Percentage (%)',
                  icon: Icons.percent_rounded,
                  selected: _taxType == 'percentage',
                  onTap: () => setState(() => _taxType = 'percentage'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _TypeButton(
                  label: 'Fixed Amount (₹)',
                  icon: Icons.currency_rupee_rounded,
                  selected: _taxType == 'fixed',
                  onTap: () => setState(() => _taxType = 'fixed'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        _Card(
          title: 'Tax Value',
          child: TextFormField(
            controller: _taxValue,
            decoration: InputDecoration(
              hintText: _taxType == 'percentage' ? 'e.g. 18' : 'e.g. 50',
              suffixText: _taxType == 'percentage' ? '%' : '₹',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,4}')),
            ],
          ),
        ),
        const SizedBox(height: 16),

        _Card(
          title: 'Applies On',
          child: Column(
            children: [
              _CheckRow(
                label: 'Services',
                subtitle: 'All booked services in the cart.',
                value: _applyOnServices,
                onChanged: (v) => setState(() => _applyOnServices = v ?? false),
              ),
              const Divider(height: 16, color: AppColors.border),
              _CheckRow(
                label: 'Add-ons',
                subtitle: 'Additional add-ons selected with a service.',
                value: _applyOnAddons,
                onChanged: (v) => setState(() => _applyOnAddons = v ?? false),
              ),
              const Divider(height: 16, color: AppColors.border),
              _CheckRow(
                label: 'Packages',
                subtitle: 'Bundled service packages.',
                value: _applyOnPackages,
                onChanged: (v) => setState(() => _applyOnPackages = v ?? false),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        _Card(
          title: 'Display',
          child: _DisplaySeparatelyRow(
            value: _displaySeparately,
            onChanged: (v) => setState(() => _displaySeparately = v),
          ),
        ),

        if (_error != null) ...[
          const SizedBox(height: 16),
          _ErrorBanner(message: _error!),
        ],

        const SizedBox(height: 24),

        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: AppColors.primary,
            ),
            child: _saving
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Save DODO Catalog Tax Settings',
                    style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),

        const SizedBox(height: 32),
        _TaxOverridesSection(),
      ],
    );
  }

  // ── VCS section ───────────────────────────────────────────────────────────────

  Widget _buildVcsSection() {
    if (_vcsLoading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: CircularProgressIndicator(),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InfoBanner(children: [
          _BulletRow(text: 'Applies only to bookings made through Vendor Catalog Services (VCS).'),
          const SizedBox(height: 4),
          _BulletRow(text: 'Completely independent of DODO Catalog tax — changes here never affect DODO orders.'),
          const SizedBox(height: 4),
          _BulletRow(text: 'Leaving this disabled (or saving with no row) means zero tax on all VCS orders.'),
          const SizedBox(height: 4),
          _BulletRow(text: 'Per-service tax overrides in Catalog Config still take precedence when configured.'),
        ]),
        const SizedBox(height: 24),

        _Card(
          title: 'Status',
          child: _StatusRow(
            isEnabled: _vcsIsEnabled,
            onChanged: (v) => setState(() => _vcsIsEnabled = v),
          ),
        ),

        if (_vcsIsEnabled) ...[
          const SizedBox(height: 16),

          _Card(
            title: 'Tax Name',
            child: TextFormField(
              controller: _vcsTaxName,
              decoration: InputDecoration(
                hintText: 'e.g. GST, VAT, Service Tax',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
            ),
          ),
          const SizedBox(height: 16),

          _Card(
            title: 'Tax Type',
            child: Row(
              children: [
                Expanded(
                  child: _TypeButton(
                    label: 'Percentage (%)',
                    icon: Icons.percent_rounded,
                    selected: _vcsTaxType == 'percentage',
                    onTap: () => setState(() => _vcsTaxType = 'percentage'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _TypeButton(
                    label: 'Fixed Amount (₹)',
                    icon: Icons.currency_rupee_rounded,
                    selected: _vcsTaxType == 'fixed',
                    onTap: () => setState(() => _vcsTaxType = 'fixed'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          _Card(
            title: 'Tax Value',
            child: TextFormField(
              controller: _vcsTaxValue,
              decoration: InputDecoration(
                hintText: _vcsTaxType == 'percentage' ? 'e.g. 18' : 'e.g. 50',
                suffixText: _vcsTaxType == 'percentage' ? '%' : '₹',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,4}')),
              ],
            ),
          ),
          const SizedBox(height: 16),

          _Card(
            title: 'Display',
            child: _DisplaySeparatelyRow(
              value: _vcsDisplaySeparately,
              onChanged: (v) => setState(() => _vcsDisplaySeparately = v),
            ),
          ),
        ],

        if (_vcsError != null) ...[
          const SizedBox(height: 16),
          _ErrorBanner(message: _vcsError!),
        ],

        const SizedBox(height: 24),

        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _vcsSaving ? null : _saveVcs,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: AppColors.primary,
            ),
            child: _vcsSaving
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Save VCS Tax Settings',
                    style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }
}

// ── Private sub-widgets ────────────────────────────────────────────────────────

class _TaxTabSwitcher extends StatelessWidget {
  const _TaxTabSwitcher({
    required this.selectedIndex,
    required this.onChanged,
  });
  final int selectedIndex;
  final void Function(int) onChanged;

  static const _labels = ['DODO Catalog', 'Vendor Catalog (VCS)'];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: List.generate(_labels.length, (i) {
          final selected = selectedIndex == i;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: selected ? AppColors.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  _labels[i],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.isEnabled, required this.onChanged});
  final bool isEnabled;
  final void Function(bool) onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          isEnabled ? Icons.receipt_long_rounded : Icons.receipt_outlined,
          color: isEnabled ? AppColors.success : AppColors.textSecondary,
          size: 20,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isEnabled ? 'Tax Enabled' : 'Tax Disabled',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                isEnabled
                    ? 'Tax will be added to orders at checkout.'
                    : 'No tax will be charged at checkout.',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        Switch(
          value: isEnabled,
          onChanged: onChanged,
          activeColor: AppColors.success,
        ),
      ],
    );
  }
}

class _DisplaySeparatelyRow extends StatelessWidget {
  const _DisplaySeparatelyRow({required this.value, required this.onChanged});
  final bool value;
  final void Function(bool) onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Show tax as a separate line',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                value
                    ? 'Tax appears as its own line in the checkout price summary.'
                    : 'Tax is silently included in the total without a separate line.',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        Switch(value: value, onChanged: onChanged, activeColor: AppColors.primary),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  final String title;
  final Widget child;

  const _Card({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _TypeButton extends StatelessWidget {
  const _TypeButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary.withValues(alpha: 0.08)
              : AppColors.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 16,
                color:
                    selected ? AppColors.primary : AppColors.textSecondary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight:
                      selected ? FontWeight.w700 : FontWeight.w400,
                  color: selected
                      ? AppColors.primary
                      : AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.label,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String subtitle;
  final bool value;
  final ValueChanged<bool?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Checkbox(
          value: value,
          onChanged: onChanged,
          activeColor: AppColors.primary,
          visualDensity: VisualDensity.compact,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InfoBanner extends StatelessWidget {
  final List<Widget> children;
  const _InfoBanner({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded,
                  color: AppColors.primary, size: 16),
              const SizedBox(width: 8),
              const Text(
                'How tax settings work',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

class _BulletRow extends StatelessWidget {
  final String text;
  const _BulletRow({required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 5),
          child: Icon(Icons.circle, size: 5, color: AppColors.textSecondary),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
                fontSize: 12, color: AppColors.textSecondary, height: 1.5),
          ),
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: AppColors.error, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message,
                style: TextStyle(color: AppColors.error, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

// ── Per-service tax overrides section ─────────────────────────────────────────

class _TaxOverridesSection extends StatefulWidget {
  @override
  State<_TaxOverridesSection> createState() => _TaxOverridesSectionState();
}

class _TaxOverridesSectionState extends State<_TaxOverridesSection> {
  final _repo = TaxOverridesRepository(Supabase.instance.client);
  List<TaxOverrideRow>? _rows;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _repo.fetchAll();
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) setState(() => _error = 'Failed to load overrides: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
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
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'PER-SERVICE TAX OVERRIDES',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                        letterSpacing: 0.3,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Services with a custom tax config that overrides the global setting.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _loading ? null : _load,
                icon: _loading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
                tooltip: 'Refresh',
                color: AppColors.textSecondary,
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_error != null)
            _ErrorBanner(message: _error!)
          else if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_rows == null || _rows!.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline_rounded,
                      size: 16, color: AppColors.textSecondary),
                  SizedBox(width: 8),
                  Text(
                    'No per-service overrides. Global tax applies to all services.',
                    style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                // Header row
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: Text(
                          'Service / Node',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          'Tax',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          'Scope',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 72,
                        child: Text(
                          'Status',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                ...List.generate(_rows!.length, (i) {
                  final row = _rows![i];
                  final isLast = i == _rows!.length - 1;
                  final valueLabel = row.taxType == 'fixed'
                      ? '₹${row.taxValue.toInt()} fixed'
                      : '${row.taxValue % 1 == 0 ? row.taxValue.toInt() : row.taxValue}% ${row.taxName}';
                  final scopeLabel =
                      row.isCustomService ? 'Vendor service' : row.isPathScoped ? 'Path-specific' : 'All occurrences';
                  final scopeColor = row.isCustomService
                      ? const Color(0xFF7C3AED)
                      : row.isPathScoped
                          ? const Color(0xFFD97706)
                          : AppColors.primary;

                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: Text(
                                row.displayName,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: AppColors.textPrimary,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                valueLabel,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: scopeColor.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  scopeLabel,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: scopeColor,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 72,
                              child: Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: row.isEnabled
                                        ? AppColors.success.withValues(alpha: 0.1)
                                        : AppColors.error.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    row.isEnabled ? 'On' : 'Off',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: row.isEnabled
                                          ? AppColors.success
                                          : AppColors.error,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!isLast)
                        const Divider(height: 1, color: AppColors.border),
                    ],
                  );
                }),
              ],
            ),
        ],
      ),
    );
  }
}
