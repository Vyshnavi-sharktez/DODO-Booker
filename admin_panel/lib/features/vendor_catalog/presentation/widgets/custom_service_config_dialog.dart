import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../catalog_configs/data/catalog_node_configs_repository.dart';
import '../../../catalog_configs/domain/models/catalog_node_config_model.dart';
import '../../../vendor_subscriptions/domain/models/subscription_plan.dart'
    show kBillingCycles;
import '../../../vendor_subscriptions/domain/subscription_feature_registry.dart';

// ── Local models ──────────────────────────────────────────────────────────────

class _AttrOption {
  final String id;
  final String optionName;
  final double priceAdjustment;
  final String discountType;
  final double discountValue;
  const _AttrOption({
    required this.id,
    required this.optionName,
    required this.priceAdjustment,
    required this.discountType,
    required this.discountValue,
  });
  factory _AttrOption.fromMap(Map<String, dynamic> m) => _AttrOption(
        id: m['id'] as String,
        optionName: m['option_name'] as String? ?? '',
        priceAdjustment: (m['price_adjustment'] as num?)?.toDouble() ?? 0.0,
        discountType: m['discount_type'] as String? ?? 'percentage',
        discountValue: (m['discount_value'] as num?)?.toDouble() ?? 0.0,
      );
}

class _Attr {
  final String id;
  final String name;
  final List<_AttrOption> options;
  const _Attr({required this.id, required this.name, required this.options});
  factory _Attr.fromMap(Map<String, dynamic> m) => _Attr(
        id: m['id'] as String,
        name: m['name'] as String? ?? '',
        options: ((m['service_attribute_options'] as List<dynamic>?) ?? [])
            .map((e) => _AttrOption.fromMap(e as Map<String, dynamic>))
            .toList(),
      );
}

class _VendorAddon {
  final String id;
  final String name;
  final String? description;
  final double price;
  final String discountType;
  final double discountValue;
  final bool isActive;
  const _VendorAddon({
    required this.id,
    required this.name,
    this.description,
    required this.price,
    required this.discountType,
    required this.discountValue,
    required this.isActive,
  });
  factory _VendorAddon.fromMap(Map<String, dynamic> m) => _VendorAddon(
        id: m['id'] as String,
        name: m['name'] as String? ?? '',
        description: m['description'] as String?,
        price: (m['price'] as num?)?.toDouble() ?? 0.0,
        discountType: m['discount_type'] as String? ?? 'none',
        discountValue: (m['discount_value'] as num?)?.toDouble() ?? 0.0,
        isActive: m['is_active'] as bool? ?? true,
      );
}

// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
// CustomServiceConfigDialog - 6-tab module configuration for a vendor custom
// service (vendor_service_requests row).
//
// Tabs: Tax · Loyalty · Scheduling · Platform Commission · Surge Fee ·
//       Vendor Subscription
//
// Module configs are stored in catalog_node_configs.custom_service_id.
// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

class CustomServiceConfigDialog extends StatefulWidget {
  final String customServiceId;
  final String serviceName;
  final int initialTab;

  const CustomServiceConfigDialog({
    super.key,
    required this.customServiceId,
    required this.serviceName,
    this.initialTab = 0,
  });

  static Future<void> show(
    BuildContext context, {
    required String customServiceId,
    required String serviceName,
    int initialTab = 0,
  }) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CustomServiceConfigDialog(
        customServiceId: customServiceId,
        serviceName: serviceName,
        initialTab: initialTab,
      ),
    );
  }

  @override
  State<CustomServiceConfigDialog> createState() =>
      _CustomServiceConfigDialogState();
}

class _CustomServiceConfigDialogState extends State<CustomServiceConfigDialog>
    with SingleTickerProviderStateMixin {
  final _repo = CatalogNodeConfigsRepository(Supabase.instance.client);

  late TabController _tabController;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  // Configs keyed by module
  final Map<String, CatalogNodeConfigModel?> _configs = {};

  // -- Tax ----------------------------------------------------------------------
  final _taxValueCtrl = TextEditingController();
  String _taxType = 'percentage';
  final _taxNameCtrl = TextEditingController(text: 'GST');

  // -- Loyalty -------------------------------------------------------------------
  bool _loyaltyEarnEnabled = true;
  String _loyaltyRule = 'global';
  final _loyaltyFixedCtrl = TextEditingController();
  final _loyaltyPercentCtrl = TextEditingController();

  // -- Scheduling ----------------------------------------------------------------
  bool _schedEnabled = true;
  final List<bool> _schedDays = List.filled(7, true);
  final _schedMaxCtrl = TextEditingController(text: '5');
  final _schedSlotsCtrl = TextEditingController();

  // -- Commission ----------------------------------------------------------------
  final _commValueCtrl = TextEditingController();
  String _commType = 'percentage';

  // -- Surge fee -----------------------------------------------------------------
  final _surgeValueCtrl = TextEditingController();
  String _surgeType = 'percentage';
  final _surgeNameCtrl = TextEditingController(text: 'Surge Fee');

  // -- Vendor Subscription -------------------------------------------------------
  bool _vsEnabled = false;
  final _vsNameCtrl = TextEditingController();
  final _vsDescCtrl = TextEditingController();
  String _vsBillingCycle = 'monthly';
  final _vsDurationCtrl = TextEditingController(text: '30');
  final _vsJoiningFeeCtrl = TextEditingController();
  final _vsSubFeeCtrl = TextEditingController();
  bool _vsIsActive = true;
  // Permission state keyed by SubscriptionFeature.key (from registry).
  final Map<String, bool> _vsToggleValues = {};
  final Map<String, TextEditingController> _vsPercentCtrls = {};

  // Global master-switch states (null = still loading)
  bool? _globalTaxEnabled;
  bool? _globalLoyaltyEnabled;
  bool? _globalSurgeEnabled;

  // -- Vendor ID (resolved on first load) ------------------------------------
  String? _vendorId;

  // -- Content ---------------------------------------------------------------
  bool _contentLoading = true;
  bool _contentSaving = false;
  String? _contentError;
  List<Map<String, dynamic>> _includedItems = [];
  List<Map<String, dynamic>> _excludedItems = [];
  List<Map<String, String>> _beforeAfterPairs = [];

  // -- Warranty --------------------------------------------------------------
  bool _warrantyEnabled = false;
  final _warrantyDaysCtrl = TextEditingController();
  final _warrantyCoversCtrl = TextEditingController();
  final _warrantyExclusionsCtrl = TextEditingController();
  bool _warrantySaving = false;
  String? _warrantyError;

  // -- Attributes ------------------------------------------------------------
  bool _attrsLoading = true;
  List<_Attr> _attrs = [];

  // -- Add-ons ---------------------------------------------------------------
  bool _addonsLoading = true;
  List<_VendorAddon> _addons = [];

  // -- Pricing ---------------------------------------------------------------
  final _minOrderCtrl = TextEditingController();
  bool _pricingSaving = false;
  String? _pricingError;

  // -- FAQs ------------------------------------------------------------------
  bool _faqsLoading = true;
  bool _faqsSaving = false;
  String? _faqsError;
  List<Map<String, String>> _faqs = [];

  // -- AMC Plans (direct admin management) -----------------------------------
  bool _amcLoading = true;
  List<Map<String, dynamic>> _amcPlans = [];

  // -- Coupons ---------------------------------------------------------------
  bool _couponsLoading = true;
  List<Map<String, dynamic>> _coupons = [];

  static const _modules = [
    'tax', 'loyalty', 'scheduling', 'commission',
    'surge', 'vendor_subscription',
  ];
  static const _tabLabels = [
    'Tax', 'Loyalty', 'Scheduling', 'Platform Commission',
    'Surge Fee', 'Vendor Subscription',
  ];
  static const _dayLabels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 14,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 13),
    );
    _loadData();
    _loadContentAndVendor();
    _loadMinOrder();
    _loadFaqs();
    _loadAmcPlans();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _taxValueCtrl.dispose();
    _taxNameCtrl.dispose();
    _loyaltyFixedCtrl.dispose();
    _loyaltyPercentCtrl.dispose();
    _schedMaxCtrl.dispose();
    _schedSlotsCtrl.dispose();
    _commValueCtrl.dispose();
    _surgeValueCtrl.dispose();
    _surgeNameCtrl.dispose();
    _vsNameCtrl.dispose();
    _vsDescCtrl.dispose();
    _vsDurationCtrl.dispose();
    _vsJoiningFeeCtrl.dispose();
    _vsSubFeeCtrl.dispose();
    _warrantyDaysCtrl.dispose();
    _warrantyCoversCtrl.dispose();
    _warrantyExclusionsCtrl.dispose();
    _minOrderCtrl.dispose();
    for (final ctrl in _vsPercentCtrls.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  // -- Data loading --------------------------------------------------------------

  Future<void> _loadData() async {
    try {
      final cfgRows =
          await _repo.fetchForCustomService(widget.customServiceId);
      for (final m in _modules) {
        _configs[m] = cfgRows.where((c) => c.module == m).firstOrNull;
      }

      try {
        final taxRow = await Supabase.instance.client
            .from('tax_settings')
            .select('is_enabled')
            .limit(1)
            .maybeSingle();
        _globalTaxEnabled = (taxRow?['is_enabled'] as bool?) ?? true;

        final loyaltyRow = await Supabase.instance.client
            .from('loyalty_settings')
            .select('is_enabled')
            .limit(1)
            .maybeSingle();
        _globalLoyaltyEnabled = (loyaltyRow?['is_enabled'] as bool?) ?? true;

        final surgeRow = await Supabase.instance.client
            .from('surge_fee_settings')
            .select('is_enabled')
            .limit(1)
            .maybeSingle();
        _globalSurgeEnabled = (surgeRow?['is_enabled'] as bool?) ?? false;
      } catch (_) {
        _globalTaxEnabled ??= true;
        _globalLoyaltyEnabled ??= true;
        _globalSurgeEnabled ??= false;
      }

      _populateAll();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _refreshConfigs() async {
    final cfgRows = await _repo.fetchForCustomService(widget.customServiceId);
    for (final m in _modules) {
      _configs[m] = cfgRows.where((c) => c.module == m).firstOrNull;
    }
    _populateAll();
    if (mounted) setState(() {});
  }

  // -- Content & Warranty loading/saving -------------------------------------

  Future<void> _loadContentAndVendor() async {
    try {
      final row = await Supabase.instance.client
          .from('vendor_service_requests')
          .select('vendor_id, included_items, excluded_items, before_after_pairs, '
              'warranty_enabled, warranty_days, warranty_covers, warranty_exclusions')
          .eq('id', widget.customServiceId)
          .single();
      _vendorId = row['vendor_id'] as String?;
      if (!mounted) return;
      setState(() {
        _includedItems = _parseItemList(row['included_items'] as List?);
        _excludedItems = _parseItemList(row['excluded_items'] as List?);
        _beforeAfterPairs = ((row['before_after_pairs'] as List?) ?? [])
            .map((e) => Map<String, String>.from(
                (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
            .toList();
        _warrantyEnabled = (row['warranty_enabled'] as bool?) ?? false;
        _warrantyDaysCtrl.text = row['warranty_days']?.toString() ?? '';
        _warrantyCoversCtrl.text = (row['warranty_covers'] as String?) ?? '';
        _warrantyExclusionsCtrl.text = (row['warranty_exclusions'] as String?) ?? '';
        _contentLoading = false;
      });
      await _loadAttrs();
      await _loadAddons();
      await _loadCoupons();
    } catch (_) {
      if (mounted) setState(() => _contentLoading = false);
    }
  }

  static List<Map<String, dynamic>> _parseItemList(List? raw) =>
      (raw ?? [])
          .map<Map<String, dynamic>>((e) => e is Map
              ? {'name': (e['name'] ?? '').toString(), 'image_url': e['image_url'] as String?}
              : {'name': e.toString(), 'image_url': null})
          .where((m) => (m['name'] as String).isNotEmpty)
          .toList();

  Future<void> _saveContent() async {
    if (_contentSaving) return;
    setState(() { _contentSaving = true; _contentError = null; });
    try {
      await Supabase.instance.client
          .from('vendor_service_requests')
          .update({
            'included_items': _includedItems,
            'excluded_items': _excludedItems,
            'before_after_pairs': _beforeAfterPairs,
          })
          .eq('id', widget.customServiceId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Content saved.')));
        setState(() => _contentSaving = false);
      }
    } catch (e) {
      if (mounted) setState(() { _contentSaving = false; _contentError = e.toString(); });
    }
  }

  Future<void> _saveWarranty() async {
    if (_warrantySaving) return;
    if (_warrantyEnabled) {
      final d = int.tryParse(_warrantyDaysCtrl.text.trim());
      if (d == null || d <= 0) {
        setState(() => _warrantyError = 'Enter a valid duration (days > 0).');
        return;
      }
    }
    setState(() { _warrantySaving = true; _warrantyError = null; });
    try {
      await Supabase.instance.client
          .from('vendor_service_requests')
          .update({
            'warranty_enabled': _warrantyEnabled,
            'warranty_days': _warrantyEnabled ? int.tryParse(_warrantyDaysCtrl.text.trim()) : null,
            'warranty_covers': _warrantyEnabled && _warrantyCoversCtrl.text.trim().isNotEmpty
                ? _warrantyCoversCtrl.text.trim() : null,
            'warranty_exclusions': _warrantyEnabled && _warrantyExclusionsCtrl.text.trim().isNotEmpty
                ? _warrantyExclusionsCtrl.text.trim() : null,
          })
          .eq('id', widget.customServiceId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Warranty saved.')));
        setState(() => _warrantySaving = false);
      }
    } catch (e) {
      if (mounted) setState(() { _warrantySaving = false; _warrantyError = e.toString(); });
    }
  }

  // -- Attributes ------------------------------------------------------------

  Future<void> _loadAttrs() async {
    try {
      const sel = '*, service_attribute_options(id, attribute_id, '
          'option_name, price_adjustment, sort_order, discount_type, discount_value)';
      final data = await Supabase.instance.client
          .from('service_attributes')
          .select(sel)
          .eq('custom_service_id', widget.customServiceId)
          .order('name', ascending: true);
      if (!mounted) return;
      setState(() {
        _attrs = (data as List).map((e) => _Attr.fromMap(e as Map<String, dynamic>)).toList();
        _attrsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _attrsLoading = false);
    }
  }

  Future<void> _createAttr({
    required String name, required double price,
    required String discountType, required double discountValue,
  }) async {
    final attrData = await Supabase.instance.client
        .from('service_attributes')
        .insert({'custom_service_id': widget.customServiceId, 'name': name,
                 'field_type': 'dropdown', 'is_required': false})
        .select().single();
    await Supabase.instance.client.from('service_attribute_options').insert({
      'attribute_id': attrData['id'], 'option_name': name,
      'price_adjustment': price, 'sort_order': 0,
      'discount_type': discountType, 'discount_value': discountValue,
    });
    await _loadAttrs();
  }

  Future<void> _editAttr(_Attr attr, {
    required String name, required double price,
    required String discountType, required double discountValue,
  }) async {
    await Supabase.instance.client.from('service_attributes')
        .update({'name': name}).eq('id', attr.id);
    if (attr.options.isNotEmpty) {
      await Supabase.instance.client.from('service_attribute_options').update({
        'option_name': name, 'price_adjustment': price,
        'discount_type': discountType, 'discount_value': discountValue,
      }).eq('id', attr.options.first.id);
    } else {
      await Supabase.instance.client.from('service_attribute_options').insert({
        'attribute_id': attr.id, 'option_name': name,
        'price_adjustment': price, 'sort_order': 0,
        'discount_type': discountType, 'discount_value': discountValue,
      });
    }
    await _loadAttrs();
  }

  Future<void> _deleteAttr(_Attr attr) async {
    await Supabase.instance.client.from('service_attribute_options').delete().eq('attribute_id', attr.id);
    await Supabase.instance.client.from('service_attributes').delete().eq('id', attr.id);
    await _loadAttrs();
  }

  void _openCreateAttr() => showDialog(
        context: context, barrierDismissible: false,
        builder: (_) => _AttrFormDialog(
          serviceName: widget.serviceName,
          onSave: ({required name, required price, required discountType, required discountValue}) =>
              _createAttr(name: name, price: price, discountType: discountType, discountValue: discountValue),
        ),
      );

  void _openEditAttr(_Attr attr) => showDialog(
        context: context, barrierDismissible: false,
        builder: (_) => _AttrFormDialog(
          existing: attr, serviceName: widget.serviceName,
          onSave: ({required name, required price, required discountType, required discountValue}) =>
              _editAttr(attr, name: name, price: price, discountType: discountType, discountValue: discountValue),
        ),
      );

  Future<void> _confirmDeleteAttr(_Attr attr) async {
    final ok = await showDialog<bool>(context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: const Text('Delete Entry'), content: Text('Delete "${attr.name}"?'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.error),
                onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
          ],
        ));
    if (ok != true || !mounted) return;
    await _deleteAttr(attr);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Entry deleted.')));
  }

  // -- Add-ons ---------------------------------------------------------------

  Future<void> _loadAddons() async {
    try {
      final data = await Supabase.instance.client
          .from('vendor_service_addons').select()
          .eq('custom_service_id', widget.customServiceId)
          .order('sort_order', ascending: true);
      if (!mounted) return;
      setState(() {
        _addons = (data as List).map((e) => _VendorAddon.fromMap(e as Map<String, dynamic>)).toList();
        _addonsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _addonsLoading = false);
    }
  }

  Future<void> _createAddon({
    required String name, String? description,
    required double price, required String discountType, required double discountValue,
  }) async {
    await Supabase.instance.client.from('vendor_service_addons').insert({
      'custom_service_id': widget.customServiceId, 'name': name,
      'description': description, 'price': price,
      'discount_type': discountType, 'discount_value': discountValue,
      'is_active': true, 'sort_order': _addons.length,
    });
    await _loadAddons();
  }

  Future<void> _editAddon(_VendorAddon addon, {
    required String name, String? description,
    required double price, required String discountType, required double discountValue,
  }) async {
    await Supabase.instance.client.from('vendor_service_addons').update({
      'name': name, 'description': description, 'price': price,
      'discount_type': discountType, 'discount_value': discountValue,
    }).eq('id', addon.id);
    await _loadAddons();
  }

  Future<void> _deleteAddon(_VendorAddon addon) async {
    await Supabase.instance.client.from('vendor_service_addons').delete().eq('id', addon.id);
    await _loadAddons();
  }

  void _openCreateAddon() => showDialog(
        context: context, barrierDismissible: false,
        builder: (_) => _AddonFormDialog(
          serviceName: widget.serviceName,
          onSave: ({required name, description, required price, required discountType, required discountValue}) =>
              _createAddon(name: name, description: description, price: price, discountType: discountType, discountValue: discountValue),
        ),
      );

  void _openEditAddon(_VendorAddon addon) => showDialog(
        context: context, barrierDismissible: false,
        builder: (_) => _AddonFormDialog(
          existing: addon, serviceName: widget.serviceName,
          onSave: ({required name, description, required price, required discountType, required discountValue}) =>
              _editAddon(addon, name: name, description: description, price: price, discountType: discountType, discountValue: discountValue),
        ),
      );

  Future<void> _confirmDeleteAddon(_VendorAddon addon) async {
    final ok = await showDialog<bool>(context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: const Text('Delete Add-on'), content: Text('Delete "${addon.name}"?'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.error),
                onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
          ],
        ));
    if (ok != true || !mounted) return;
    await _deleteAddon(addon);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Add-on deleted.')));
  }

  // -- Pricing ---------------------------------------------------------------

  Future<void> _loadMinOrder() async {
    try {
      final row = await Supabase.instance.client
          .from('vendor_service_requests')
          .select('minimum_order_amount')
          .eq('id', widget.customServiceId)
          .single();
      if (!mounted) return;
      final val = row['minimum_order_amount'];
      _minOrderCtrl.text = val != null ? val.toString() : '';
    } catch (_) {}
  }

  Future<void> _saveMinOrder() async {
    if (_pricingSaving) return;
    setState(() { _pricingSaving = true; _pricingError = null; });
    try {
      final amount = double.tryParse(_minOrderCtrl.text.trim());
      await Supabase.instance.client
          .from('vendor_service_requests')
          .update({'minimum_order_amount': amount})
          .eq('id', widget.customServiceId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Minimum order saved.')));
      }
    } catch (e) {
      if (mounted) setState(() => _pricingError = e.toString());
    } finally {
      if (mounted) setState(() => _pricingSaving = false);
    }
  }

  // -- FAQs ------------------------------------------------------------------

  Future<void> _loadFaqs() async {
    try {
      final rows = await Supabase.instance.client
          .from('service_faqs').select('question, answer, sort_order')
          .eq('custom_service_id', widget.customServiceId)
          .order('sort_order', ascending: true);
      if (!mounted) return;
      setState(() {
        _faqs = (rows as List).map((r) {
          final m = r as Map<String, dynamic>;
          return {'question': m['question'] as String? ?? '', 'answer': m['answer'] as String? ?? ''};
        }).toList();
        _faqsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _faqsLoading = false);
    }
  }

  Future<void> _saveFaqs() async {
    if (_faqsSaving) return;
    setState(() { _faqsSaving = true; _faqsError = null; });
    try {
      final db = Supabase.instance.client;
      await db.from('service_faqs').delete().eq('custom_service_id', widget.customServiceId);
      if (_faqs.isNotEmpty) {
        await db.from('service_faqs').insert(_faqs.asMap().entries.map((e) => {
          'custom_service_id': widget.customServiceId,
          'question': e.value['question'],
          'answer': e.value['answer'],
          'sort_order': e.key,
        }).toList());
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('FAQs saved.')));
    } catch (e) {
      if (mounted) setState(() => _faqsError = e.toString());
    } finally {
      if (mounted) setState(() => _faqsSaving = false);
    }
  }

  // -- AMC Plans (direct admin management) -----------------------------------

  Future<void> _loadAmcPlans() async {
    try {
      final links = await Supabase.instance.client
          .from('vcs_amc_plan_links')
          .select('amc_plan_id, amc_plans(id, plan_name, is_active, package_duration, '
              'service_interval, price_per_visit, discount_type, discount_value)')
          .eq('custom_service_id', widget.customServiceId);
      if (!mounted) return;
      setState(() {
        _amcPlans = (links as List).map((l) {
          final m = l as Map<String, dynamic>;
          final plan = m['amc_plans'] as Map<String, dynamic>? ?? {};
          return {
            'link_plan_id': m['amc_plan_id'],
            ...plan,
          };
        }).toList();
        _amcLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _amcLoading = false);
    }
  }

  Future<void> _createAmcPlan(Map<String, dynamic> data) async {
    final db = Supabase.instance.client;
    final plan = await db.from('amc_plans').insert({
      'plan_name': data['plan_name'],
      'package_duration': data['package_duration'],
      'service_interval': data['service_interval'],
      'price_per_visit': data['price_per_visit'],
      'discount_type': data['discount_type'],
      'discount_value': data['discount_value'],
      'is_active': true,
    }).select('id').single();
    await db.from('vcs_amc_plan_links').insert({
      'custom_service_id': widget.customServiceId,
      'amc_plan_id': plan['id'],
    });
    await _loadAmcPlans();
  }

  Future<void> _editAmcPlan(String planId, Map<String, dynamic> data) async {
    await Supabase.instance.client.from('amc_plans').update({
      'plan_name': data['plan_name'],
      'package_duration': data['package_duration'],
      'service_interval': data['service_interval'],
      'price_per_visit': data['price_per_visit'],
      'discount_type': data['discount_type'],
      'discount_value': data['discount_value'],
    }).eq('id', planId);
    await _loadAmcPlans();
  }

  Future<void> _deleteAmcPlan(String planId) async {
    final db = Supabase.instance.client;
    await db.from('vcs_amc_plan_links').delete()
        .eq('custom_service_id', widget.customServiceId).eq('amc_plan_id', planId);
    await db.from('amc_plans').update({'is_active': false}).eq('id', planId);
    await _loadAmcPlans();
  }

  // -- Coupons ---------------------------------------------------------------

  Future<void> _loadCoupons() async {
    if (_vendorId == null) return;
    try {
      final rows = await Supabase.instance.client
          .from('vendor_coupons').select()
          .eq('vendor_id', _vendorId!)
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _coupons = (rows as List).map((r) => Map<String, dynamic>.from(r as Map)).toList();
        _couponsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _couponsLoading = false);
    }
  }

  void _populateAll() {
    _populateTax();
    _populateLoyalty();
    _populateScheduling();
    _populateCommission();
    _populateSurge();
    _populateVendorSubscription();
  }

  void _populateTax() {
    final cfg = _configs['tax'];
    if (cfg != null) {
      _taxNameCtrl.text = cfg.config['tax_name'] as String? ?? 'GST';
      _taxType = cfg.config['tax_type'] as String? ?? 'percentage';
      _taxValueCtrl.text = (cfg.config['tax_value'] as num?)?.toString() ?? '';
    }
  }

  void _populateLoyalty() {
    final cfg = _configs['loyalty'];
    if (cfg != null) {
      _loyaltyEarnEnabled = cfg.config['earn_enabled'] as bool? ?? true;
      _loyaltyRule = cfg.config['earn_rule'] as String? ?? 'global';
      _loyaltyFixedCtrl.text =
          (cfg.config['fixed_points'] as num?)?.toString() ?? '';
      _loyaltyPercentCtrl.text =
          (cfg.config['earn_per_100'] as num?)?.toString() ?? '';
    }
  }

  void _populateScheduling() {
    final cfg = _configs['scheduling'];
    if (cfg != null) {
      _schedEnabled = cfg.config['is_enabled'] as bool? ?? true;
      final days = (cfg.config['working_days'] as List<dynamic>?)
              ?.map((e) => (e as num).toInt())
              .toSet() ??
          {};
      for (int i = 0; i < 7; i++) {
        _schedDays[i] = days.contains(i);
      }
      _schedMaxCtrl.text =
          (cfg.config['max_bookings_per_slot'] as num?)?.toString() ?? '5';
      final slots =
          (cfg.config['slots'] as List<dynamic>?)?.cast<String>() ?? [];
      _schedSlotsCtrl.text = slots.join(', ');
    }
  }

  void _populateCommission() {
    final cfg = _configs['commission'];
    if (cfg != null) {
      _commType = cfg.config['commission_type'] as String? ?? 'percentage';
      _commValueCtrl.text =
          (cfg.config['commission_value'] as num?)?.toString() ?? '';
    }
  }

  void _populateSurge() {
    final cfg = _configs['surge'];
    if (cfg != null) {
      _surgeNameCtrl.text = cfg.config['surge_name'] as String? ?? 'Surge Fee';
      _surgeType = cfg.config['surge_type'] as String? ?? 'percentage';
      _surgeValueCtrl.text =
          (cfg.config['surge_value'] as num?)?.toString() ?? '';
    }
  }

  void _populateVendorSubscription() {
    // Ensure all feature entries exist before the build accesses them.
    for (final feature in kSubscriptionFeatures) {
      if (feature.type == SubscriptionFeatureType.toggle) {
        _vsToggleValues.putIfAbsent(
            feature.key, () => feature.defaultValue as bool);
      } else {
        _vsPercentCtrls.putIfAbsent(
            feature.key, () => TextEditingController());
      }
    }

    final cfg = _configs['vendor_subscription'];
    if (cfg != null) {
      _vsEnabled = cfg.config['is_enabled'] as bool? ?? false;
      _vsNameCtrl.text = cfg.config['name'] as String? ?? '';
      _vsDescCtrl.text = cfg.config['description'] as String? ?? '';
      _vsBillingCycle = cfg.config['billing_cycle'] as String? ?? 'monthly';
      _vsDurationCtrl.text =
          (cfg.config['duration_days'] as num?)?.toString() ?? '30';
      final jf = cfg.config['joining_fee'];
      _vsJoiningFeeCtrl.text =
          jf != null ? (jf as num).toStringAsFixed(2) : '';
      final sf = cfg.config['subscription_fee'];
      _vsSubFeeCtrl.text =
          sf != null ? (sf as num).toStringAsFixed(2) : '';
      _vsIsActive = cfg.config['is_active'] as bool? ?? true;
      final perms =
          (cfg.config['permissions'] as Map?)?.cast<String, dynamic>() ?? {};
      for (final feature in kSubscriptionFeatures) {
        if (feature.type == SubscriptionFeatureType.toggle) {
          _vsToggleValues[feature.key] =
              (perms[feature.key] as bool?) ?? (feature.defaultValue as bool);
        } else {
          final raw = perms[feature.key];
          final numVal = (raw as num?)?.toDouble() ?? 0.0;
          _vsPercentCtrls[feature.key]!.text =
              numVal != 0 ? numVal.toStringAsFixed(0) : '';
        }
      }
    }
  }

  // -- Save / Delete (module configs) -------------------------------------------

  Future<void> _save(String module) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final config = _buildConfig(module);
      final existing = _configs[module];

      final model = CatalogNodeConfigModel(
        id: existing?.id ?? '',
        module: module,
        customServiceId: widget.customServiceId,
        config: config,
        isEnabled: true,
      );

      await _repo.upsertForCustomService(model);
      await _refreshConfigs();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '${_tabLabels[_modules.indexOf(module)]} settings saved.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete(String module) async {
    final existing = _configs[module];
    if (existing == null) return;
    setState(() => _saving = true);
    try {
      await _repo.deleteById(existing.id);
      await _refreshConfigs();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '${_tabLabels[_modules.indexOf(module)]} settings removed - default settings will apply.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Map<String, dynamic> _buildConfig(String module) {
    switch (module) {
      case 'tax':
        return {
          'tax_name': _taxNameCtrl.text.trim().isEmpty
              ? 'GST'
              : _taxNameCtrl.text.trim(),
          'tax_type': _taxType,
          'tax_value': double.tryParse(_taxValueCtrl.text.trim()) ?? 0.0,
        };
      case 'loyalty':
        return {
          'earn_enabled': _loyaltyEarnEnabled,
          'earn_rule': _loyaltyRule,
          'fixed_points': int.tryParse(_loyaltyFixedCtrl.text.trim()),
          'earn_per_100': int.tryParse(_loyaltyPercentCtrl.text.trim()),
        };
      case 'scheduling':
        final days = <int>[];
        for (int i = 0; i < 7; i++) {
          if (_schedDays[i]) days.add(i);
        }
        final rawSlots = _schedSlotsCtrl.text
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        return {
          'is_enabled': _schedEnabled,
          'working_days': days,
          'max_bookings_per_slot':
              int.tryParse(_schedMaxCtrl.text.trim()) ?? 5,
          'slots': rawSlots,
        };
      case 'commission':
        return {
          'commission_type': _commType,
          'commission_value':
              double.tryParse(_commValueCtrl.text.trim()) ?? 0.0,
        };
      case 'surge':
        return {
          'surge_name': _surgeNameCtrl.text.trim().isEmpty
              ? 'Surge Fee'
              : _surgeNameCtrl.text.trim(),
          'surge_type': _surgeType,
          'surge_value': double.tryParse(_surgeValueCtrl.text.trim()) ?? 0.0,
        };
      case 'vendor_subscription':
        final perms = <String, dynamic>{};
        for (final feature in kSubscriptionFeatures) {
          if (feature.type == SubscriptionFeatureType.toggle) {
            perms[feature.key] =
                _vsToggleValues[feature.key] ?? (feature.defaultValue as bool);
          } else {
            final text = (_vsPercentCtrls[feature.key]?.text ?? '').trim();
            if (text.isNotEmpty) {
              perms[feature.key] = double.tryParse(text) ?? 0.0;
            }
          }
        }
        return {
          'is_enabled': _vsEnabled,
          'name': _vsNameCtrl.text.trim(),
          'description': _vsDescCtrl.text.trim().isEmpty
              ? null
              : _vsDescCtrl.text.trim(),
          'billing_cycle': _vsBillingCycle,
          'duration_days': int.tryParse(_vsDurationCtrl.text.trim()) ?? 30,
          'joining_fee': _vsJoiningFeeCtrl.text.trim().isEmpty
              ? null
              : double.tryParse(_vsJoiningFeeCtrl.text.trim()),
          'subscription_fee': _vsSubFeeCtrl.text.trim().isEmpty
              ? null
              : double.tryParse(_vsSubFeeCtrl.text.trim()),
          'is_active': _vsIsActive,
          'permissions': perms,
        };
      default:
        return {};
    }
  }

  // -- Build ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // -- Header ----------------------------------------------------
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              decoration: const BoxDecoration(
                border: Border(
                    bottom: BorderSide(color: AppColors.border, width: 0.8)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.tune_rounded,
                      size: 20, color: AppColors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Module Configuration',
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary),
                        ),
                        Text(
                          widget.serviceName,
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.textSecondary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded,
                        size: 20, color: AppColors.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            if (_loading)
              const Expanded(
                  child: Center(child: CircularProgressIndicator()))
            else ...[
              // -- Tabs --------------------------------------------------
              TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelColor: AppColors.primary,
                unselectedLabelColor: AppColors.textSecondary,
                indicatorColor: AppColors.primary,
                tabs: const [
                  Tab(text: 'Content'),
                  Tab(text: 'Warranty'),
                  Tab(text: 'Attributes / Variants'),
                  Tab(text: 'Add-ons'),
                  Tab(text: 'Tax'),
                  Tab(text: 'Loyalty'),
                  Tab(text: 'Scheduling'),
                  Tab(text: 'Platform Commission'),
                  Tab(text: 'Surge Fee'),
                  Tab(text: 'Vendor Subscription'),
                  Tab(text: 'Pricing'),
                  Tab(text: 'FAQs'),
                  Tab(text: 'AMC Plans'),
                  Tab(text: 'Coupons'),
                ],
              ),

              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(_error!,
                      style: const TextStyle(
                          color: AppColors.error, fontSize: 12)),
                ),

              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildContentTab(),
                    _buildWarrantyTab(),
                    _buildAttributesTab(),
                    _buildAddonsTab(),
                    _buildModuleTab('tax'),
                    _buildModuleTab('loyalty'),
                    _buildModuleTab('scheduling'),
                    _buildModuleTab('commission'),
                    _buildModuleTab('surge'),
                    _buildModuleTab('vendor_subscription'),
                    _buildPricingTab(),
                    _buildFaqsTab(),
                    _buildAmcPlansTab(),
                    _buildCouponsTab(),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  bool _moduleGloballyEnabled(String module) {
    switch (module) {
      case 'tax':
        return _globalTaxEnabled ?? true;
      case 'loyalty':
        return _globalLoyaltyEnabled ?? true;
      case 'surge':
        return _globalSurgeEnabled ?? false;
      default:
        return true;
    }
  }

  Widget _buildModuleTab(String module) {
    final existing = _configs[module];
    final globallyEnabled = _moduleGloballyEnabled(module);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!globallyEnabled) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF8E1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFFCA28)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Color(0xFFF57F17), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${_tabLabels[_modules.indexOf(module)]} is globally disabled',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF5D4037),
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'These settings are saved but won\'t take effect until this module is enabled in Global Settings.',
                          style: TextStyle(
                              fontSize: 11, color: Color(0xFF795548)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          _buildModuleFields(module),

          const SizedBox(height: 20),

          Row(
            children: [
              if (existing != null) ...[
                OutlinedButton.icon(
                  onPressed: _saving ? null : () => _delete(module),
                  icon: const Icon(Icons.delete_outline, size: 15),
                  label: const Text('Remove settings'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.error,
                    side: const BorderSide(color: AppColors.error),
                  ),
                ),
                const Spacer(),
              ] else
                const Spacer(),
              FilledButton(
                onPressed: _saving ? null : () => _save(module),
                child: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Save'),
              ),
            ],
          ),

          if (existing == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'No custom settings - default ${_tabLabels[_modules.indexOf(module)]} settings will apply.',
                style: const TextStyle(
                    fontSize: 11, color: AppColors.textSecondary),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildModuleFields(String module) {
    switch (module) {
      case 'tax':
        return _buildTaxFields();
      case 'loyalty':
        return _buildLoyaltyFields();
      case 'scheduling':
        return _buildSchedulingFields();
      case 'commission':
        return _buildCommissionFields();
      case 'surge':
        return _buildSurgeFields();
      case 'vendor_subscription':
        return _buildVendorSubscriptionFields();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildTaxFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('Tax Name'),
        const SizedBox(height: 4),
        TextField(controller: _taxNameCtrl, decoration: _inputDeco('e.g. GST')),
        const SizedBox(height: 12),
        _label('Tax Type'),
        const SizedBox(height: 4),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'percentage', label: Text('Percentage (%)')),
            ButtonSegment(value: 'fixed', label: Text('Fixed (₹)')),
          ],
          selected: {_taxType},
          onSelectionChanged: (s) => setState(() => _taxType = s.first),
        ),
        const SizedBox(height: 12),
        _label(_taxType == 'percentage' ? 'Tax Rate (%)' : 'Fixed Amount (₹)'),
        const SizedBox(height: 4),
        TextField(
          controller: _taxValueCtrl,
          decoration:
              _inputDeco(_taxType == 'percentage' ? 'e.g. 12' : 'e.g. 50'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
        ),
      ],
    );
  }

  Widget _buildLoyaltyFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title:
              const Text('Loyalty Earn Enabled', style: TextStyle(fontSize: 13)),
          value: _loyaltyEarnEnabled,
          activeColor: AppColors.primary,
          onChanged: (v) => setState(() => _loyaltyEarnEnabled = v),
        ),
        const SizedBox(height: 8),
        _label('Earn Rule'),
        const SizedBox(height: 4),
        DropdownButtonFormField<String>(
          value: _loyaltyRule,
          decoration: _inputDeco(''),
          items: const [
            DropdownMenuItem(value: 'global', child: Text('Global rate')),
            DropdownMenuItem(value: 'fixed', child: Text('Fixed points')),
            DropdownMenuItem(
                value: 'percentage', child: Text('Points per ₹100')),
          ],
          onChanged: (v) => setState(() => _loyaltyRule = v ?? 'global'),
        ),
        if (_loyaltyRule == 'fixed') ...[
          const SizedBox(height: 12),
          _label('Fixed Points'),
          const SizedBox(height: 4),
          TextField(
            controller: _loyaltyFixedCtrl,
            decoration: _inputDeco('e.g. 50'),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
        ] else if (_loyaltyRule == 'percentage') ...[
          const SizedBox(height: 12),
          _label('Points per ₹100 spent'),
          const SizedBox(height: 4),
          TextField(
            controller: _loyaltyPercentCtrl,
            decoration: _inputDeco('e.g. 5'),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
        ],
      ],
    );
  }

  Widget _buildSchedulingFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Scheduling Enabled', style: TextStyle(fontSize: 13)),
          value: _schedEnabled,
          activeColor: AppColors.primary,
          onChanged: (v) => setState(() => _schedEnabled = v),
        ),
        const SizedBox(height: 8),
        _label('Working Days'),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          children: List.generate(7, (i) {
            return FilterChip(
              label:
                  Text(_dayLabels[i], style: const TextStyle(fontSize: 12)),
              selected: _schedDays[i],
              selectedColor: AppColors.primary.withValues(alpha: 0.15),
              checkmarkColor: AppColors.primary,
              onSelected: (v) => setState(() => _schedDays[i] = v),
            );
          }),
        ),
        const SizedBox(height: 12),
        _label('Max Bookings per Slot'),
        const SizedBox(height: 4),
        TextField(
          controller: _schedMaxCtrl,
          decoration: _inputDeco('e.g. 5'),
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        const SizedBox(height: 12),
        _label('Time Slots (comma-separated, e.g. 09:00 AM, 11:00 AM)'),
        const SizedBox(height: 4),
        TextField(
          controller: _schedSlotsCtrl,
          decoration: _inputDeco('09:00 AM, 11:00 AM, 02:00 PM'),
          maxLines: 2,
        ),
      ],
    );
  }

  Widget _buildCommissionFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('Platform Commission Type'),
        const SizedBox(height: 4),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'percentage', label: Text('Percentage (%)')),
            ButtonSegment(value: 'fixed', label: Text('Fixed (₹)')),
          ],
          selected: {_commType},
          onSelectionChanged: (s) => setState(() => _commType = s.first),
        ),
        const SizedBox(height: 12),
        _label(_commType == 'percentage'
            ? 'Platform Commission Rate (%)'
            : 'Fixed Amount (₹)'),
        const SizedBox(height: 4),
        TextField(
          controller: _commValueCtrl,
          decoration:
              _inputDeco(_commType == 'percentage' ? 'e.g. 15' : 'e.g. 100'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
        ),
      ],
    );
  }

  Widget _buildSurgeFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('Charge Name'),
        const SizedBox(height: 4),
        TextField(
          controller: _surgeNameCtrl,
          decoration: _inputDeco('e.g. Surge Fee, Peak Hours'),
        ),
        const SizedBox(height: 12),
        _label('Charge Type'),
        const SizedBox(height: 4),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'percentage', label: Text('Percentage (%)')),
            ButtonSegment(value: 'fixed', label: Text('Fixed (₹)')),
          ],
          selected: {_surgeType},
          onSelectionChanged: (s) => setState(() => _surgeType = s.first),
        ),
        const SizedBox(height: 12),
        _label(_surgeType == 'percentage'
            ? 'Surge Rate (%)'
            : 'Fixed Amount (₹)'),
        const SizedBox(height: 4),
        TextField(
          controller: _surgeValueCtrl,
          decoration:
              _inputDeco(_surgeType == 'percentage' ? 'e.g. 10' : 'e.g. 50'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
        ),
      ],
    );
  }

  Widget _buildVendorSubscriptionFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Enable Vendor Subscription',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          subtitle: const Text(
            'Vendors can purchase a subscription scoped to this service',
            style: TextStyle(fontSize: 11),
          ),
          value: _vsEnabled,
          activeColor: AppColors.primary,
          onChanged: (v) => setState(() => _vsEnabled = v),
        ),
        if (_vsEnabled) ...[
          const SizedBox(height: 14),
          _label('Plan Name'),
          const SizedBox(height: 4),
          TextField(
            controller: _vsNameCtrl,
            decoration: _inputDeco('e.g. AC Service Pro Plan'),
          ),
          const SizedBox(height: 12),
          _label('Description (optional)'),
          const SizedBox(height: 4),
          TextField(
            controller: _vsDescCtrl,
            maxLines: 2,
            decoration: _inputDeco('Brief description for vendors'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label('Billing Cycle'),
                    const SizedBox(height: 4),
                    DropdownButtonFormField<String>(
                      value: _vsBillingCycle,
                      decoration: _inputDeco(''),
                      items: kBillingCycles
                          .map((c) => DropdownMenuItem(
                                value: c,
                                child: Text(
                                    c[0].toUpperCase() + c.substring(1),
                                    style: const TextStyle(fontSize: 13)),
                              ))
                          .toList(),
                      onChanged: (v) => setState(() => _vsBillingCycle = v!),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label('Duration (days)'),
                    const SizedBox(height: 4),
                    TextField(
                      controller: _vsDurationCtrl,
                      keyboardType: TextInputType.number,
                      decoration: _inputDeco('30'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label('Joining Fee (optional)'),
                    const SizedBox(height: 4),
                    TextField(
                      controller: _vsJoiningFeeCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: _inputDeco('0.00'),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label('Subscription Fee (optional)'),
                    const SizedBox(height: 4),
                    TextField(
                      controller: _vsSubFeeCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: _inputDeco('0.00'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text('Permissions',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary)),
          const SizedBox(height: 8),
          for (final feature in kSubscriptionFeatures)
            if (feature.type == SubscriptionFeatureType.toggle)
              _vsPermTile(
                feature.label,
                feature.description,
                _vsToggleValues[feature.key] ??
                    (feature.defaultValue as bool),
                (v) => setState(() => _vsToggleValues[feature.key] = v),
              )
            else ...[
              const SizedBox(height: 10),
              _label('${feature.label} % (optional)'),
              const SizedBox(height: 4),
              TextField(
                controller: _vsPercentCtrls[feature.key]!,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: _inputDeco('Leave empty for default rate'),
              ),
              const SizedBox(height: 14),
            ],
          Row(
            children: [
              Switch(
                value: _vsIsActive,
                onChanged: (v) => setState(() => _vsIsActive = v),
                activeColor: AppColors.success,
              ),
              const SizedBox(width: 6),
              Text(
                _vsIsActive ? 'Active' : 'Inactive',
                style: TextStyle(
                  color: _vsIsActive
                      ? AppColors.success
                      : AppColors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _vsPermTile(
      String title, String subtitle, bool value, ValueChanged<bool> onChanged) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: value ? AppColors.primary.withValues(alpha: 0.04) : null,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: value
              ? AppColors.primary.withValues(alpha: 0.3)
              : AppColors.border,
          width: 0.8,
        ),
      ),
      child: SwitchListTile(
        dense: true,
        title: Text(title,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary)),
        subtitle: Text(subtitle,
            style: const TextStyle(
                fontSize: 11, color: AppColors.textSecondary)),
        value: value,
        onChanged: onChanged,
        activeColor: AppColors.primary,
      ),
    );
  }

  // -- New tab builders -------------------------------------------------------

  Widget _buildContentTab() {
    if (_contentLoading) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AdminSectionHeader(icon: Icons.check_circle_outline_rounded, label: "What's Included", color: AppColors.success),
          const SizedBox(height: 10),
          _EditableItemList(
            items: _includedItems,
            onChanged: (v) => setState(() => _includedItems = v),
            addLabel: 'Add included item',
            vendorId: _vendorId ?? widget.customServiceId,
          ),
          const SizedBox(height: 20),
          const Divider(color: AppColors.border),
          const SizedBox(height: 16),
          _AdminSectionHeader(icon: Icons.cancel_outlined, label: "What's Excluded", color: AppColors.error),
          const SizedBox(height: 10),
          _EditableItemList(
            items: _excludedItems,
            onChanged: (v) => setState(() => _excludedItems = v),
            addLabel: 'Add excluded item',
            vendorId: _vendorId ?? widget.customServiceId,
          ),
          const SizedBox(height: 20),
          const Divider(color: AppColors.border),
          const SizedBox(height: 16),
          _AdminSectionHeader(icon: Icons.compare_rounded, label: 'Before & After', color: AppColors.accent),
          const SizedBox(height: 10),
          _BeforeAfterEditor(
            pairs: _beforeAfterPairs,
            vendorId: _vendorId ?? widget.customServiceId,
            onChanged: (v) => setState(() => _beforeAfterPairs = v),
          ),
          const SizedBox(height: 24),
          if (_contentError != null) ...[
            Text(_contentError!, style: const TextStyle(color: AppColors.error, fontSize: 12)),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _contentSaving ? null : _saveContent,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              child: _contentSaving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Save Content'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWarrantyTab() {
    if (_contentLoading) return const Center(child: CircularProgressIndicator());
    InputDecoration inputDeco(String label) => InputDecoration(
          labelText: label, isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: AppColors.primary, width: 1.4)),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            value: _warrantyEnabled,
            onChanged: (v) => setState(() {
              _warrantyEnabled = v;
              if (!v) { _warrantyDaysCtrl.clear(); _warrantyCoversCtrl.clear(); _warrantyExclusionsCtrl.clear(); }
            }),
            title: const Text('Warranty Coverage', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
            subtitle: const Text('Offer a warranty on this service', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            activeThumbColor: AppColors.success, contentPadding: EdgeInsets.zero,
          ),
          if (_warrantyEnabled) ...[
            const SizedBox(height: 16),
            TextField(controller: _warrantyDaysCtrl, keyboardType: TextInputType.number, decoration: inputDeco('Duration (Days) *')),
            const SizedBox(height: 16),
            TextField(controller: _warrantyCoversCtrl, maxLines: 4,
                decoration: inputDeco('Warranty Covers').copyWith(hintText: 'One item per line…', alignLabelWithHint: true)),
            const SizedBox(height: 16),
            TextField(controller: _warrantyExclusionsCtrl, maxLines: 4,
                decoration: inputDeco('Warranty Does Not Cover').copyWith(hintText: 'One item per line…', alignLabelWithHint: true)),
          ],
          const SizedBox(height: 24),
          if (_warrantyError != null) ...[
            Text(_warrantyError!, style: const TextStyle(color: AppColors.error, fontSize: 12)),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _warrantySaving ? null : _saveWarranty,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              child: _warrantySaving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Save Warranty'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAttributesTab() {
    if (_attrsLoading) return const Center(child: CircularProgressIndicator());
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _openCreateAttr,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Entry'),
              style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.accent, side: const BorderSide(color: AppColors.accent),
                  padding: const EdgeInsets.symmetric(vertical: 10)),
            ),
          ),
        ),
        Expanded(
          child: _attrs.isEmpty
              ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.tune_outlined, size: 40, color: AppColors.textSecondary),
                  SizedBox(height: 12),
                  Text('No entries yet.', style: TextStyle(color: AppColors.textSecondary)),
                ]))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  itemCount: _attrs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _AttributeRow(
                      attr: _attrs[i],
                      onEdit: () => _openEditAttr(_attrs[i]),
                      onDelete: () => _confirmDeleteAttr(_attrs[i])),
                ),
        ),
      ],
    );
  }

  Widget _buildAddonsTab() {
    if (_addonsLoading) return const Center(child: CircularProgressIndicator());
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _openCreateAddon,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Add-on'),
              style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.accent, side: const BorderSide(color: AppColors.accent),
                  padding: const EdgeInsets.symmetric(vertical: 10)),
            ),
          ),
        ),
        Expanded(
          child: _addons.isEmpty
              ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.extension_outlined, size: 40, color: AppColors.textSecondary),
                  SizedBox(height: 12),
                  Text('No add-ons yet.', style: TextStyle(color: AppColors.textSecondary)),
                ]))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  itemCount: _addons.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _AddonRow(
                      addon: _addons[i],
                      onEdit: () => _openEditAddon(_addons[i]),
                      onDelete: () => _confirmDeleteAddon(_addons[i])),
                ),
        ),
      ],
    );
  }

  Widget _buildPricingTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label('Minimum Order Amount (₹)'),
          const SizedBox(height: 4),
          TextField(
            controller: _minOrderCtrl,
            decoration: _inputDeco('Leave blank for no minimum'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          ),
          const SizedBox(height: 6),
          const Text('Customers cannot book if cart total is below this amount.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          if (_pricingError != null) ...[
            const SizedBox(height: 8),
            Text(_pricingError!, style: const TextStyle(fontSize: 12, color: AppColors.error)),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _pricingSaving ? null : _saveMinOrder,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              child: _pricingSaving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Save'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFaqsTab() {
    if (_faqsLoading) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Add questions and answers for this service.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          const SizedBox(height: 16),
          ..._faqs.asMap().entries.map((e) {
            final i = e.key; final faq = e.value;
            return _FaqRow(
              question: faq['question'] ?? '', answer: faq['answer'] ?? '',
              onEdit: (q, a) => setState(() => _faqs[i] = {'question': q, 'answer': a}),
              onDelete: () => setState(() => _faqs.removeAt(i)),
            );
          }),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => setState(() => _faqs.add({'question': '', 'answer': ''})),
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('Add FAQ'),
            style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primary, side: const BorderSide(color: AppColors.primary),
                minimumSize: const Size(0, 40)),
          ),
          if (_faqsError != null) ...[
            const SizedBox(height: 8),
            Text(_faqsError!, style: const TextStyle(fontSize: 12, color: AppColors.error)),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _faqsSaving ? null : _saveFaqs,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              child: _faqsSaving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Save FAQs'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAmcPlansTab() {
    if (_amcLoading) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Manage AMC plans linked to this service.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          const SizedBox(height: 16),
          if (_amcPlans.isEmpty)
            const Text('No AMC plans yet.', style: TextStyle(fontSize: 13, color: AppColors.textSecondary))
          else
            ..._amcPlans.map((p) {
              final planId = p['id'] as String? ?? p['link_plan_id'] as String? ?? '';
              final name = p['plan_name'] as String? ?? '—';
              final duration = p['package_duration'] as String? ?? '';
              final price = p['price_per_visit'];
              final priceStr = price != null ? '₹${(price as num).toInt()}/visit' : '';
              final isActive = p['is_active'] as bool? ?? true;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(8)),
                child: Row(
                  children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      if (duration.isNotEmpty || priceStr.isNotEmpty)
                        Text([duration, priceStr].where((s) => s.isNotEmpty).join(' · '),
                            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                      if (!isActive)
                        const Text('Inactive', style: TextStyle(fontSize: 11, color: AppColors.error)),
                    ])),
                    IconButton(
                      icon: const Icon(Icons.edit_rounded, size: 16), color: AppColors.primary,
                      padding: const EdgeInsets.all(4), constraints: const BoxConstraints(),
                      onPressed: () async {
                        final result = await showDialog<Map<String, dynamic>>(
                          context: context,
                          builder: (_) => _AmcPlanDialog(initialData: p),
                        );
                        if (result != null && mounted) {
                          try { await _editAmcPlan(planId, result); }
                          catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'), backgroundColor: AppColors.error)); }
                        }
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, size: 16), color: AppColors.error,
                      padding: const EdgeInsets.all(4), constraints: const BoxConstraints(),
                      onPressed: () async {
                        final ok = await showDialog<bool>(context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Remove AMC Plan'),
                              content: const Text('Remove this plan from the service?'),
                              actions: [
                                TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
                                FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.error),
                                    onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Remove')),
                              ],
                            ));
                        if (ok == true && mounted) {
                          try { await _deleteAmcPlan(planId); }
                          catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'), backgroundColor: AppColors.error)); }
                        }
                      },
                    ),
                  ],
                ),
              );
            }),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                final result = await showDialog<Map<String, dynamic>>(
                  context: context, builder: (_) => const _AmcPlanDialog(),
                );
                if (result != null && mounted) {
                  try { await _createAmcPlan(result); }
                  catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'), backgroundColor: AppColors.error)); }
                }
              },
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add AMC Plan'),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  side: const BorderSide(color: AppColors.primary),
                  foregroundColor: AppColors.primary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCouponsTab() {
    if (_vendorId == null) {
      return const Center(child: Text('Loading vendor info…', style: TextStyle(color: AppColors.textSecondary)));
    }
    return _AdminCouponsTab(
      vendorId: _vendorId!,
      coupons: _coupons,
      loading: _couponsLoading,
      onRefresh: _loadCoupons,
    );
  }

  // -- Helpers -------------------------------------------------------------------

  Widget _label(String text) => Text(
        text,
        style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary),
      );

  InputDecoration _inputDeco(String hint) => InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border, width: 0.8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border, width: 0.8),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.4),
        ),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Section header
// ─────────────────────────────────────────────────────────────────────────────

class _AdminSectionHeader extends StatelessWidget {
  const _AdminSectionHeader({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
      ]);
}

// ─────────────────────────────────────────────────────────────────────────────
// Editable item list (included / excluded)
// ─────────────────────────────────────────────────────────────────────────────

class _EditableItemList extends StatefulWidget {
  const _EditableItemList({required this.items, required this.onChanged, required this.addLabel, required this.vendorId});
  final List<Map<String, dynamic>> items;
  final ValueChanged<List<Map<String, dynamic>>> onChanged;
  final String addLabel;
  final String vendorId;
  @override
  State<_EditableItemList> createState() => _EditableItemListState();
}

class _EditableItemListState extends State<_EditableItemList> {
  late List<Map<String, dynamic>> _items;
  @override
  void initState() { super.initState(); _items = List.from(widget.items); }
  @override
  void didUpdateWidget(_EditableItemList old) {
    super.didUpdateWidget(old);
    if (old.items != widget.items) _items = List.from(widget.items);
  }
  void _delete(int i) { setState(() => _items.removeAt(i)); widget.onChanged(List.from(_items)); }
  void _openAdd() {
    final ctrl = TextEditingController();
    String? imgUrl;
    showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setDlg) => Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: SizedBox(width: 400, child: Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Add Item', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          TextField(controller: ctrl, autofocus: true, style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(labelText: 'Item name *', isDense: true,
                  border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8))),
          const SizedBox(height: 12),
          _ImageUploadField(label: 'Image (optional)', url: imgUrl ?? '', vendorId: widget.vendorId,
              onChanged: (url) => setDlg(() => imgUrl = url)),
          const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            const SizedBox(width: 4),
            FilledButton(style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () {
                final v = ctrl.text.trim();
                if (v.isEmpty) return;
                setState(() => _items.add({'name': v, 'image_url': (imgUrl?.isEmpty ?? true) ? null : imgUrl}));
                widget.onChanged(List.from(_items));
                Navigator.of(ctx).pop();
              }, child: const Text('Add', style: TextStyle(fontSize: 13))),
          ]),
        ]),
      )),
    )));
  }
  void _openEdit(int i) {
    final item = _items[i];
    final ctrl = TextEditingController(text: item['name'] as String? ?? '');
    String? imgUrl = item['image_url'] as String?;
    showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setDlg) => Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: SizedBox(width: 400, child: Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Edit Item', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          TextField(controller: ctrl, style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(labelText: 'Item name *', isDense: true,
                  border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8))),
          const SizedBox(height: 12),
          _ImageUploadField(label: 'Image (optional)', url: imgUrl ?? '', vendorId: widget.vendorId,
              onChanged: (url) => setDlg(() => imgUrl = url)),
          const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            const SizedBox(width: 4),
            FilledButton(style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () {
                final v = ctrl.text.trim();
                if (v.isEmpty) return;
                setState(() => _items[i] = {'name': v, 'image_url': (imgUrl?.isEmpty ?? true) ? null : imgUrl});
                widget.onChanged(List.from(_items));
                Navigator.of(ctx).pop();
              }, child: const Text('Save', style: TextStyle(fontSize: 13))),
          ]),
        ]),
      )),
    )));
  }
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    if (_items.isEmpty) const Padding(padding: EdgeInsets.only(bottom: 8),
        child: Text('No items yet.', style: TextStyle(fontSize: 12, color: AppColors.textSecondary))),
    if (_items.isNotEmpty)
      ReorderableListView.builder(
        shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false, itemCount: _items.length,
        onReorder: (oi, ni) {
          if (ni > oi) ni--;
          setState(() { final item = _items.removeAt(oi); _items.insert(ni, item); });
          widget.onChanged(List.from(_items));
        },
        proxyDecorator: (child, _, __) => Material(elevation: 4, borderRadius: BorderRadius.circular(6), child: child),
        itemBuilder: (_, i) {
          final item = _items[i]; final name = item['name'] as String? ?? '';
          final imgUrl = item['image_url'] as String?; final hasImage = imgUrl != null && imgUrl.isNotEmpty;
          return Container(key: ValueKey('item_$i'), margin: const EdgeInsets.only(bottom: 4),
            decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
            child: Row(children: [
              ReorderableDragStartListener(index: i,
                  child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Icon(Icons.drag_handle_rounded, size: 16, color: AppColors.textSecondary))),
              if (hasImage) Padding(padding: const EdgeInsets.only(right: 8),
                  child: ClipRRect(borderRadius: BorderRadius.circular(4),
                      child: Image.network(imgUrl, width: 32, height: 32, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox(width: 32, height: 32)))),
              Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(name, style: const TextStyle(fontSize: 13)))),
              IconButton(icon: const Icon(Icons.edit_outlined, size: 14, color: AppColors.textSecondary),
                  onPressed: () => _openEdit(i), padding: const EdgeInsets.all(8), constraints: const BoxConstraints()),
              IconButton(icon: const Icon(Icons.close_rounded, size: 14, color: AppColors.error),
                  onPressed: () => _delete(i), padding: const EdgeInsets.all(8), constraints: const BoxConstraints()),
            ]),
          );
        },
      ),
    TextButton.icon(onPressed: _openAdd, icon: const Icon(Icons.add_rounded, size: 14),
        label: Text(widget.addLabel, style: const TextStyle(fontSize: 12)),
        style: TextButton.styleFrom(foregroundColor: AppColors.accent, padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4))),
  ]);
}

// ─────────────────────────────────────────────────────────────────────────────
// Before & After editor
// ─────────────────────────────────────────────────────────────────────────────

class _BeforeAfterEditor extends StatefulWidget {
  const _BeforeAfterEditor({required this.pairs, required this.vendorId, required this.onChanged});
  final List<Map<String, String>> pairs;
  final String vendorId;
  final ValueChanged<List<Map<String, String>>> onChanged;
  @override
  State<_BeforeAfterEditor> createState() => _BeforeAfterEditorState();
}

class _BeforeAfterEditorState extends State<_BeforeAfterEditor> {
  late List<Map<String, String>> _pairs;
  @override
  void initState() { super.initState(); _pairs = widget.pairs.map((p) => Map<String, String>.from(p)).toList(); }
  @override
  void didUpdateWidget(_BeforeAfterEditor old) {
    super.didUpdateWidget(old);
    if (old.pairs != widget.pairs) _pairs = widget.pairs.map((p) => Map<String, String>.from(p)).toList();
  }
  void _addPair() { setState(() => _pairs.add({'before_url': '', 'after_url': ''})); widget.onChanged(List.from(_pairs)); }
  void _deletePair(int i) { setState(() => _pairs.removeAt(i)); widget.onChanged(List.from(_pairs)); }
  void _setUrl(int i, String key, String url) {
    setState(() => _pairs[i] = Map.from(_pairs[i])..[key] = url);
    widget.onChanged(List.from(_pairs));
  }
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    if (_pairs.isEmpty) const Padding(padding: EdgeInsets.only(bottom: 8),
        child: Text('No pairs yet.', style: TextStyle(fontSize: 12, color: AppColors.textSecondary))),
    ReorderableListView.builder(
      shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), buildDefaultDragHandles: false,
      itemCount: _pairs.length,
      onReorder: (oi, ni) {
        if (ni > oi) ni--;
        setState(() { final p = _pairs.removeAt(oi); _pairs.insert(ni, p); });
        widget.onChanged(List.from(_pairs));
      },
      proxyDecorator: (child, _, __) => Material(elevation: 4, borderRadius: BorderRadius.circular(8), child: child),
      itemBuilder: (_, i) {
        final pair = _pairs[i];
        return Container(key: ValueKey('pair_$i'), margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.border)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded, size: 16, color: AppColors.textSecondary)),
              const SizedBox(width: 6),
              Text('Pair ${i + 1}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
              const Spacer(),
              IconButton(icon: const Icon(Icons.close_rounded, size: 14, color: AppColors.error),
                  onPressed: () => _deletePair(i), padding: const EdgeInsets.all(4), constraints: const BoxConstraints()),
            ]),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: _ImageUploadField(label: 'Before', url: pair['before_url'] ?? '', vendorId: widget.vendorId, onChanged: (url) => _setUrl(i, 'before_url', url))),
              const SizedBox(width: 12),
              Expanded(child: _ImageUploadField(label: 'After', url: pair['after_url'] ?? '', vendorId: widget.vendorId, onChanged: (url) => _setUrl(i, 'after_url', url))),
            ]),
          ]),
        );
      },
    ),
    TextButton.icon(onPressed: _addPair, icon: const Icon(Icons.add_photo_alternate_outlined, size: 14),
        label: const Text('Add Before/After Pair', style: TextStyle(fontSize: 12)),
        style: TextButton.styleFrom(foregroundColor: AppColors.accent, padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4))),
  ]);
}

// ─────────────────────────────────────────────────────────────────────────────
// Image upload field
// ─────────────────────────────────────────────────────────────────────────────

const _kVcsContentBucket = 'vendor-requests';

class _ImageUploadField extends StatefulWidget {
  const _ImageUploadField({required this.label, required this.url, required this.vendorId, required this.onChanged});
  final String label;
  final String url;
  final String vendorId;
  final ValueChanged<String> onChanged;
  @override
  State<_ImageUploadField> createState() => _ImageUploadFieldState();
}

class _ImageUploadFieldState extends State<_ImageUploadField> {
  bool _uploading = false;
  Future<void> _pick() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: false, withData: true);
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes == null) return;
    if (bytes.length > 300 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Image too large. Maximum size is 300 KB.'),
        ));
      }
      return;
    }
    final ext = (file.extension ?? 'jpg').toLowerCase();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final path = '${widget.vendorId}/content/$ts.${file.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')}';
    setState(() => _uploading = true);
    try {
      final mime = const {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif', 'webp': 'image/webp'}[ext] ?? 'image/jpeg';
      await Supabase.instance.client.storage.from(_kVcsContentBucket).uploadBinary(path, bytes, fileOptions: FileOptions(contentType: mime, upsert: true));
      final url = Supabase.instance.client.storage.from(_kVcsContentBucket).getPublicUrl(path);
      if (mounted) { setState(() => _uploading = false); widget.onChanged(url); }
    } catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload failed: $e'), backgroundColor: AppColors.error));
      }
    }
  }
  @override
  Widget build(BuildContext context) {
    final hasImage = widget.url.isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(widget.label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
      const SizedBox(height: 6),
      if (hasImage)
        Stack(children: [
          ClipRRect(borderRadius: BorderRadius.circular(6),
              child: Image.network(widget.url, height: 90, width: double.infinity, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(height: 90, decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(6)),
                      child: const Icon(Icons.broken_image_outlined, color: AppColors.textSecondary)))),
          Positioned(top: 4, right: 4, child: GestureDetector(onTap: () => widget.onChanged(''),
              child: Container(decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)), padding: const EdgeInsets.all(4),
                  child: const Icon(Icons.close_rounded, size: 12, color: Colors.white)))),
          Positioned(bottom: 4, right: 4, child: GestureDetector(onTap: _uploading ? null : _pick,
              child: Container(decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)), padding: const EdgeInsets.all(4),
                  child: const Icon(Icons.edit_rounded, size: 12, color: Colors.white)))),
        ])
      else
        GestureDetector(onTap: _uploading ? null : _pick,
          child: Container(height: 90, width: double.infinity,
            decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
            child: _uploading
                ? const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent)))
                : const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(Icons.upload_rounded, size: 20, color: AppColors.textSecondary),
                    SizedBox(height: 4),
                    Text('Upload', style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                  ])),
        ),
    ]);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Attribute row
// ─────────────────────────────────────────────────────────────────────────────

class _AttributeRow extends StatelessWidget {
  const _AttributeRow({required this.attr, required this.onEdit, required this.onDelete});
  final _Attr attr;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  @override
  Widget build(BuildContext context) {
    final price = attr.options.isNotEmpty ? attr.options.first.priceAdjustment : 0.0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.border)),
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(attr.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppColors.textPrimary)),
          if (price > 0) Text('₹${price.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
        ])),
        IconButton(icon: const Icon(Icons.edit_outlined, size: 15), color: AppColors.textSecondary, onPressed: onEdit, padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 28, minHeight: 28)),
        IconButton(icon: const Icon(Icons.delete_outline, size: 15), color: AppColors.error, onPressed: onDelete, padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 28, minHeight: 28)),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Add-on row
// ─────────────────────────────────────────────────────────────────────────────

class _AddonRow extends StatelessWidget {
  const _AddonRow({required this.addon, required this.onEdit, required this.onDelete});
  final _VendorAddon addon;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.border)),
    child: Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(addon.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppColors.textPrimary)),
        Row(children: [
          Text('₹${addon.price.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          if (addon.discountType != 'none' && addon.discountValue > 0) ...[
            const SizedBox(width: 6),
            Text(addon.discountType == 'percentage' ? '${addon.discountValue.toStringAsFixed(0)}% off' : '₹${addon.discountValue.toStringAsFixed(0)} off',
                style: const TextStyle(fontSize: 11, color: AppColors.success)),
          ],
        ]),
      ])),
      IconButton(icon: const Icon(Icons.edit_outlined, size: 15), color: AppColors.textSecondary, onPressed: onEdit, padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 28, minHeight: 28)),
      IconButton(icon: const Icon(Icons.delete_outline, size: 15), color: AppColors.error, onPressed: onDelete, padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 28, minHeight: 28)),
    ]),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Attribute form dialog
// ─────────────────────────────────────────────────────────────────────────────

class _AttrFormDialog extends StatefulWidget {
  const _AttrFormDialog({this.existing, required this.serviceName, required this.onSave});
  final _Attr? existing;
  final String serviceName;
  final Future<void> Function({required String name, required double price, required String discountType, required double discountValue}) onSave;
  @override
  State<_AttrFormDialog> createState() => _AttrFormDialogState();
}

class _AttrFormDialogState extends State<_AttrFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name, _price, _discountValue;
  String _discountType = 'percentage';
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    final firstOpt = e?.options.isNotEmpty == true ? e!.options.first : null;
    _price = TextEditingController(text: (firstOpt?.priceAdjustment ?? 0) == 0 ? '' : firstOpt!.priceAdjustment.toStringAsFixed(0));
    _discountType = firstOpt?.discountType ?? 'percentage';
    _discountValue = TextEditingController(text: (firstOpt?.discountValue ?? 0) > 0 ? firstOpt!.discountValue.toStringAsFixed(0) : '');
  }
  @override
  void dispose() { _name.dispose(); _price.dispose(); _discountValue.dispose(); super.dispose(); }
  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(name: _name.text.trim(), price: double.tryParse(_price.text.trim()) ?? 0.0,
          discountType: _discountType, discountValue: double.tryParse(_discountValue.text.trim()) ?? 0.0);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
  InputDecoration _deco(String hint) => InputDecoration(hintText: hint, isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.primary, width: 1.4)));
  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
          decoration: BoxDecoration(color: AppColors.primary, borderRadius: const BorderRadius.vertical(top: Radius.circular(16))),
          child: Row(children: [
            Icon(isEdit ? Icons.edit_rounded : Icons.add_circle_outline_rounded, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(isEdit ? 'Edit Entry' : 'Add Entry', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
            IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded, color: Colors.white70), visualDensity: VisualDensity.compact),
          ]),
        ),
        Flexible(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Form(key: _formKey, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextFormField(controller: _name, decoration: _deco('e.g. 2 ACs').copyWith(labelText: 'Name *'),
              textCapitalization: TextCapitalization.words, validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null),
          const SizedBox(height: 16),
          TextFormField(controller: _price, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
              decoration: _deco('e.g. 2000').copyWith(labelText: 'Price (₹) *', prefixText: '₹ '),
              validator: (v) { if (v == null || v.trim().isEmpty) return 'Required'; if (double.tryParse(v.trim()) == null) return 'Invalid'; return null; }),
          const SizedBox(height: 16),
          const Text('DISCOUNT (OPTIONAL)', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textSecondary, letterSpacing: 0.8)),
          const SizedBox(height: 10),
          Row(children: [
            SizedBox(height: 44, child: ToggleButtons(
              isSelected: [_discountType == 'percentage', _discountType == 'flat'],
              onPressed: (i) => setState(() => _discountType = i == 0 ? 'percentage' : 'flat'),
              borderRadius: BorderRadius.circular(8), selectedColor: Colors.white, fillColor: AppColors.primary,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 44, maxHeight: 44),
              children: const [Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('%')), Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('₹'))],
            )),
            const SizedBox(width: 12),
            Expanded(child: SizedBox(height: 44, child: TextFormField(controller: _discountValue,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
                decoration: _deco(_discountType == 'percentage' ? 'Discount %' : 'Discount ₹').copyWith(
                    prefixText: _discountType == 'percentage' ? null : '₹ ',
                    suffixText: _discountType == 'percentage' ? '%' : null)))),
          ]),
        ])))),
        Container(padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            OutlinedButton(onPressed: _saving ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
            const SizedBox(width: 10),
            FilledButton(onPressed: _saving ? null : _submit, style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
              child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : Text(isEdit ? 'Save Changes' : 'Add Entry')),
          ])),
      ])),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Add-on form dialog
// ─────────────────────────────────────────────────────────────────────────────

class _AddonFormDialog extends StatefulWidget {
  const _AddonFormDialog({this.existing, required this.serviceName, required this.onSave});
  final _VendorAddon? existing;
  final String serviceName;
  final Future<void> Function({required String name, String? description, required double price, required String discountType, required double discountValue}) onSave;
  @override
  State<_AddonFormDialog> createState() => _AddonFormDialogState();
}

class _AddonFormDialogState extends State<_AddonFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name, _description, _price, _discountValue;
  String _discountType = 'none';
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _description = TextEditingController(text: e?.description ?? '');
    _price = TextEditingController(text: e != null && e.price > 0 ? e.price.toStringAsFixed(0) : '');
    _discountType = e?.discountType ?? 'none';
    _discountValue = TextEditingController(text: e != null && e.discountValue > 0 ? e.discountValue.toStringAsFixed(0) : '');
  }
  @override
  void dispose() { _name.dispose(); _description.dispose(); _price.dispose(); _discountValue.dispose(); super.dispose(); }
  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(name: _name.text.trim(),
          description: _description.text.trim().isEmpty ? null : _description.text.trim(),
          price: double.tryParse(_price.text.trim()) ?? 0.0,
          discountType: _discountType, discountValue: double.tryParse(_discountValue.text.trim()) ?? 0.0);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
  InputDecoration _deco(String hint) => InputDecoration(hintText: hint, isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.primary, width: 1.4)));
  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
          decoration: BoxDecoration(color: AppColors.primary, borderRadius: const BorderRadius.vertical(top: Radius.circular(16))),
          child: Row(children: [
            Icon(isEdit ? Icons.edit_rounded : Icons.add_circle_outline_rounded, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(isEdit ? 'Edit Add-on' : 'Add Add-on', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700))),
            IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded, color: Colors.white70), visualDensity: VisualDensity.compact),
          ]),
        ),
        Flexible(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Form(key: _formKey, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextFormField(controller: _name, decoration: _deco('e.g. Deep Clean').copyWith(labelText: 'Name *'),
              textCapitalization: TextCapitalization.words, validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null),
          const SizedBox(height: 14),
          TextFormField(controller: _description, maxLines: 2, decoration: _deco('Optional description').copyWith(labelText: 'Description', alignLabelWithHint: true)),
          const SizedBox(height: 14),
          TextFormField(controller: _price, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
              decoration: _deco('e.g. 500').copyWith(labelText: 'Price (₹) *', prefixText: '₹ '),
              validator: (v) { if (v == null || v.trim().isEmpty) return 'Required'; if (double.tryParse(v.trim()) == null) return 'Invalid'; return null; }),
          const SizedBox(height: 20),
          const Text('DISCOUNT (OPTIONAL)', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textSecondary, letterSpacing: 0.8)),
          const SizedBox(height: 10),
          Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(height: 44, child: ToggleButtons(
              isSelected: [_discountType == 'none', _discountType == 'percentage', _discountType == 'fixed'],
              onPressed: (i) => setState(() => _discountType = i == 0 ? 'none' : i == 1 ? 'percentage' : 'fixed'),
              borderRadius: BorderRadius.circular(8), selectedColor: Colors.white, fillColor: AppColors.primary,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 44, maxHeight: 44),
              children: const [Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('None')),
                Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('%')),
                Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('₹'))],
            )),
            if (_discountType != 'none') SizedBox(width: 160, height: 44, child: TextFormField(controller: _discountValue,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
                decoration: _deco(_discountType == 'percentage' ? 'Discount %' : 'Discount ₹').copyWith(
                    prefixText: _discountType == 'percentage' ? null : '₹ ',
                    suffixText: _discountType == 'percentage' ? '%' : null))),
          ]),
        ])))),
        Container(padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            OutlinedButton(onPressed: _saving ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
            const SizedBox(width: 10),
            FilledButton(onPressed: _saving ? null : _submit, style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
              child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : Text(isEdit ? 'Save Changes' : 'Add Add-on')),
          ])),
      ])),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// FAQ row
// ─────────────────────────────────────────────────────────────────────────────

class _FaqRow extends StatefulWidget {
  const _FaqRow({required this.question, required this.answer, required this.onEdit, required this.onDelete});
  final String question, answer;
  final void Function(String q, String a) onEdit;
  final VoidCallback onDelete;
  @override
  State<_FaqRow> createState() => _FaqRowState();
}

class _FaqRowState extends State<_FaqRow> {
  late final TextEditingController _qCtrl, _aCtrl;
  @override
  void initState() { super.initState(); _qCtrl = TextEditingController(text: widget.question); _aCtrl = TextEditingController(text: widget.answer); }
  @override
  void dispose() { _qCtrl.dispose(); _aCtrl.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: AppColors.border));
    final deco = InputDecoration(isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), border: border, enabledBorder: border);
    return Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('Question', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary))),
          GestureDetector(onTap: widget.onDelete, child: const Icon(Icons.delete_outline_rounded, size: 16, color: AppColors.error)),
        ]),
        const SizedBox(height: 4),
        TextField(controller: _qCtrl, onChanged: (v) => widget.onEdit(v, _aCtrl.text),
            decoration: deco.copyWith(hintText: 'e.g. How long does it take?'), maxLines: 2, minLines: 1),
        const SizedBox(height: 8),
        const Text('Answer', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
        const SizedBox(height: 4),
        TextField(controller: _aCtrl, onChanged: (v) => widget.onEdit(_qCtrl.text, v),
            decoration: deco.copyWith(hintText: 'Your answer…'), maxLines: 4, minLines: 2),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AMC Plan dialog (admin creates / edits directly)
// ─────────────────────────────────────────────────────────────────────────────

class _AmcPlanDialog extends StatefulWidget {
  const _AmcPlanDialog({this.initialData});
  final Map<String, dynamic>? initialData;
  @override
  State<_AmcPlanDialog> createState() => _AmcPlanDialogState();
}

class _AmcPlanDialogState extends State<_AmcPlanDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _discountValueCtrl = TextEditingController();
  String _packageDuration = 'yearly';
  String _serviceInterval = 'monthly';
  String _discountType = 'none';

  static const _packageDurations = {'monthly': 'Monthly (1 month)', 'quarterly': 'Quarterly (3 months)', 'half_yearly': 'Half-Yearly (6 months)', 'yearly': 'Yearly (12 months)'};
  static const _serviceIntervals = {'weekly': 'Weekly', 'bi_weekly': 'Bi-Weekly', 'monthly': 'Monthly'};

  @override
  void initState() {
    super.initState();
    final d = widget.initialData;
    if (d != null) {
      _nameCtrl.text = d['plan_name'] as String? ?? '';
      if (d['price_per_visit'] != null) _priceCtrl.text = (d['price_per_visit'] as num).toStringAsFixed(0);
      _packageDuration = d['package_duration'] as String? ?? 'yearly';
      _serviceInterval = d['service_interval'] as String? ?? 'monthly';
      final dt = d['discount_type'] as String? ?? 'none';
      final dv = (d['discount_value'] as num?)?.toDouble() ?? 0.0;
      if (dv > 0 && (dt == 'percentage' || dt == 'fixed')) { _discountType = dt; _discountValueCtrl.text = dv.toStringAsFixed(0); }
    }
  }
  @override
  void dispose() { _nameCtrl.dispose(); _priceCtrl.dispose(); _discountValueCtrl.dispose(); super.dispose(); }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop({
      'plan_name': _nameCtrl.text.trim(),
      'package_duration': _packageDuration,
      'service_interval': _serviceInterval,
      'price_per_visit': double.parse(_priceCtrl.text.trim()),
      'discount_type': _discountType == 'none' ? 'percentage' : _discountType,
      'discount_value': _discountType == 'none' ? 0.0 : (double.tryParse(_discountValueCtrl.text.trim()) ?? 0.0),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400, maxHeight: 560), child: Padding(padding: const EdgeInsets.all(24),
        child: Form(key: _formKey, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(widget.initialData != null ? 'Edit AMC Plan' : 'New AMC Plan', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            IconButton(icon: const Icon(Icons.close_rounded, size: 20), onPressed: () => Navigator.of(context).pop(), padding: EdgeInsets.zero, constraints: const BoxConstraints()),
          ]),
          const SizedBox(height: 20),
          const Text('Plan Name', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          TextFormField(controller: _nameCtrl, decoration: const InputDecoration(hintText: 'e.g. Annual Chair Cleaning'), validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null),
          const SizedBox(height: 16),
          const Text('Package Duration', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(value: _packageDuration,
              items: _packageDurations.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, style: const TextStyle(fontSize: 13)))).toList(),
              onChanged: (v) => setState(() => _packageDuration = v!), decoration: const InputDecoration()),
          const SizedBox(height: 16),
          const Text('Service Interval', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(value: _serviceInterval,
              items: _serviceIntervals.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, style: const TextStyle(fontSize: 13)))).toList(),
              onChanged: (v) => setState(() => _serviceInterval = v!), decoration: const InputDecoration()),
          const SizedBox(height: 16),
          const Text('Price Per Visit (₹)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          TextFormField(controller: _priceCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(hintText: '0.00'),
              validator: (v) { if (v == null || v.trim().isEmpty) return 'Required'; if (double.tryParse(v.trim()) == null) return 'Invalid'; return null; }),
          const SizedBox(height: 16),
          const Text('Discount (Optional)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(flex: 2, child: DropdownButtonFormField<String>(value: _discountType,
                items: const [DropdownMenuItem(value: 'none', child: Text('None', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'percentage', child: Text('Percentage %', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'fixed', child: Text('Fixed ₹', style: TextStyle(fontSize: 13)))],
                onChanged: (v) => setState(() => _discountType = v!), decoration: const InputDecoration())),
            if (_discountType != 'none') ...[
              const SizedBox(width: 10),
              Expanded(child: TextFormField(controller: _discountValueCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(hintText: '0'),
                  validator: (v) { if (_discountType == 'none') return null; if (v == null || v.trim().isEmpty) return 'Required'; if (double.tryParse(v.trim()) == null) return 'Invalid'; return null; })),
            ],
          ]),
          const SizedBox(height: 24),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: _submit,
              style: FilledButton.styleFrom(backgroundColor: AppColors.primary, minimumSize: const Size(0, 44)),
              child: Text(widget.initialData != null ? 'Save Changes' : 'Create Plan'))),
        ]))),
      )),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Admin coupons tab
// ─────────────────────────────────────────────────────────────────────────────

class _AdminCouponsTab extends StatelessWidget {
  const _AdminCouponsTab({required this.vendorId, required this.coupons, required this.loading, required this.onRefresh});
  final String vendorId;
  final List<Map<String, dynamic>> coupons;
  final bool loading;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (coupons.isEmpty) {
      return const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.discount_outlined, size: 48, color: AppColors.textSecondary),
        SizedBox(height: 10),
        Text('No coupons for this vendor.', style: TextStyle(color: AppColors.textSecondary)),
      ]));
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      itemCount: coupons.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final c = coupons[i];
        final code = c['code'] as String? ?? '';
        final discType = c['discount_type'] as String? ?? 'percentage';
        final discVal = (c['discount_value'] as num?)?.toDouble() ?? 0.0;
        final isActive = c['is_active'] as bool? ?? false;
        final discLabel = discType == 'percentage' ? '${discVal.toStringAsFixed(0)}% off' : '₹${discVal.toStringAsFixed(0)} off';
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.border)),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text(code, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 1)),
                const SizedBox(width: 8),
                Container(padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(color: (isActive ? AppColors.success : AppColors.textSecondary).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(4)),
                  child: Text(isActive ? 'Active' : 'Inactive', style: TextStyle(fontSize: 9.5, color: isActive ? AppColors.success : AppColors.textSecondary, fontWeight: FontWeight.w600))),
              ]),
              Text(discLabel, style: const TextStyle(fontSize: 12, color: AppColors.accent, fontWeight: FontWeight.w600)),
            ])),
          ]),
        );
      },
    );
  }
}
