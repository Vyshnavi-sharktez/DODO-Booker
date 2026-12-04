import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../domain/models/vendor_coupon_model.dart';

class VendorCouponFormDialog extends StatefulWidget {
  final VendorCouponModel? existing;

  const VendorCouponFormDialog({super.key, this.existing});

  @override
  State<VendorCouponFormDialog> createState() => _VendorCouponFormDialogState();
}

class _VendorCouponFormDialogState extends State<VendorCouponFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _codeCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _valueCtrl;
  late final TextEditingController _minOrderCtrl;
  late final TextEditingController _maxDiscountCtrl;
  late final TextEditingController _usageLimitCtrl;
  late final TextEditingController _maxOrderWiseLimitCtrl;

  late String _discountType;
  late bool _isActive;
  DateTime? _validFrom;
  DateTime? _validTo;

  // Customer eligibility: 'all_customers' | 'all' | 'selected'
  late String _customerEligibility;
  late List<String> _selectedCustomerIds;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _codeCtrl = TextEditingController(text: e?.code ?? '');
    _descCtrl = TextEditingController(text: e?.description ?? '');
    _discountType = e?.discountType ?? 'percentage';
    _valueCtrl = TextEditingController(
        text: e != null ? e.discountValue.toStringAsFixed(0) : '');
    _minOrderCtrl = TextEditingController(
        text: e?.minOrderAmount?.toStringAsFixed(0) ?? '');
    _maxDiscountCtrl = TextEditingController(
        text: e?.maxDiscountAmount?.toStringAsFixed(0) ?? '');
    _usageLimitCtrl =
        TextEditingController(text: e?.usageLimit?.toString() ?? '');
    _maxOrderWiseLimitCtrl = TextEditingController(
        text: e?.maxOrderWiseLimit?.toString() ?? '');
    _isActive = e?.isActive ?? true;
    _validFrom = e?.validFrom;
    _validTo = e?.validTo;
    _customerEligibility = e?.customerEligibility ?? 'all_customers';
    _selectedCustomerIds = List<String>.from(e?.selectedCustomerIds ?? []);
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _descCtrl.dispose();
    _valueCtrl.dispose();
    _minOrderCtrl.dispose();
    _maxDiscountCtrl.dispose();
    _usageLimitCtrl.dispose();
    _maxOrderWiseLimitCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final initial = isFrom ? (_validFrom ?? DateTime.now()) : (_validTo ?? DateTime.now());
    final first = isFrom ? DateTime.now() : (_validFrom ?? DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
    );
    if (picked == null) return;
    setState(() {
      if (isFrom) {
        _validFrom = picked;
        if (_validTo != null && _validTo!.isBefore(picked)) _validTo = null;
      } else {
        _validTo = picked;
      }
    });
  }

  void _submit() {
    if (_customerEligibility == 'selected' && _selectedCustomerIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one customer')),
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    final mowText = _maxOrderWiseLimitCtrl.text.trim();
    Navigator.of(context).pop({
      'code': _codeCtrl.text.trim().toUpperCase(),
      'description': _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
      'discount_type': _discountType,
      'discount_value': double.parse(_valueCtrl.text.trim()),
      'min_order_amount': _minOrderCtrl.text.trim().isEmpty
          ? null
          : double.parse(_minOrderCtrl.text.trim()),
      'max_discount_amount': _discountType == 'percentage' &&
              _maxDiscountCtrl.text.trim().isNotEmpty
          ? double.parse(_maxDiscountCtrl.text.trim())
          : null,
      'usage_limit': _usageLimitCtrl.text.trim().isEmpty
          ? null
          : int.parse(_usageLimitCtrl.text.trim()),
      'valid_from': _validFrom,
      'valid_to': _validTo,
      'is_active': _isActive,
      'customer_eligibility': _customerEligibility,
      'max_order_wise_limit': (_customerEligibility == 'all' && mowText.isNotEmpty)
          ? int.tryParse(mowText)
          : null,
      'selected_customer_ids':
          _customerEligibility == 'selected' ? _selectedCustomerIds : <String>[],
    });
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isEdit ? 'Edit Coupon' : 'Create Coupon',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 20),

              // Code
              TextFormField(
                controller: _codeCtrl,
                decoration: const InputDecoration(
                  labelText: 'Coupon Code *',
                  hintText: 'e.g. SAVE20',
                  border: OutlineInputBorder(),
                ),
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                  LengthLimitingTextInputFormatter(20),
                ],
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 14),

              // Description
              TextFormField(
                controller: _descCtrl,
                decoration: const InputDecoration(
                  labelText: 'Description (optional)',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 14),

              // Discount type
              DropdownButtonFormField<String>(
                value: _discountType,
                decoration: const InputDecoration(
                  labelText: 'Discount Type *',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(
                      value: 'percentage', child: Text('Percentage (%)')),
                  DropdownMenuItem(
                      value: 'flat', child: Text('Flat Amount (₹)')),
                ],
                onChanged: (v) => setState(() => _discountType = v!),
              ),
              const SizedBox(height: 14),

              // Discount value
              TextFormField(
                controller: _valueCtrl,
                decoration: InputDecoration(
                  labelText: _discountType == 'percentage'
                      ? 'Discount % *'
                      : 'Discount Amount (₹) *',
                  border: const OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return 'Required';
                  final d = double.tryParse(v.trim());
                  if (d == null || d <= 0) return 'Enter a valid value';
                  if (_discountType == 'percentage' && d > 100) {
                    return 'Cannot exceed 100%';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),

              // Max discount (for percentage only)
              if (_discountType == 'percentage') ...[
                TextFormField(
                  controller: _maxDiscountCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Max Discount Amount ₹ (optional)',
                    hintText: 'Cap the discount',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                ),
                const SizedBox(height: 14),
              ],

              // Min order amount
              TextFormField(
                controller: _minOrderCtrl,
                decoration: const InputDecoration(
                  labelText: 'Min Order Amount ₹ (optional)',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              ),
              const SizedBox(height: 14),

              // Usage limit
              TextFormField(
                controller: _usageLimitCtrl,
                decoration: const InputDecoration(
                  labelText: 'Usage Limit (optional)',
                  hintText: 'Leave blank for unlimited',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              ),
              const SizedBox(height: 14),

              // Valid from / to
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickDate(isFrom: true),
                      icon: const Icon(Icons.calendar_today, size: 16),
                      label: Text(_validFrom == null
                          ? 'Valid From'
                          : 'From: ${_validFrom!.day}/${_validFrom!.month}/${_validFrom!.year}'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickDate(isFrom: false),
                      icon: const Icon(Icons.calendar_today, size: 16),
                      label: Text(_validTo == null
                          ? 'Valid To'
                          : 'To: ${_validTo!.day}/${_validTo!.month}/${_validTo!.year}'),
                    ),
                  ),
                ],
              ),
              if (_validFrom != null || _validTo != null)
                TextButton(
                  onPressed: () => setState(() {
                    _validFrom = null;
                    _validTo = null;
                  }),
                  child: const Text('Clear dates'),
                ),
              const SizedBox(height: 14),

              // ── Customer Eligibility ─────────────────────────────────────
              const Divider(),
              const SizedBox(height: 4),
              Text(
                'Customer Eligibility',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                'Choose how coupon eligibility is determined.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),

              RadioListTile<String>(
                value: 'all_customers',
                groupValue: _customerEligibility,
                onChanged: (v) {
                  if (v != null) {
                    setState(() {
                      _customerEligibility = v;
                      _selectedCustomerIds = [];
                    });
                  }
                },
                contentPadding: EdgeInsets.zero,
                dense: true,
                visualDensity: VisualDensity.compact,
                title: const Text('All Customers',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                subtitle: Text(
                  'Coupon is applicable to all customers with no additional restrictions.',
                  style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),

              RadioListTile<String>(
                value: 'all',
                groupValue: _customerEligibility,
                onChanged: (v) {
                  if (v != null) {
                    setState(() {
                      _customerEligibility = v;
                      _selectedCustomerIds = [];
                    });
                  }
                },
                contentPadding: EdgeInsets.zero,
                dense: true,
                visualDensity: VisualDensity.compact,
                title: const Text('Max Order Wise',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                subtitle: Text(
                  'Open to all customers who have placed at least N orders.',
                  style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),

              if (_customerEligibility == 'all') ...[
                const SizedBox(height: 8),
                TextFormField(
                  controller: _maxOrderWiseLimitCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Minimum Orders Required *',
                    hintText: 'e.g. 5',
                    prefixIcon: Icon(Icons.history_rounded),
                    helperText:
                        'Customer must have at least this many non-cancelled orders.',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) {
                    if (_customerEligibility != 'all') return null;
                    if (v == null || v.trim().isEmpty) {
                      return 'Required for Max Order Wise';
                    }
                    final n = int.tryParse(v.trim());
                    if (n == null || n <= 0) return 'Enter a positive number';
                    return null;
                  },
                ),
                const SizedBox(height: 8),
              ],

              RadioListTile<String>(
                value: 'selected',
                groupValue: _customerEligibility,
                onChanged: (v) {
                  if (v != null) setState(() => _customerEligibility = v);
                },
                contentPadding: EdgeInsets.zero,
                dense: true,
                visualDensity: VisualDensity.compact,
                title: const Text('Customer ID Based',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                subtitle: Text(
                  'Only specific customers you select can redeem this coupon.',
                  style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),

              if (_customerEligibility == 'selected') ...[
                const SizedBox(height: 12),
                _VendorCustomerPickerField(
                  selectedIds: _selectedCustomerIds,
                  onChanged: (ids) =>
                      setState(() => _selectedCustomerIds = ids),
                ),
                const SizedBox(height: 8),
              ],

              const SizedBox(height: 8),

              // Active toggle
              SwitchListTile(
                value: _isActive,
                onChanged: (v) => setState(() => _isActive = v),
                title: const Text('Active'),
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 20),

              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _submit,
                    child: Text(isEdit ? 'Save' : 'Create'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

// ── Vendor customer picker ────────────────────────────────────────────────────

class _CustomerEntry {
  final String id;
  final String name;
  final String phone;
  final String? customerNumber;

  const _CustomerEntry({
    required this.id,
    required this.name,
    required this.phone,
    this.customerNumber,
  });
}

class _VendorCustomerPickerField extends StatefulWidget {
  final List<String> selectedIds;
  final void Function(List<String>) onChanged;

  const _VendorCustomerPickerField({
    required this.selectedIds,
    required this.onChanged,
  });

  @override
  State<_VendorCustomerPickerField> createState() =>
      _VendorCustomerPickerFieldState();
}

class _VendorCustomerPickerFieldState
    extends State<_VendorCustomerPickerField> {
  List<_CustomerEntry> _all = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final db = Supabase.instance.client;
      final rows = await db
          .from('bookings')
          .select('customers!inner(id, full_name, phone, customer_number)')
          .not('customers', 'is', null)
          .limit(500);

      final seen = <String>{};
      final entries = <_CustomerEntry>[];
      for (final r in (rows as List<dynamic>)) {
        final c = r['customers'] as Map<String, dynamic>?;
        if (c == null) continue;
        final id = c['id'] as String? ?? '';
        if (id.isEmpty || seen.contains(id)) continue;
        seen.add(id);
        entries.add(_CustomerEntry(
          id: id,
          name: c['full_name'] as String? ?? '',
          phone: c['phone'] as String? ?? '',
          customerNumber: c['customer_number'] as String?,
        ));
      }
      entries.sort((a, b) =>
          (a.customerNumber ?? a.id).compareTo(b.customerNumber ?? b.id));
      if (mounted) {
        setState(() {
          _all = entries;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openPicker() async {
    final result = await showDialog<List<String>>(
      context: context,
      builder: (_) => _VendorCustomerPickerDialog(
        customers: _all,
        selectedIds: widget.selectedIds,
      ),
    );
    if (result != null) widget.onChanged(result);
  }

  @override
  Widget build(BuildContext context) {
    final selected =
        _all.where((c) => widget.selectedIds.contains(c.id)).toList();

    return InkWell(
      onTap: _loading ? null : _openPicker,
      borderRadius: BorderRadius.circular(8),
      child: InputDecorator(
        decoration: const InputDecoration(
          labelText: 'Select Customers *',
          prefixIcon: Icon(Icons.group_outlined),
          suffixIcon: Icon(Icons.arrow_drop_down_rounded),
          border: OutlineInputBorder(),
        ),
        child: _loading
            ? Text(
                'Loading…',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 14),
              )
            : selected.isEmpty
                ? Text(
                    'Tap to select customers',
                    style: TextStyle(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurfaceVariant
                            .withValues(alpha: 0.6),
                        fontSize: 14),
                  )
                : Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: selected
                        .map((c) => InputChip(
                              label: Text(
                                c.customerNumber != null
                                    ? '${c.customerNumber} · ${c.name.isEmpty ? "(no name)" : c.name}'
                                    : (c.name.isEmpty ? '(no name)' : c.name),
                                style: const TextStyle(fontSize: 11),
                                overflow: TextOverflow.ellipsis,
                              ),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              deleteIcon:
                                  const Icon(Icons.close_rounded, size: 14),
                              onDeleted: () => widget.onChanged(
                                widget.selectedIds
                                    .where((s) => s != c.id)
                                    .toList(),
                              ),
                            ))
                        .toList(),
                  ),
      ),
    );
  }
}

// ── Customer picker dialog ────────────────────────────────────────────────────

class _VendorCustomerPickerDialog extends StatefulWidget {
  final List<_CustomerEntry> customers;
  final List<String> selectedIds;

  const _VendorCustomerPickerDialog({
    required this.customers,
    required this.selectedIds,
  });

  @override
  State<_VendorCustomerPickerDialog> createState() =>
      _VendorCustomerPickerDialogState();
}

class _VendorCustomerPickerDialogState
    extends State<_VendorCustomerPickerDialog> {
  late final Set<String> _selected;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _selected = Set<String>.from(widget.selectedIds);
  }

  void _toggle(String id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.toLowerCase();
    final filtered = _search.isEmpty
        ? widget.customers
        : widget.customers
            .where((c) =>
                (c.customerNumber?.toLowerCase().contains(q) ?? false) ||
                c.name.toLowerCase().contains(q) ||
                c.phone.toLowerCase().contains(q))
            .toList();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(12)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.people_rounded, color: Colors.white, size: 18),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Select Customers',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded,
                        color: Colors.white70, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'Search by Customer ID, name or phone…',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                onChanged: (v) => setState(() => _search = v),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        'No customers found.',
                        style: TextStyle(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final c = filtered[i];
                        final checked = _selected.contains(c.id);
                        return CheckboxListTile(
                          value: checked,
                          onChanged: (_) => _toggle(c.id),
                          dense: true,
                          title: Text(
                            c.customerNumber != null
                                ? '${c.customerNumber} · ${c.name.isEmpty ? "(no name)" : c.name}'
                                : (c.name.isEmpty ? '(no name)' : c.name),
                            style: const TextStyle(fontSize: 13),
                          ),
                          subtitle: c.phone.isNotEmpty
                              ? Text(c.phone,
                                  style: const TextStyle(fontSize: 11))
                              : null,
                          controlAffinity: ListTileControlAffinity.leading,
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${_selected.length} selected',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 12),
                  ),
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(_selected.toList()),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
