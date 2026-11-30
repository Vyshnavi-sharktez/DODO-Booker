import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../../core/theme/app_theme.dart';
import '../../../../../core/widgets/image_upload_field.dart';
import '../../domain/models/catalog_node.dart';

/// Single form dialog for creating and editing any catalog node at any depth.
/// The parent context is shown at the top when creating a child node.
///
/// When [hasChildren] is true all booking-specific configuration (Bookable
/// toggle, Base Price, Duration) is hidden — the node acts as a navigation
/// node regardless of the stored is_bookable flag. Stored values are never
/// cleared; they reappear automatically once all children are removed.
class CatalogNodeFormDialog extends StatefulWidget {
  const CatalogNodeFormDialog({
    super.key,
    this.existing,
    this.parentNode,
    this.hasChildren = false,
    required this.onSave,
  });

  /// Non-null when editing an existing node.
  final CatalogNode? existing;

  /// Non-null when creating a child — shown as context at the top.
  final CatalogNode? parentNode;

  /// True when the node currently has one or more children. When true,
  /// all booking UI is hidden (values are preserved in the database).
  final bool hasChildren;

  final Future<void> Function({
    required String name,
    required String slug,
    String? description,
    String? imageUrl,
    String? mobileImageUrl,
    String? iconKey,
    required bool isActive,
    required bool isBookable,
    double? basePrice,
    int? estimatedDuration,
    double? minimumOrderAmount,
    String discountType,
    double discountValue,
    List<Map<String, dynamic>> includedItems,
    List<Map<String, dynamic>> excludedItems,
    bool warrantyEnabled,
    int? warrantyDays,
    String? warrantyCovers,
    String? warrantyExclusions,
    bool serviceChargeEnabled,
    double serviceChargeAmount,
  }) onSave;

  @override
  State<CatalogNodeFormDialog> createState() => _CatalogNodeFormDialogState();
}

class _CatalogNodeFormDialogState extends State<CatalogNodeFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _name;
  late final TextEditingController _description;
  String? _imageUrl;
  String? _mobileImageUrl;
  late final TextEditingController _iconKey;
  late final TextEditingController _basePrice;
  late final TextEditingController _minOrderAmount;

  late bool _isActive;
  late bool _isBookable;
  late String _discountType;
  late final TextEditingController _discountValue;
  List<Map<String, dynamic>> _includedItems = [];
  List<Map<String, dynamic>> _excludedItems = [];
  late final String _tempNodeId;
  bool _addingIncluded = false;
  bool _addingExcluded = false;
  late final TextEditingController _newIncludedCtrl;
  late final TextEditingController _newExcludedCtrl;
  late bool _warrantyEnabled;
  late final TextEditingController _warrantyDays;
  late final TextEditingController _warrantyCovers;
  late final TextEditingController _warrantyExclusions;
  bool _serviceChargeEnabled = false;
  late final TextEditingController _serviceChargeAmount;
  bool _saving = false;

  /// True when this dialog is creating or editing a root-level (no-parent) node.
  /// Root nodes are always navigation categories — they can never be bookable.
  bool get _isRootContext =>
      widget.parentNode == null &&
      (widget.existing == null || widget.existing!.isRoot);

  /// True when the node is a bookable leaf product. SC must NOT be shown here.
  bool get _isEffectivelyBookable =>
      _isBookable && !_isRootContext && !widget.hasChildren;

  String get _nodeImageId => widget.existing?.id ?? _tempNodeId;

  @override
  void initState() {
    super.initState();
    _tempNodeId = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _description = TextEditingController(text: e?.description ?? '');
    _imageUrl = e?.imageUrl?.isNotEmpty == true ? e!.imageUrl : null;
    _mobileImageUrl = e?.mobileImageUrl?.isNotEmpty == true ? e!.mobileImageUrl : null;
    _iconKey = TextEditingController(text: e?.iconKey ?? '');
    _basePrice = TextEditingController(
      text: e?.basePrice != null ? e!.basePrice!.toStringAsFixed(2) : '',
    );
    _minOrderAmount = TextEditingController(
      text: e?.minimumOrderAmount != null
          ? e!.minimumOrderAmount!.toStringAsFixed(2)
          : '',
    );
    _isActive = e?.isActive ?? true;
    _isBookable = e?.isBookable ?? false;
    _discountType = e?.discountType ?? 'percentage';
    _discountValue = TextEditingController(
      text: (e != null && e.discountValue > 0)
          ? e.discountValue.toStringAsFixed(0)
          : '',
    );
    _includedItems = List.from(e?.includedItems ?? []);
    _excludedItems = List.from(e?.excludedItems ?? []);
    _newIncludedCtrl = TextEditingController();
    _newExcludedCtrl = TextEditingController();
    _warrantyEnabled = e?.warrantyEnabled ?? false;
    _warrantyDays = TextEditingController(
      text: e?.warrantyDays != null ? e!.warrantyDays!.toString() : '',
    );
    _warrantyCovers = TextEditingController(text: e?.warrantyCovers ?? '');
    _warrantyExclusions = TextEditingController(text: e?.warrantyExclusions ?? '');
    _serviceChargeAmount = TextEditingController();
    if (e != null) _loadServiceChargeConfig(e.id);
  }

  Future<void> _loadServiceChargeConfig(String nodeId) async {
    try {
      final row = await Supabase.instance.client
          .from('catalog_node_configs')
          .select('is_enabled, config')
          .eq('node_id', nodeId)
          .eq('module', 'service_charge')
          .maybeSingle();
      if (row != null && mounted) {
        final enabled = (row['is_enabled'] as bool?) ?? false;
        final cfg = row['config'] as Map<String, dynamic>?;
        final amount = (cfg?['amount'] as num?)?.toDouble() ?? 0.0;
        setState(() {
          _serviceChargeEnabled = enabled;
          _serviceChargeAmount.text =
              amount > 0 ? amount.toStringAsFixed(0) : '';
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _iconKey.dispose();
    _basePrice.dispose();
    _minOrderAmount.dispose();
    _discountValue.dispose();
    _newIncludedCtrl.dispose();
    _newExcludedCtrl.dispose();
    _warrantyDays.dispose();
    _warrantyCovers.dispose();
    _warrantyExclusions.dispose();
    _serviceChargeAmount.dispose();
    super.dispose();
  }

  String _toSlug(String value) {
    return value
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[^a-z0-9\s-]'), '')
        .replaceAll(RegExp(r'\s+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(
        name: _name.text.trim(),
        slug: _toSlug(_name.text.trim()),
        description:
            _description.text.trim().isEmpty ? null : _description.text.trim(),
        imageUrl: _imageUrl,
        mobileImageUrl: _mobileImageUrl,
        iconKey: _iconKey.text.trim().isEmpty ? null : _iconKey.text.trim(),
        isActive: _isActive,
        isBookable: _isRootContext ? false : _isBookable,
        basePrice: _isBookable && !_isRootContext && _basePrice.text.trim().isNotEmpty
            ? double.tryParse(_basePrice.text.trim())
            : null,
        estimatedDuration: widget.existing?.estimatedDuration,
        minimumOrderAmount:
            _isBookable && _minOrderAmount.text.trim().isNotEmpty
                ? double.tryParse(_minOrderAmount.text.trim())
                : null,
        discountType: _discountType,
        discountValue:
            double.tryParse(_discountValue.text.trim()) ?? 0,
        includedItems: _isBookable ? List.from(_includedItems) : const [],
        excludedItems: _isBookable ? List.from(_excludedItems) : const [],
        warrantyEnabled: _isBookable ? _warrantyEnabled : false,
        warrantyDays: (_isBookable && _warrantyEnabled && _warrantyDays.text.trim().isNotEmpty)
            ? int.tryParse(_warrantyDays.text.trim())
            : null,
        warrantyCovers: (_isBookable && _warrantyEnabled && _warrantyCovers.text.trim().isNotEmpty)
            ? _warrantyCovers.text.trim()
            : null,
        warrantyExclusions: (_isBookable && _warrantyEnabled && _warrantyExclusions.text.trim().isNotEmpty)
            ? _warrantyExclusions.text.trim()
            : null,
        serviceChargeEnabled: !_isEffectivelyBookable && _serviceChargeEnabled,
        serviceChargeAmount: (!_isEffectivelyBookable && _serviceChargeEnabled && _serviceChargeAmount.text.trim().isNotEmpty)
            ? (double.tryParse(_serviceChargeAmount.text.trim()) ?? 0)
            : 0,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(isEdit),
            Flexible(child: _buildForm()),
            _buildFooter(isEdit),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(bool isEdit) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
      decoration: const BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Row(
        children: [
          Icon(
            isEdit ? Icons.edit_rounded : Icons.add_circle_outline_rounded,
            color: Colors.white,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isEdit ? 'Edit Node' : 'New Node',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (!isEdit && widget.parentNode != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Under: ${widget.parentNode!.name}',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, color: Colors.white70),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _buildForm() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Name
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Name *',
                hintText: 'e.g. MacBook Air',
              ),
              textCapitalization: TextCapitalization.words,
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Required' : null,
            ),
            const SizedBox(height: 16),

            // Web Image
            ImageUploadField(
              label: 'Web Image',
              value: _imageUrl,
              onChanged: (url) => setState(() => _imageUrl = url),
              bucket: 'catalog-images',
              pathPrefix: 'catalog-nodes/',
            ),
            const SizedBox(height: 12),

            // Mobile Image
            ImageUploadField(
              label: 'Mobile Image (leave empty to use Web Image)',
              value: _mobileImageUrl,
              onChanged: (url) => setState(() => _mobileImageUrl = url),
              bucket: 'catalog-images',
              pathPrefix: 'catalog-nodes/mobile/',
            ),
            const SizedBox(height: 20),

            // ── Toggles ──────────────────────────────────────────────────────
            _buildToggleRow(
              icon: Icons.visibility_outlined,
              label: 'Globally Active',
              subtitle: 'Disable to hide from all catalog paths and search',
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
              activeColor: AppColors.success,
            ),

            // ── Booking configuration ─────────────────────────────────────
            // Hidden when the node has children. A node with children is a
            // navigation node at every depth — booking is only possible at
            // childless leaf nodes. Stored values (is_bookable, base_price,
            // estimated_duration) are never cleared; they reappear here
            // automatically once all children are removed.
            if (widget.hasChildren) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.18),
                  ),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.account_tree_outlined,
                        size: 16, color: AppColors.primary),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Booking configuration is hidden because this node '
                        'has children. It acts as a navigation node. '
                        'Remove all children to configure booking details.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.primary,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (_isRootContext) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.18),
                  ),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.category_outlined,
                        size: 16, color: AppColors.primary),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Root category nodes cannot be bookable. '
                        'Use "Add Item inside" to create bookable services under this category.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.primary,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 10),
              _buildToggleRow(
                icon: Icons.bookmark_outline_rounded,
                label: 'Bookable',
                subtitle: 'Customer can book this node directly',
                value: _isBookable,
                onChanged: (v) => setState(() => _isBookable = v),
                activeColor: AppColors.accent,
              ),

              // ── Service fields (only when bookable) ─────────────────────
              if (_isBookable) ...[
                const SizedBox(height: 20),
                const Divider(),
                const SizedBox(height: 12),
                const Text(
                  'Booking Details',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Only used when this node is booked directly.',
                  style: TextStyle(
                      fontSize: 12, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _description,
                  decoration: const InputDecoration(
                    labelText: 'Description',
                    hintText: 'Describe this service for customers…',
                    alignLabelWithHint: true,
                  ),
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _basePrice,
                  decoration: const InputDecoration(
                    labelText: 'Base Price (₹)',
                    prefixIcon: Icon(Icons.currency_rupee),
                  ),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                        RegExp(r'^\d+\.?\d{0,2}')),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _minOrderAmount,
                  decoration: const InputDecoration(
                    labelText: 'Min Order Amount (₹)',
                    hintText: 'Leave blank for no minimum',
                    prefixIcon: Icon(Icons.production_quantity_limits_rounded),
                    helperText:
                        'Customer must meet this amount to proceed with booking.',
                  ),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                        RegExp(r'^\d+\.?\d{0,2}')),
                  ],
                ),

                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text(
                      'Discount',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '(optional)',
                      style: TextStyle(
                          fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ToggleButtons(
                      isSelected: [
                        _discountType == 'percentage',
                        _discountType == 'flat',
                      ],
                      onPressed: (i) => setState(
                          () => _discountType = i == 0 ? 'percentage' : 'flat'),
                      borderRadius: BorderRadius.circular(6),
                      selectedColor: Colors.white,
                      fillColor: AppColors.primary,
                      textStyle: const TextStyle(fontSize: 13),
                      constraints: const BoxConstraints(
                          minWidth: 44, minHeight: 42),
                      children: const [
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text('%'),
                        ),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text('₹'),
                        ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _discountValue,
                        decoration: InputDecoration(
                          labelText: _discountType == 'percentage'
                              ? 'Discount %'
                              : 'Discount ₹',
                          hintText: '0',
                          prefixText:
                              _discountType == 'flat' ? '₹ ' : null,
                          suffixText:
                              _discountType == 'percentage' ? '%' : null,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                              RegExp(r'^\d*\.?\d{0,2}')),
                        ],
                      ),
                    ),
                  ],
                ),

                // ── Warranty Configuration ───────────────────────────────
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 12),
                _buildToggleRow(
                  icon: Icons.verified_rounded,
                  label: 'Warranty Coverage',
                  subtitle: 'Issue a service warranty when booking is completed',
                  value: _warrantyEnabled,
                  onChanged: (v) => setState(() {
                    _warrantyEnabled = v;
                    if (!v) {
                      _warrantyDays.clear();
                      _warrantyCovers.clear();
                      _warrantyExclusions.clear();
                    }
                  }),
                  activeColor: AppColors.accent,
                ),
                if (_warrantyEnabled) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _warrantyDays,
                    decoration: const InputDecoration(
                      labelText: 'Warranty Duration (Days) *',
                      hintText: 'e.g. 30',
                      suffixText: 'days',
                      prefixIcon: Icon(Icons.timer_outlined),
                      helperText:
                          'Number of days warranty remains active after completion.',
                    ),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    validator: (v) {
                      if (!_isBookable || !_warrantyEnabled) return null;
                      if (v == null || v.trim().isEmpty) {
                        return 'Warranty duration is required when enabled';
                      }
                      final days = int.tryParse(v.trim());
                      if (days == null || days <= 0) {
                        return 'Duration must be greater than 0 days';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _warrantyCovers,
                    decoration: const InputDecoration(
                      labelText: 'Warranty Covers',
                      hintText: 'One item per line…',
                      prefixIcon: Icon(Icons.check_circle_outline_rounded),
                      helperText: 'What is included under this warranty.',
                      alignLabelWithHint: true,
                    ),
                    maxLines: 4,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _warrantyExclusions,
                    decoration: const InputDecoration(
                      labelText: 'Warranty Does Not Cover',
                      hintText: 'One item per line…',
                      prefixIcon: Icon(Icons.cancel_outlined),
                      helperText: 'What is excluded from this warranty.',
                      alignLabelWithHint: true,
                    ),
                    maxLines: 4,
                  ),
                ],

                // ── What's Included / Excluded ───────────────────────────
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 12),
                _buildAccentSection(
                  icon: Icons.check_circle_outline_rounded,
                  title: "What's Included",
                  color: const Color(0xFF4CAF50),
                ),
                const SizedBox(height: 8),
                ..._includedItems.asMap().entries.map((entry) => _buildItemRow(
                      entry.value,
                      onRemove: () => setState(() => _includedItems.removeAt(entry.key)),
                      onEdit: (updated) => setState(() => _includedItems[entry.key] = updated),
                    )),
                if (_includedItems.isEmpty && !_addingIncluded)
                  _emptyNote('No items yet.'),
                if (_addingIncluded)
                  _buildInlineItemInput(
                    ctrl: _newIncludedCtrl,
                    onAdd: () {
                      final v = _newIncludedCtrl.text.trim();
                      if (v.isNotEmpty) {
                        setState(() {
                          _includedItems.add({'name': v, 'image_url': null});
                          _newIncludedCtrl.clear();
                          _addingIncluded = false;
                        });
                      }
                    },
                    onCancel: () => setState(() {
                      _addingIncluded = false;
                      _newIncludedCtrl.clear();
                    }),
                  )
                else
                  _buildAddLink(
                    '+ Add included item',
                    () => setState(() => _addingIncluded = true),
                  ),

                const SizedBox(height: 20),

                _buildAccentSection(
                  icon: Icons.cancel_outlined,
                  title: "What's Excluded",
                  color: const Color(0xFFF44336),
                ),
                const SizedBox(height: 8),
                ..._excludedItems.asMap().entries.map((entry) => _buildItemRow(
                      entry.value,
                      onRemove: () => setState(() => _excludedItems.removeAt(entry.key)),
                      onEdit: (updated) => setState(() => _excludedItems[entry.key] = updated),
                    )),
                if (_excludedItems.isEmpty && !_addingExcluded)
                  _emptyNote('No items yet.'),
                if (_addingExcluded)
                  _buildInlineItemInput(
                    ctrl: _newExcludedCtrl,
                    onAdd: () {
                      final v = _newExcludedCtrl.text.trim();
                      if (v.isNotEmpty) {
                        setState(() {
                          _excludedItems.add({'name': v, 'image_url': null});
                          _newExcludedCtrl.clear();
                          _addingExcluded = false;
                        });
                      }
                    },
                    onCancel: () => setState(() {
                      _addingExcluded = false;
                      _newExcludedCtrl.clear();
                    }),
                  )
                else
                  _buildAddLink(
                    '+ Add excluded item',
                    () => setState(() => _addingExcluded = true),
                  ),
              ],
            ],

            // ── Service Charge — non-bookable navigation nodes only ─────────
            // Bookable leaf products are excluded. Charge resolves via hierarchy.
            if (!_isEffectivelyBookable) ...[
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 12),
              _buildToggleRow(
                icon: Icons.receipt_long_outlined,
                label: 'Service Charge',
                subtitle: 'Fixed charge applied once per booking for products under this node',
                value: _serviceChargeEnabled,
                onChanged: (v) => setState(() {
                  _serviceChargeEnabled = v;
                  if (!v) _serviceChargeAmount.clear();
                }),
                activeColor: AppColors.primary,
              ),
              if (_serviceChargeEnabled) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _serviceChargeAmount,
                  decoration: const InputDecoration(
                    labelText: 'Charge Amount (₹) *',
                    prefixIcon: Icon(Icons.currency_rupee),
                    helperText:
                        'Applied once per booking, resolved via hierarchy from product upward.',
                  ),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                        RegExp(r'^\d+\.?\d{0,2}')),
                  ],
                  validator: (v) {
                    if (_isEffectivelyBookable || !_serviceChargeEnabled) return null;
                    if (v == null || v.trim().isEmpty) {
                      return 'Amount is required when service charge is enabled';
                    }
                    final amt = double.tryParse(v.trim());
                    if (amt == null || amt <= 0) return 'Amount must be greater than 0';
                    return null;
                  },
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAccentSection({
    required IconData icon,
    required String title,
    required Color color,
  }) {
    return Container(
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      padding: const EdgeInsets.only(left: 10),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            title,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary),
          ),
        ],
      ),
    );
  }

  Widget _buildItemRow(
    Map<String, dynamic> item, {
    required VoidCallback onRemove,
    required void Function(Map<String, dynamic> updated) onEdit,
  }) {
    final name = item['name'] as String? ?? '';
    final imgUrl = item['image_url'] as String?;
    final hasImage = imgUrl != null && imgUrl.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          const Icon(Icons.drag_indicator_rounded,
              size: 16, color: AppColors.textSecondary),
          const SizedBox(width: 6),
          if (hasImage)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.network(imgUrl!, width: 36, height: 36, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(width: 36, height: 36)),
              ),
            ),
          Expanded(
            child: Text(name,
                style: const TextStyle(
                    fontSize: 13, color: AppColors.textPrimary)),
          ),
          GestureDetector(
            onTap: () async {
              final ctrl = TextEditingController(text: name);
              String? editedImgUrl = imgUrl;
              final result = await showDialog<Map<String, dynamic>?>(
                context: context,
                builder: (ctx) => StatefulBuilder(
                  builder: (ctx, setDlg) => Dialog(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    child: SizedBox(
                      width: 420,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Edit item',
                                style: TextStyle(
                                    fontSize: 15, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 10),
                            TextField(
                              controller: ctrl,
                              autofocus: true,
                              maxLines: null,
                              decoration: const InputDecoration(
                                labelText: 'Item name',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                              ),
                              style: const TextStyle(fontSize: 13),
                            ),
                            const SizedBox(height: 12),
                            ImageUploadField(
                              label: 'Image (optional)',
                              value: editedImgUrl,
                              onChanged: (url) =>
                                  setDlg(() => editedImgUrl = url),
                              bucket: 'catalog-images',
                              pathPrefix:
                                  'catalog-nodes/$_nodeImageId/items/',
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.of(ctx).pop(null),
                                  child: const Text('Cancel'),
                                ),
                                const SizedBox(width: 4),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact),
                                  onPressed: () {
                                    final v = ctrl.text.trim();
                                    if (v.isEmpty) return;
                                    Navigator.of(ctx).pop({
                                      'name': v,
                                      'image_url': editedImgUrl?.isEmpty ==
                                              true
                                          ? null
                                          : editedImgUrl,
                                    });
                                  },
                                  child: const Text('Save',
                                      style: TextStyle(fontSize: 13)),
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
              ctrl.dispose();
              if (result != null) onEdit(result);
            },
            child: const Icon(Icons.edit_outlined,
                size: 16, color: AppColors.textSecondary),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (ctx) => Dialog(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                  child: SizedBox(
                    width: 400,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Remove item?',
                              style: TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 8),
                          Text('Remove "$name"?',
                              style: const TextStyle(fontSize: 13),
                              softWrap: true),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: () => Navigator.of(ctx).pop(false),
                                child: const Text('Cancel'),
                              ),
                              const SizedBox(width: 4),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                    backgroundColor: AppColors.error,
                                    visualDensity: VisualDensity.compact),
                                onPressed: () => Navigator.of(ctx).pop(true),
                                child: const Text('Remove',
                                    style: TextStyle(fontSize: 13)),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
              if (confirmed == true) onRemove();
            },
            child: const Icon(Icons.close_rounded,
                size: 16, color: AppColors.error),
          ),
        ],
      ),
    );
  }

  Widget _buildInlineItemInput({
    required TextEditingController ctrl,
    required VoidCallback onAdd,
    required VoidCallback onCancel,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: ctrl,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Enter item...',
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide:
                      const BorderSide(color: AppColors.border, width: 0.8),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide:
                      const BorderSide(color: AppColors.border, width: 0.8),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(onPressed: onAdd, child: const Text('Add')),
          TextButton(onPressed: onCancel, child: const Text('Cancel')),
        ],
      ),
    );
  }

  Widget _buildAddLink(String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          label,
          style: const TextStyle(
              fontSize: 13,
              color: AppColors.primary,
              fontWeight: FontWeight.w500),
        ),
      ),
    );
  }

  Widget _emptyNote(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text,
          style: const TextStyle(
              fontSize: 12, color: AppColors.textSecondary)),
    );
  }

  Widget _buildToggleRow({
    required IconData icon,
    required String label,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    required Color activeColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: value
            ? activeColor.withValues(alpha: 0.06)
            : AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: value ? activeColor.withValues(alpha: 0.3) : AppColors.border,
        ),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            color: value ? activeColor : AppColors.textSecondary,
            size: 18,
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: value ? activeColor : AppColors.textPrimary,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(
                    fontSize: 11, color: AppColors.textSecondary),
              ),
            ],
          ),
          const Spacer(),
          Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: activeColor,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(bool isEdit) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          OutlinedButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            style: OutlinedButton.styleFrom(
              padding:
                  const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            ),
            child: const Text('Cancel'),
          ),
          const SizedBox(width: 12),
          FilledButton(
            onPressed: _saving ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              padding:
                  const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
            ),
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : Text(isEdit ? 'Save Changes' : 'Create Node'),
          ),
        ],
      ),
    );
  }
}

