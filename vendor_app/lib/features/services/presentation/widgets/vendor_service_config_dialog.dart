import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../coupons/domain/models/vendor_coupon_model.dart';
import '../../../coupons/presentation/providers/vendor_coupons_providers.dart';
import '../../../coupons/presentation/widgets/vendor_coupon_form_dialog.dart';

// â”€â”€ Local attribute models â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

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
// VendorServiceConfigDialog
// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

class VendorServiceConfigDialog extends StatefulWidget {
  final String serviceId;
  final String serviceName;
  final int initialTab;

  const VendorServiceConfigDialog({
    super.key,
    required this.serviceId,
    required this.serviceName,
    this.initialTab = 0,
  });

  @override
  State<VendorServiceConfigDialog> createState() =>
      _VendorServiceConfigDialogState();
}

class _VendorServiceConfigDialogState extends State<VendorServiceConfigDialog>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _db = Supabase.instance.client;

  // Pending edit proposal IDs per section ('content', 'warranty', 'attrs', 'addons')
  final Map<String, String?> _pendingEditIds = {};
  String? get _pendingEditId =>
      _pendingEditIds['content'] ??
      _pendingEditIds['warranty'] ??
      _pendingEditIds['attrs'] ??
      _pendingEditIds['addons'];

  // Content state
  bool _contentLoading = true;
  bool _contentSaving = false;
  String? _contentError;
  List<Map<String, dynamic>> _includedItems = [];
  List<Map<String, dynamic>> _excludedItems = [];
  List<Map<String, String>> _beforeAfterPairs = [];

  // Warranty state
  bool _warrantyEnabled = false;
  final _warrantyDaysCtrl = TextEditingController();
  final _warrantyCoversCtrl = TextEditingController();
  final _warrantyExclusionsCtrl = TextEditingController();
  bool _warrantySaving = false;
  String? _warrantyError;

  // Attributes state
  bool _attrsLoading = true;
  List<_Attr> _attrs = [];
  Map<String, double> _pendingAttrPrices = {};
  bool _attrPriceSubmitting = false;

  // â”€â”€ Catalog module configs â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  bool _configsLoading = true;
  bool _configsSaving = false;
  String? _configsError;
  // existing config row ids per module (null = no override saved)
  final Map<String, String?> _configIds = {};

  // Loyalty
  bool _loyaltyEarnEnabled = true;
  String _loyaltyRule = 'global';
  final _loyaltyFixedCtrl = TextEditingController();
  final _loyaltyPercentCtrl = TextEditingController();

  // Scheduling
  bool _schedEnabled = true;
  final List<bool> _schedDays = List.filled(7, false);
  final _schedMaxCtrl = TextEditingController(text: '5');
  final _schedIntervalHours = TextEditingController(text: '0');
  final _schedIntervalMinutes = TextEditingController(text: '30');
  String? _schedStartTime;
  String? _schedEndTime;

  // Surge
  String _surgeType = 'percentage';
  final _surgeNameCtrl = TextEditingController(text: 'Surge Fee');
  final _surgeValueCtrl = TextEditingController();

  // Live (approved) snapshots â€“ used to detect which tabs have pending diffs.
  // Populated only when a pending proposal exists.
  List<Map<String, dynamic>>? _liveIncluded;
  List<Map<String, dynamic>>? _liveExcluded;
  List<Map<String, String>>? _liveBeforeAfter;
  bool? _liveWarrantyEnabled;
  int? _liveWarrantyDays;
  String? _liveWarrantyCovers;
  String? _liveWarrantyExclusions;
  List<_Attr>? _liveAttrs;

  String? _vendorId;
  final Map<String, String?> _pendingConfigIds = {};
  final Map<String, Map<String, dynamic>> _pendingConfigData = {};

  bool _addonsLoading = true;
  List<_VendorAddon> _addons = [];
  List<_VendorAddon>? _liveAddons;

  // Pricing (minimum order amount)
  final _minOrderCtrl = TextEditingController();
  bool _pricingSaving = false;
  String? _pricingError;

  // FAQs
  bool _faqsLoading = true;
  bool _faqsSaving = false;
  String? _faqsError;
  List<Map<String, String>> _faqs = [];

  // AMC Plans (vendor-proposed)
  bool _amcLoading = true;
  bool _amcError = false;
  List<Map<String, dynamic>> _amcProposals = [];
  RealtimeChannel? _amcChannel;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 11, vsync: this, initialIndex: widget.initialTab.clamp(0, 10));
    _loadContent(); // chains to _loadAttrs() and _loadAddons()
    _loadCatalogConfigs();
    _loadPendingConfigs();
    _loadMinOrder();
    _loadFaqs();
    _loadAmcPlans();
    _amcChannel = _db
        .channel('amc-plans-${widget.serviceId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_service_requests',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'parent_request_id',
            value: widget.serviceId,
          ),
          callback: (_) => _loadAmcPlans(),
        )
        .subscribe();
    _schedIntervalHours.addListener(() => setState(() {}));
    _schedIntervalMinutes.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    if (_amcChannel != null) _db.removeChannel(_amcChannel!);
    _tabController.dispose();
    _warrantyDaysCtrl.dispose();
    _warrantyCoversCtrl.dispose();
    _warrantyExclusionsCtrl.dispose();
    _loyaltyFixedCtrl.dispose();
    _loyaltyPercentCtrl.dispose();
    _schedMaxCtrl.dispose();
    _schedIntervalHours.dispose();
    _schedIntervalMinutes.dispose();
    _surgeNameCtrl.dispose();
    _surgeValueCtrl.dispose();
    _minOrderCtrl.dispose();
    super.dispose();
  }

  // â”€â”€ Content â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  Future<void> _loadContent() async {
    try {
      // Fetch the live parent row first.
      final liveRow = await _db
          .from('vendor_service_requests')
          .select('vendor_id, included_items, excluded_items, before_after_pairs, '
              'warranty_enabled, warranty_days, warranty_covers, warranty_exclusions')
          .eq('id', widget.serviceId)
          .single();

      _vendorId = liveRow['vendor_id'] as String?;

      // Check for existing pending edit_service proposals for this service.
      final proposalRows = await _db
          .from('vendor_service_requests')
          .select('id, request_data, included_items, excluded_items, before_after_pairs, '
              'warranty_enabled, warranty_days, warranty_covers, warranty_exclusions')
          .eq('parent_request_id', widget.serviceId)
          .eq('request_type', 'edit_service')
          .eq('status', 'pending')
          .order('created_at', ascending: false);

      _pendingEditIds.clear();
      Map<String, dynamic>? contentProposalRow;
      Map<String, dynamic>? warrantyProposalRow;

      for (final raw in proposalRows as List) {
        final r = Map<String, dynamic>.from(raw as Map);
        final id = r['id'] as String;
        final data = r['request_data'] as Map?;
        final sec = data?['edit_section'] as String?;
        if (sec != null) {
          _pendingEditIds.putIfAbsent(sec, () => id);
          if (sec == 'content' && contentProposalRow == null) {
            contentProposalRow = r;
          } else if (sec == 'warranty' && warrantyProposalRow == null) {
            warrantyProposalRow = r;
          }
        } else {
          // Legacy proposal without edit_section: fallback for any section not yet set
          for (final s in const ['content', 'warranty', 'attrs', 'addons']) {
            _pendingEditIds.putIfAbsent(s, () => id);
          }
          contentProposalRow ??= r;
          warrantyProposalRow ??= r;
        }
      }

      if (contentProposalRow != null) {
        _liveIncluded = _parseItemList(liveRow['included_items'] as List?);
        _liveExcluded = _parseItemList(liveRow['excluded_items'] as List?);
        _liveBeforeAfter = ((liveRow['before_after_pairs'] as List?) ?? [])
            .map((e) => Map<String, String>.from(
                (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
            .toList();
      }
      if (warrantyProposalRow != null) {
        _liveWarrantyEnabled =
            (liveRow['warranty_enabled'] as bool?) ?? false;
        _liveWarrantyDays = liveRow['warranty_days'] as int?;
        _liveWarrantyCovers = liveRow['warranty_covers'] as String?;
        _liveWarrantyExclusions = liveRow['warranty_exclusions'] as String?;
      }

      final contentSource = contentProposalRow ?? liveRow;
      final warrantySource = warrantyProposalRow ?? liveRow;

      if (!mounted) return;
      setState(() {
        _includedItems = _parseItemList(contentSource['included_items'] as List?);
        _excludedItems = _parseItemList(contentSource['excluded_items'] as List?);
        _beforeAfterPairs =
            ((contentSource['before_after_pairs'] as List<dynamic>?) ?? [])
                .map((e) => Map<String, String>.from((e as Map)
                    .map((k, v) => MapEntry(k.toString(), v.toString()))))
                .toList();
        _warrantyEnabled = (warrantySource['warranty_enabled'] as bool?) ?? false;
        _warrantyDaysCtrl.text = warrantySource['warranty_days'] != null
            ? warrantySource['warranty_days'].toString()
            : '';
        _warrantyCoversCtrl.text =
            (warrantySource['warranty_covers'] as String?) ?? '';
        _warrantyExclusionsCtrl.text =
            (warrantySource['warranty_exclusions'] as String?) ?? '';
        _contentLoading = false;
      });
      _loadAttrs();
      _loadAddons();
    } catch (_) {
      if (mounted) {
        setState(() => _contentLoading = false);
        _loadAttrs();
        _loadAddons();
      }
    }
  }

  /// Returns the pending edit proposal ID for [section], creating a separate
  /// section-scoped proposal if one isn't currently pending.
  Future<String> _ensureProposal(String section) async {
    final existingId = _pendingEditIds[section];
    if (existingId != null) {
      // Verify the cached proposal is still pending (in case admin approved or
      // rejected it while this dialog remained open).
      final check = await _db
          .from('vendor_service_requests')
          .select('id, status')
          .eq('id', existingId)
          .maybeSingle();
      if (check != null && check['status'] == 'pending') {
        return existingId;
      }
      _pendingEditIds.remove(section);
    }

    // Also check DB for an already-pending edit_service row for this section.
    final pendingRows = await _db
        .from('vendor_service_requests')
        .select('id, request_data')
        .eq('parent_request_id', widget.serviceId)
        .eq('request_type', 'edit_service')
        .eq('status', 'pending')
        .order('created_at', ascending: false);

    for (final raw in pendingRows as List) {
      final r = raw as Map;
      final data = r['request_data'] as Map?;
      if (data?['edit_section'] == section) {
        final foundId = r['id'] as String;
        if (mounted) {
          setState(() => _pendingEditIds[section] = foundId);
        } else {
          _pendingEditIds[section] = foundId;
        }
        return foundId;
      }
    }

    // Fetch current parent data to seed the section-specific proposal.
    final parent = await _db
        .from('vendor_service_requests')
        .select('vendor_id, service_name, description, price, active_price, '
            'image_url, included_items, excluded_items, before_after_pairs, '
            'warranty_enabled, warranty_days, warranty_covers, warranty_exclusions, '
            'vendor_category_id, vendor_node_id, source_catalog_node_id')
        .eq('id', widget.serviceId)
        .single();

    final proposalRow = await _db.from('vendor_service_requests').insert({
      'vendor_id': parent['vendor_id'],
      'service_name': parent['service_name'],
      'description': parent['description'],
      'price': parent['price'],
      'active_price': parent['active_price'],
      'image_url': parent['image_url'],
      'included_items': parent['included_items'] ?? [],
      'excluded_items': parent['excluded_items'] ?? [],
      'before_after_pairs': parent['before_after_pairs'] ?? [],
      'warranty_enabled': parent['warranty_enabled'] ?? false,
      'warranty_days': parent['warranty_days'],
      'warranty_covers': parent['warranty_covers'],
      'warranty_exclusions': parent['warranty_exclusions'],
      'vendor_category_id': parent['vendor_category_id'],
      'vendor_node_id': parent['vendor_node_id'],
      'source_catalog_node_id': parent['source_catalog_node_id'],
      'request_type': 'edit_service',
      'status': 'pending',
      'parent_request_id': widget.serviceId,
      'request_data': {'edit_section': section},
    }).select('id').single();

    final proposalId = proposalRow['id'] as String;

    if (section == 'content') {
      _liveIncluded = _parseItemList(parent['included_items'] as List?);
      _liveExcluded = _parseItemList(parent['excluded_items'] as List?);
      _liveBeforeAfter = ((parent['before_after_pairs'] as List?) ?? [])
          .map((e) => Map<String, String>.from(
              (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
          .toList();
    } else if (section == 'warranty') {
      _liveWarrantyEnabled = (parent['warranty_enabled'] as bool?) ?? false;
      _liveWarrantyDays = parent['warranty_days'] as int?;
      _liveWarrantyCovers = parent['warranty_covers'] as String?;
      _liveWarrantyExclusions = parent['warranty_exclusions'] as String?;
    } else if (section == 'attrs') {
      // Copy parent's service_attributes into the attrs proposal.
      final parentAttrs = await _db
          .from('service_attributes')
          .select('*, service_attribute_options(id, option_name, price_adjustment, '
              'sort_order, discount_type, discount_value)')
          .eq('custom_service_id', widget.serviceId);

      final parentAttrsList = parentAttrs as List;
      final liveAttrsList = parentAttrsList
          .map((e) => _Attr.fromMap(e as Map<String, dynamic>))
          .toList();

      for (final attr in parentAttrsList) {
        final newAttr = await _db.from('service_attributes').insert({
          'custom_service_id': proposalId,
          'name': attr['name'],
          'field_type': attr['field_type'],
          'is_required': attr['is_required'],
        }).select('id').single();
        for (final opt
            in (attr['service_attribute_options'] as List<dynamic>? ?? [])) {
          await _db.from('service_attribute_options').insert({
            'attribute_id': newAttr['id'],
            'option_name': opt['option_name'],
            'price_adjustment': opt['price_adjustment'],
            'sort_order': opt['sort_order'],
            'discount_type': opt['discount_type'],
            'discount_value': opt['discount_value'],
          });
        }
      }
      _liveAttrs = liveAttrsList;
    } else if (section == 'addons') {
      // Copy parent's vendor_service_addons into the addons proposal.
      final parentAddonsRaw = await _db
          .from('vendor_service_addons')
          .select()
          .eq('custom_service_id', widget.serviceId);

      final parentAddonsList = parentAddonsRaw as List;
      final liveAddonsList = parentAddonsList
          .map((e) => _VendorAddon.fromMap(e as Map<String, dynamic>))
          .toList();

      for (final addon in parentAddonsList) {
        await _db.from('vendor_service_addons').insert({
          'custom_service_id': proposalId,
          'name': addon['name'],
          'description': addon['description'],
          'price': addon['price'],
          'discount_type': addon['discount_type'],
          'discount_value': addon['discount_value'],
          'is_active': addon['is_active'],
          'sort_order': addon['sort_order'],
        });
      }
      _liveAddons = liveAddonsList;
    }

    if (mounted) {
      setState(() {
        _pendingEditIds[section] = proposalId;
      });
    } else {
      _pendingEditIds[section] = proposalId;
    }
    return proposalId;
  }

  Future<void> _saveContent() async {
    if (_contentSaving) return;
    setState(() {
      _contentSaving = true;
      _contentError = null;
    });
    try {
      final proposalId = await _ensureProposal('content');
      await _db.from('vendor_service_requests').update({
        'included_items': _includedItems,
        'excluded_items': _excludedItems,
        'before_after_pairs': _beforeAfterPairs,
      }).eq('id', proposalId);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _contentSaving = false;
          _contentError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  // ── Warranty ───────────────────────────────────────────────────────────────

  Future<void> _saveWarranty() async {
    if (_warrantySaving) return;
    if (_warrantyEnabled) {
      final days = int.tryParse(_warrantyDaysCtrl.text.trim());
      if (days == null || days <= 0) {
        setState(() => _warrantyError = 'Enter a valid duration (days > 0).');
        return;
      }
    }
    setState(() {
      _warrantySaving = true;
      _warrantyError = null;
    });
    try {
      final proposalId = await _ensureProposal('warranty');
      await _db.from('vendor_service_requests').update({
        'warranty_enabled': _warrantyEnabled,
        'warranty_days': _warrantyEnabled
            ? int.tryParse(_warrantyDaysCtrl.text.trim())
            : null,
        'warranty_covers': _warrantyEnabled && _warrantyCoversCtrl.text.trim().isNotEmpty
            ? _warrantyCoversCtrl.text.trim()
            : null,
        'warranty_exclusions':
            _warrantyEnabled && _warrantyExclusionsCtrl.text.trim().isNotEmpty
                ? _warrantyExclusionsCtrl.text.trim()
                : null,
      }).eq('id', proposalId);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _warrantySaving = false;
          _warrantyError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  // ── Attributes ─────────────────────────────────────────────────────────────

  Future<void> _loadAttrs() async {
    try {
      const attrSelect = '*, service_attribute_options(id, attribute_id, '
          'option_name, price_adjustment, sort_order, discount_type, discount_value)';

      final attrProposalId = _pendingEditIds['attrs'];
      final data = await _db
          .from('service_attributes')
          .select(attrSelect)
          .eq('custom_service_id', attrProposalId ?? widget.serviceId)
          .order('name', ascending: true);

      List<_Attr>? newLiveAttrs;
      if (attrProposalId != null && _liveAttrs == null) {
        final liveData = await _db
            .from('service_attributes')
            .select(attrSelect)
            .eq('custom_service_id', widget.serviceId)
            .order('name', ascending: true);
        newLiveAttrs = (liveData as List)
            .map((e) => _Attr.fromMap(e as Map<String, dynamic>))
            .toList();
      }

      // Load pending per-variant price change requests.
      final pendingReqs = await _db
          .from('vendor_service_requests')
          .select('request_data')
          .eq('parent_request_id', widget.serviceId)
          .eq('request_type', 'attr_price_change')
          .eq('status', 'pending');
      final pendingPrices = <String, double>{};
      for (final row in (pendingReqs as List)) {
        final rd = row['request_data'] as Map?;
        final optId = rd?['option_id'] as String?;
        final np = (rd?['new_price'] as num?)?.toDouble();
        if (optId != null && np != null) pendingPrices[optId] = np;
      }

      if (!mounted) return;
      setState(() {
        _attrs = (data as List)
            .map((e) => _Attr.fromMap(e as Map<String, dynamic>))
            .toList();
        if (newLiveAttrs != null) _liveAttrs = newLiveAttrs;
        _pendingAttrPrices = pendingPrices;
        _attrsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _attrsLoading = false);
    }
  }

  Future<void> _createAttr({
    required String name,
    required double price,
    required String discountType,
    required double discountValue,
  }) async {
    final proposalId = await _ensureProposal('attrs');
    final attrData = await _db
        .from('service_attributes')
        .insert({
          'custom_service_id': proposalId,
          'name': name,
          'field_type': 'dropdown',
          'is_required': false,
        })
        .select()
        .single();
    await _db.from('service_attribute_options').insert({
      'attribute_id': attrData['id'],
      'option_name': name,
      'price_adjustment': price,
      'sort_order': 0,
      'discount_type': discountType,
      'discount_value': discountValue,
    });
    await _loadAttrs();
  }

  Future<void> _editAttr(
    _Attr attr, {
    required String name,
    required double price,
    required String discountType,
    required double discountValue,
  }) async {
    final proposalId = await _ensureProposal('attrs');
    await _loadAttrs();
    final target = _attrs.firstWhere(
      (a) => a.id == attr.id || a.name == attr.name,
      orElse: () => attr,
    );
    await _db
        .from('service_attributes')
        .update({'name': name})
        .eq('id', target.id)
        .eq('custom_service_id', proposalId);
    if (target.options.isNotEmpty) {
      await _db.from('service_attribute_options').update({
        'option_name': name,
        'price_adjustment': price,
        'discount_type': discountType,
        'discount_value': discountValue,
      }).eq('id', target.options.first.id);
    } else {
      await _db.from('service_attribute_options').insert({
        'attribute_id': target.id,
        'option_name': name,
        'price_adjustment': price,
        'sort_order': 0,
        'discount_type': discountType,
        'discount_value': discountValue,
      });
    }
    await _loadAttrs();
  }

  Future<void> _deleteAttr(_Attr attr) async {
    final proposalId = await _ensureProposal('attrs');
    await _loadAttrs();
    final target = _attrs.firstWhere(
      (a) => a.id == attr.id || a.name == attr.name,
      orElse: () => attr,
    );
    await _db
        .from('service_attribute_options')
        .delete()
        .eq('attribute_id', target.id);
    await _db
        .from('service_attributes')
        .delete()
        .eq('id', target.id)
        .eq('custom_service_id', proposalId);
    await _loadAttrs();
  }

  Future<void> _requestAttrPriceChange(_Attr attr) async {
    if (attr.options.isEmpty) return;
    final option = attr.options.first;
    final ctrl = TextEditingController(
      text: option.priceAdjustment > 0
          ? option.priceAdjustment.toStringAsFixed(0)
          : '',
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Request Price Change'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: false),
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: 'New price for "${attr.name}"',
            prefixText: '₹ ',
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Submit'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final newPrice = double.tryParse(ctrl.text.trim());
    if (newPrice == null || newPrice <= 0) return;

    setState(() => _attrPriceSubmitting = true);
    try {
      final vendorId =
          _vendorId ?? Supabase.instance.client.auth.currentUser?.id;
      await _db.from('vendor_service_requests').insert({
        'vendor_id': vendorId,
        'service_name': widget.serviceName,
        'request_type': 'attr_price_change',
        'parent_request_id': widget.serviceId,
        'price': option.priceAdjustment,
        'request_data': {
          'option_id': option.id,
          'option_name': option.optionName,
          'new_price': newPrice,
        },
      });
      await _loadAttrs();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error submitting request: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _attrPriceSubmitting = false);
    }
  }

  // ── Pending configs (config_change requests) ──────────────────────────────

  Future<void> _loadPendingConfigs() async {
    try {
      final rows = await _db
          .from('vendor_service_requests')
          .select('id, request_data')
          .eq('parent_request_id', widget.serviceId)
          .eq('request_type', 'config_change')
          .eq('status', 'pending');
      if (!mounted) return;
      for (final row in rows as List) {
        final m = row as Map<String, dynamic>;
        final data = (m['request_data'] as Map?)?.cast<String, dynamic>() ?? {};
        final module = data['module'] as String?;
        if (module != null) {
          _pendingConfigIds[module] = m['id'] as String;
          _pendingConfigData[module] = data;
        }
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  // ── Pricing (minimum order amount) ────────────────────────────────────────

  Future<void> _loadMinOrder() async {
    try {
      final row = await _db
          .from('vendor_service_requests')
          .select('minimum_order_amount')
          .eq('id', widget.serviceId)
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
      await _db
          .from('vendor_service_requests')
          .update({'minimum_order_amount': amount})
          .eq('id', widget.serviceId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Minimum order amount saved.')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _pricingError = e.toString());
    } finally {
      if (mounted) setState(() => _pricingSaving = false);
    }
  }

  // ── FAQs ──────────────────────────────────────────────────────────────────

  Future<void> _loadFaqs() async {
    try {
      final rows = await _db
          .from('service_faqs')
          .select('question, answer, sort_order')
          .eq('custom_service_id', widget.serviceId)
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
    if (_vendorId == null) return;
    setState(() { _faqsSaving = true; _faqsError = null; });
    try {
      await _db
          .from('vendor_service_requests')
          .delete()
          .eq('parent_request_id', widget.serviceId)
          .eq('request_type', 'config_change')
          .eq('status', 'pending')
          .filter('request_data->>module', 'eq', 'faqs');
      final newRow = await _db.from('vendor_service_requests').insert({
        'vendor_id': _vendorId,
        'service_name': widget.serviceName,
        'request_type': 'config_change',
        'status': 'pending',
        'parent_request_id': widget.serviceId,
        'request_data': {'module': 'faqs', 'faqs': _faqs},
      }).select('id').single();
      if (mounted) {
        setState(() => _pendingConfigIds['faqs'] = newRow['id'] as String);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('FAQs submitted for admin review.')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _faqsError = e.toString());
    } finally {
      if (mounted) setState(() => _faqsSaving = false);
    }
  }

  // ── AMC Plans ─────────────────────────────────────────────────────────────

  Future<void> _loadAmcPlans() async {
    try {
      final rows = await _db
          .from('vendor_service_requests')
          .select('id, request_type, request_data, status, rejection_reason, created_at')
          .eq('parent_request_id', widget.serviceId)
          .inFilter('request_type', ['vcs_amc_plan_new', 'vcs_amc_plan_edit', 'vcs_amc_plan_delete'])
          .order('created_at', ascending: false);

      // Fetch plan links with full live plan data so we can:
      //   - resolve amc_plan_id for completed proposals
      //   - detect deleted plans (is_active = false)
      //   - display current price/name instead of stale request_data values
      final links = await _db
          .from('vcs_amc_plan_links')
          .select(
            'amc_plan_id, amc_plans(plan_name, is_active, package_duration, '
            'service_interval, price_per_visit, discount_type, discount_value)',
          )
          .eq('custom_service_id', widget.serviceId);

      final planIdByName = <String, String>{};
      final inactivePlanIds = <String>{};
      final livePlanById = <String, Map<String, dynamic>>{};
      for (final link in links as List) {
        final m = link as Map;
        final planData = m['amc_plans'] as Map?;
        final planId = m['amc_plan_id'] as String?;
        final planName = planData?['plan_name'] as String?;
        final isActive = planData?['is_active'] as bool? ?? true;
        if (planName != null && planId != null) planIdByName[planName] = planId;
        if (planId != null && !isActive) inactivePlanIds.add(planId);
        if (planId != null && planData != null) {
          livePlanById[planId] = Map<String, dynamic>.from(planData);
        }
      }

      if (!mounted) return;
      setState(() {
        _amcProposals = (rows as List).map((r) {
          final m = Map<String, dynamic>.from(r as Map);
          if (m['status'] == 'completed' && (m['request_type'] as String?) == 'vcs_amc_plan_new') {
            final d = m['request_data'] as Map?;
            final planId = d?['accepted_plan_id'] as String?
                ?? planIdByName[d?['plan_name'] as String? ?? ''];
            if (planId != null) {
              m['amc_plan_id'] = planId;
              if (inactivePlanIds.contains(planId)) m['plan_deleted'] = true;
              // Overlay live plan values so the card shows current price/name
              // rather than the original proposal's stale request_data.
              final live = livePlanById[planId];
              if (live != null) {
                m['request_data'] = Map<String, dynamic>.from(d ?? {})..addAll(live);
              }
            }
          }
          return m;
        }).toList();
        _amcLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() { _amcLoading = false; _amcError = true; });
    }
  }

  Future<void> _submitAmcProposal(Map<String, dynamic> planData) async {
    final vendorId = _vendorId ?? Supabase.instance.client.auth.currentUser?.id;
    if (vendorId == null) throw Exception('Not authenticated');
    final isEdit = planData['existing_plan_id'] != null;
    await _db.from('vendor_service_requests').insert({
      'vendor_id': vendorId,
      'service_name': widget.serviceName,
      'request_type': isEdit ? 'vcs_amc_plan_edit' : 'vcs_amc_plan_new',
      'status': 'pending',
      'parent_request_id': widget.serviceId,
      'request_data': planData,
    });
    if (mounted) setState(() => _amcLoading = true);
    await _loadAmcPlans();
  }

  Future<void> _updateAmcProposal(String requestId, Map<String, dynamic> planData) async {
    await _db
        .from('vendor_service_requests')
        .update({'request_data': planData})
        .eq('id', requestId)
        .eq('request_type', 'vcs_amc_plan_new')
        .eq('status', 'pending');
    if (mounted) setState(() => _amcLoading = true);
    await _loadAmcPlans();
  }

  Future<void> _submitAmcDeletion(String amcPlanId) async {
    final vendorId = _vendorId ?? Supabase.instance.client.auth.currentUser?.id;
    if (vendorId == null) throw Exception('Not authenticated');
    await _db.from('vendor_service_requests').insert({
      'vendor_id': vendorId,
      'service_name': widget.serviceName,
      'request_type': 'vcs_amc_plan_delete',
      'status': 'pending',
      'parent_request_id': widget.serviceId,
      'request_data': {'existing_plan_id': amcPlanId},
    });
    if (mounted) setState(() => _amcLoading = true);
    await _loadAmcPlans();
  }

  Future<void> _cancelAmcProposal(String requestId) async {
    await _db
        .from('vendor_service_requests')
        .delete()
        .eq('id', requestId)
        .inFilter('request_type', ['vcs_amc_plan_new', 'vcs_amc_plan_edit'])
        .eq('status', 'pending');
    await _loadAmcPlans();
  }

  // ── Add-ons ───────────────────────────────────────────────────────────────

  Future<void> _loadAddons() async {
    try {
      final addonProposalId = _pendingEditIds['addons'];
      final data = await _db
          .from('vendor_service_addons')
          .select()
          .eq('custom_service_id', addonProposalId ?? widget.serviceId)
          .order('sort_order', ascending: true);

      List<_VendorAddon>? newLiveAddons;
      if (addonProposalId != null && _liveAddons == null) {
        final liveData = await _db
            .from('vendor_service_addons')
            .select()
            .eq('custom_service_id', widget.serviceId)
            .order('sort_order', ascending: true);
        newLiveAddons = (liveData as List)
            .map((e) => _VendorAddon.fromMap(e as Map<String, dynamic>))
            .toList();
      }

      if (!mounted) return;
      setState(() {
        _addons = (data as List)
            .map((e) => _VendorAddon.fromMap(e as Map<String, dynamic>))
            .toList();
        if (newLiveAddons != null) _liveAddons = newLiveAddons;
        _addonsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _addonsLoading = false);
    }
  }

  bool get _addonsHasPendingDiff {
    if (_pendingEditIds['addons'] == null || _liveAddons == null) return false;
    if (_addons.length != _liveAddons!.length) return true;
    final sa = [..._addons]..sort((x, y) => x.name.compareTo(y.name));
    final sb = [..._liveAddons!]..sort((x, y) => x.name.compareTo(y.name));
    for (int i = 0; i < sa.length; i++) {
      if (sa[i].name != sb[i].name) return true;
      if (sa[i].price != sb[i].price) return true;
      if (sa[i].discountType != sb[i].discountType) return true;
      if (sa[i].discountValue != sb[i].discountValue) return true;
      if (sa[i].isActive != sb[i].isActive) return true;
    }
    return false;
  }

  Future<void> _createAddon({
    required String name,
    String? description,
    required double price,
    required String discountType,
    required double discountValue,
  }) async {
    final proposalId = await _ensureProposal('addons');
    await _db.from('vendor_service_addons').insert({
      'custom_service_id': proposalId,
      'name': name,
      'description': description,
      'price': price,
      'discount_type': discountType,
      'discount_value': discountValue,
      'is_active': true,
      'sort_order': _addons.length,
    });
    await _loadAddons();
  }

  Future<void> _editAddon(
    _VendorAddon addon, {
    required String name,
    String? description,
    required double price,
    required String discountType,
    required double discountValue,
  }) async {
    final proposalId = await _ensureProposal('addons');
    await _loadAddons();
    final target = _addons.firstWhere(
      (a) => a.id == addon.id || a.name == addon.name,
      orElse: () => addon,
    );
    await _db
        .from('vendor_service_addons')
        .update({
          'name': name,
          'description': description,
          'price': price,
          'discount_type': discountType,
          'discount_value': discountValue,
        })
        .eq('id', target.id)
        .eq('custom_service_id', proposalId);
    await _loadAddons();
  }

  Future<void> _deleteAddon(_VendorAddon addon) async {
    final proposalId = await _ensureProposal('addons');
    await _loadAddons();
    final target = _addons.firstWhere(
      (a) => a.id == addon.id || a.name == addon.name,
      orElse: () => addon,
    );
    await _db
        .from('vendor_service_addons')
        .delete()
        .eq('id', target.id)
        .eq('custom_service_id', proposalId);
    await _loadAddons();
  }

  void _openCreateAddon() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AddonFormDialog(
        serviceName: widget.serviceName,
        onSave: ({
          required name,
          description,
          required price,
          required discountType,
          required discountValue,
        }) =>
            _createAddon(
          name: name,
          description: description,
          price: price,
          discountType: discountType,
          discountValue: discountValue,
        ),
      ),
    );
  }

  void _openEditAddon(_VendorAddon addon) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AddonFormDialog(
        existing: addon,
        serviceName: widget.serviceName,
        onSave: ({
          required name,
          description,
          required price,
          required discountType,
          required discountValue,
        }) =>
            _editAddon(
          addon,
          name: name,
          description: description,
          price: price,
          discountType: discountType,
          discountValue: discountValue,
        ),
      ),
    );
  }

  Future<void> _confirmDeleteAddon(_VendorAddon addon) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Delete Add-on'),
        content: Text('Delete "${addon.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _deleteAddon(addon);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Add-on deleted.')));
    }
  }

  void _openCreateAttr() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AttrFormDialog(
        serviceName: widget.serviceName,
        onSave: ({
          required name,
          required price,
          required discountType,
          required discountValue,
        }) =>
            _createAttr(
          name: name,
          price: price,
          discountType: discountType,
          discountValue: discountValue,
        ),
      ),
    );
  }

  void _openEditAttr(_Attr attr) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AttrFormDialog(
        existing: attr,
        serviceName: widget.serviceName,
        onSave: ({
          required name,
          required price,
          required discountType,
          required discountValue,
        }) =>
            _editAttr(
          attr,
          name: name,
          price: price,
          discountType: discountType,
          discountValue: discountValue,
        ),
      ),
    );
  }

  Future<void> _confirmDeleteAttr(_Attr attr) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Delete Entry'),
        content: Text('Delete "${attr.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _deleteAttr(attr);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Entry deleted.')));
    }
  }

  // â”€â”€ Per-tab diff detection â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  bool get _contentHasPendingDiff {
    if (_pendingEditIds['content'] == null || _liveIncluded == null) return false;
    return !_itemListEq(_includedItems, _liveIncluded!) ||
        !_itemListEq(_excludedItems, _liveExcluded!) ||
        !_mapListEq(_beforeAfterPairs, _liveBeforeAfter!);
  }

  bool get _warrantyHasPendingDiff {
    if (_pendingEditIds['warranty'] == null || _liveWarrantyEnabled == null) return false;
    if (_warrantyEnabled != _liveWarrantyEnabled) return true;
    if (!_warrantyEnabled) return false;
    String? norm(String? s) =>
        (s == null || s.trim().isEmpty) ? null : s.trim();
    return int.tryParse(_warrantyDaysCtrl.text.trim()) != _liveWarrantyDays ||
        norm(_warrantyCoversCtrl.text) != norm(_liveWarrantyCovers) ||
        norm(_warrantyExclusionsCtrl.text) != norm(_liveWarrantyExclusions);
  }

  bool get _attrsHasPendingDiff {
    if (_pendingEditIds['attrs'] == null || _liveAttrs == null) return false;
    return !_attrsListEq(_attrs, _liveAttrs!);
  }

  static bool _itemListEq(
      List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i]['name'] != b[i]['name'] ||
          a[i]['image_url'] != b[i]['image_url']) return false;
    }
    return true;
  }

  static List<Map<String, dynamic>> _parseItemList(List? raw) =>
      (raw ?? [])
          .map<Map<String, dynamic>>((e) => e is Map
              ? {
                  'name': (e['name'] ?? '').toString(),
                  'image_url': e['image_url'] as String?
                }
              : {'name': e.toString(), 'image_url': null})
          .where((m) => (m['name'] as String).isNotEmpty)
          .toList();

  static bool _mapListEq(
      List<Map<String, String>> a, List<Map<String, String>> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      final ma = a[i], mb = b[i];
      if (ma.length != mb.length) return false;
      for (final k in ma.keys) {
        if (ma[k] != mb[k]) return false;
      }
    }
    return true;
  }

  static bool _attrsListEq(List<_Attr> a, List<_Attr> b) {
    if (a.length != b.length) return false;
    final sa = [...a]..sort((x, y) => x.name.compareTo(y.name));
    final sb = [...b]..sort((x, y) => x.name.compareTo(y.name));
    for (int i = 0; i < sa.length; i++) {
      if (sa[i].name != sb[i].name) return false;
      final oa = sa[i].options, ob = sb[i].options;
      if (oa.length != ob.length) return false;
      for (int j = 0; j < oa.length; j++) {
        if (oa[j].optionName != ob[j].optionName) return false;
        if (oa[j].priceAdjustment != ob[j].priceAdjustment) return false;
        if (oa[j].discountType != ob[j].discountType) return false;
        if (oa[j].discountValue != ob[j].discountValue) return false;
      }
    }
    return true;
  }

  // â”€â”€ Pending banner â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  Widget _pendingBanner(bool show) {
    if (!show) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBE6),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFFFD666)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.pending_outlined,
              size: 15, color: Color(0xFFB45309)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Changes pending admin approval. Customers see the current live version until approved.',
              style: const TextStyle(
                  fontSize: 12, color: Color(0xFF92400E)),
            ),
          ),
        ],
      ),
    );
  }

  // â”€â”€ Catalog module configs â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  Future<void> _loadCatalogConfigs() async {
    try {
      final rows = await _db
          .from('catalog_node_configs')
          .select()
          .eq('custom_service_id', widget.serviceId);
      if (!mounted) return;
      for (final row in rows as List) {
        final m = row as Map<String, dynamic>;
        final module = m['module'] as String;
        final config = (m['config'] as Map?)?.cast<String, dynamic>() ?? {};
        _configIds[module] = m['id'] as String;
        _populateCatalogConfig(module, config);
      }
      setState(() => _configsLoading = false);
    } catch (_) {
      if (mounted) setState(() => _configsLoading = false);
    }
  }

  void _populateCatalogConfig(String module, Map<String, dynamic> cfg) {
    switch (module) {
      case 'loyalty':
        _loyaltyEarnEnabled = cfg['earn_enabled'] as bool? ?? true;
        _loyaltyRule = cfg['earn_rule'] as String? ?? 'global';
        _loyaltyFixedCtrl.text = (cfg['fixed_points'] as num?)?.toString() ?? '';
        _loyaltyPercentCtrl.text = (cfg['earn_per_100'] as num?)?.toString() ?? '';
      case 'scheduling':
        _schedEnabled = cfg['is_enabled'] as bool? ?? true;
        final days = (cfg['working_days'] as List<dynamic>?)
                ?.map((e) => (e as num).toInt())
                .toSet() ??
            {};
        for (int i = 0; i < 7; i++) {
          _schedDays[i] = days.contains(i);
        }
        _schedMaxCtrl.text = (cfg['max_bookings_per_slot'] as num?)?.toString() ?? '5';
        _schedStartTime = cfg['slot_start_time'] as String?;
        _schedEndTime = cfg['slot_end_time'] as String?;
        _schedIntervalHours.text = (cfg['slot_interval_hours'] as num?)?.toString() ?? '0';
        _schedIntervalMinutes.text = (cfg['slot_interval_minutes'] as num?)?.toString() ?? '30';
      case 'surge':
        _surgeNameCtrl.text = cfg['surge_name'] as String? ?? 'Surge Fee';
        _surgeType = cfg['surge_type'] as String? ?? 'percentage';
        _surgeValueCtrl.text = (cfg['surge_value'] as num?)?.toString() ?? '';
    }
  }

  Map<String, dynamic> _buildCatalogConfig(String module) {
    switch (module) {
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
        final iH = int.tryParse(_schedIntervalHours.text.trim()) ?? 0;
        final iM = int.tryParse(_schedIntervalMinutes.text.trim()) ?? 0;
        return {
          'is_enabled': _schedEnabled,
          'working_days': days,
          'max_bookings_per_slot': int.tryParse(_schedMaxCtrl.text.trim()) ?? 5,
          'slots': _schedGeneratedSlots,
          'slot_start_time': _schedStartTime,
          'slot_end_time': _schedEndTime,
          'slot_interval_hours': iH,
          'slot_interval_minutes': iM,
        };
      case 'surge':
        return {
          'surge_name': _surgeNameCtrl.text.trim().isEmpty ? 'Surge Fee' : _surgeNameCtrl.text.trim(),
          'surge_type': _surgeType,
          'surge_value': double.tryParse(_surgeValueCtrl.text.trim()) ?? 0.0,
        };
      default:
        return {};
    }
  }

  Future<void> _saveCatalogConfig(String module) async {
    if (_configsSaving) return;
    if (module == 'scheduling' && _schedEnabled) {
      final iH = int.tryParse(_schedIntervalHours.text.trim()) ?? 0;
      final iM = int.tryParse(_schedIntervalMinutes.text.trim()) ?? 0;
      if (_schedStartTime == null || _schedEndTime == null || iH * 60 + iM <= 0) {
        setState(() => _configsError = 'Set start time, end time, and interval.');
        return;
      }
      if (_schedGeneratedSlots.isEmpty) {
        setState(() => _configsError = 'End time must be after start time.');
        return;
      }
    }
    setState(() { _configsSaving = true; _configsError = null; });
    try {
      final config = _buildCatalogConfig(module);
      if (_vendorId == null) {
        setState(() => _configsError = 'Service vendor not loaded yet. Please retry.');
        return;
      }
      // Delete any existing pending config_change for this module.
      await _db
          .from('vendor_service_requests')
          .delete()
          .eq('parent_request_id', widget.serviceId)
          .eq('request_type', 'config_change')
          .eq('status', 'pending')
          .filter('request_data->>module', 'eq', module);

      // Submit new config_change request (goes to admin for approval).
      final newRow = await _db.from('vendor_service_requests').insert({
        'vendor_id': _vendorId,
        'service_name': widget.serviceName,
        'request_type': 'config_change',
        'status': 'pending',
        'parent_request_id': widget.serviceId,
        'request_data': {'module': module, 'config': config},
      }).select('id').single();

      if (mounted) {
        setState(() => _pendingConfigIds[module] = newRow['id'] as String);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${_moduleLabel(module)} config submitted for admin review.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _configsError = e.toString());
    } finally {
      if (mounted) setState(() => _configsSaving = false);
    }
  }

  String _moduleLabel(String module) => switch (module) {
        'loyalty' => 'Loyalty',
        'scheduling' => 'Scheduling',
        'surge' => 'Surge Fee',
        _ => module,
      };

  // Scheduling helpers
  List<String> get _schedGeneratedSlots {
    if (_schedStartTime == null || _schedEndTime == null) return [];
    final h = int.tryParse(_schedIntervalHours.text.trim()) ?? 0;
    final m = int.tryParse(_schedIntervalMinutes.text.trim()) ?? 0;
    return _generateSlots(_schedStartTime!, _schedEndTime!, h, m);
  }

  List<String> _generateSlots(String start, String end, int hours, int minutes) {
    final startMin = _toMinutes(start);
    final endMin = _toMinutes(end);
    final interval = hours * 60 + minutes;
    if (interval <= 0 || startMin >= endMin) return [];
    final slots = <String>[];
    var current = startMin;
    while (current < endMin) {
      slots.add(_minutesToLabel(current));
      current += interval;
    }
    return slots;
  }

  int _toMinutes(String label) {
    final parts = label.trim().split(' ');
    if (parts.length < 2) return 0;
    final timeParts = parts[0].split(':');
    if (timeParts.length < 2) return 0;
    var h = int.tryParse(timeParts[0]) ?? 0;
    final m = int.tryParse(timeParts[1]) ?? 0;
    final isPm = parts[1].toUpperCase() == 'PM';
    if (isPm && h != 12) h += 12;
    if (!isPm && h == 12) h = 0;
    return h * 60 + m;
  }

  String _minutesToLabel(int totalMinutes) {
    final hour24 = totalMinutes ~/ 60;
    final minute = totalMinutes % 60;
    final isPm = hour24 >= 12;
    var hour12 = hour24 % 12;
    if (hour12 == 0) hour12 = 12;
    return '${hour12.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')} ${isPm ? 'PM' : 'AM'}';
  }

  String _formatSchedTime(TimeOfDay t) {
    final isPm = t.hour >= 12;
    var h = t.hour % 12;
    if (h == 0) h = 12;
    return '${h.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} ${isPm ? 'PM' : 'AM'}';
  }

  TimeOfDay _parseSchedTime(String label) {
    final parts = label.trim().split(' ');
    if (parts.length < 2) return const TimeOfDay(hour: 0, minute: 0);
    final timeParts = parts[0].split(':');
    var h = int.tryParse(timeParts[0]) ?? 0;
    final m = int.tryParse(timeParts.length > 1 ? timeParts[1] : '0') ?? 0;
    final isPm = parts[1].toUpperCase() == 'PM';
    if (isPm && h != 12) h += 12;
    if (!isPm && h == 12) h = 0;
    return TimeOfDay(hour: h, minute: m);
  }

  Widget _schedTimeRow({required String? value, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(
            color: value != null ? AppColors.primary : AppColors.border,
            width: value != null ? 1.4 : 0.8,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(Icons.access_time_rounded, size: 16,
                color: value != null ? AppColors.primary : AppColors.textSecondary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(value ?? 'Tap to set',
                  style: TextStyle(
                      fontSize: 13,
                      color: value != null ? AppColors.textPrimary : AppColors.textSecondary)),
            ),
          ],
        ),
      ),
    );
  }

  // â”€â”€ Build â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  @override
  Widget build(BuildContext context) {
    final isCompact = MediaQuery.sizeOf(context).width < 600;
    return Dialog(
      insetPadding: isCompact
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 20)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              decoration: const BoxDecoration(
                border: Border(
                    bottom: BorderSide(color: AppColors.border, width: 0.8)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.settings_outlined,
                      size: 20, color: AppColors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Service Config',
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

            // Tab bar
            TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: AppColors.primary,
              unselectedLabelColor: AppColors.textSecondary,
              indicatorColor: AppColors.primary,
              tabs: [
                const Tab(text: 'Content'),
                const Tab(text: 'Warranty'),
                const Tab(text: 'Attributes / Variants'),
                const Tab(text: 'Add-ons'),
                const Tab(text: 'Loyalty'),
                const Tab(text: 'Scheduling'),
                const Tab(text: 'Surge Fee'),
                Tab(
                  child: Row(
                    children: [
                      const Text('Pricing'),
                      if (_pendingEditId != null)
                        const Padding(
                          padding: EdgeInsets.only(left: 4),
                          child: Icon(Icons.circle, size: 7, color: AppColors.warning),
                        ),
                    ],
                  ),
                ),
                Tab(
                  child: Row(
                    children: [
                      const Text('FAQs'),
                      if (_pendingConfigIds.containsKey('faqs'))
                        const Padding(
                          padding: EdgeInsets.only(left: 4),
                          child: Icon(Icons.circle, size: 7, color: AppColors.warning),
                        ),
                    ],
                  ),
                ),
                Tab(
                  child: Row(
                    children: [
                      const Text('AMC Plans'),
                      if (_amcProposals.any((p) => p['status'] == 'pending'))
                        const Padding(
                          padding: EdgeInsets.only(left: 4),
                          child: Icon(Icons.circle, size: 7, color: AppColors.warning),
                        ),
                    ],
                  ),
                ),
                const Tab(text: 'Coupons'),
              ],
            ),

            // Tab views
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildContentTab(),
                  _buildWarrantyTab(),
                  _buildAttributesTab(),
                  _buildAddonsTab(),
                  _buildLoyaltyTab(),
                  _buildSchedulingTab(),
                  _buildSurgeTab(),
                  _buildPricingTab(),
                  _buildFaqsTab(),
                  _buildAmcPlansTab(),
                  _buildCouponsTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContentTab() {
    if (_contentLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_contentHasPendingDiff) ...[
            _pendingBanner(true),
            const SizedBox(height: 16),
          ],
          _SectionHeader(
            icon: Icons.check_circle_outline_rounded,
            label: "What's Included",
            color: AppColors.success,
          ),
          const SizedBox(height: 10),
          _EditableItemList(
            items: _includedItems,
            onChanged: (v) => setState(() => _includedItems = v),
            addLabel: 'Add included item',
            vendorId: _vendorId ?? widget.serviceId,
          ),
          const SizedBox(height: 24),
          const Divider(color: AppColors.border),
          const SizedBox(height: 20),

          _SectionHeader(
            icon: Icons.cancel_outlined,
            label: "What's Excluded",
            color: AppColors.error,
          ),
          const SizedBox(height: 10),
          _EditableItemList(
            items: _excludedItems,
            onChanged: (v) => setState(() => _excludedItems = v),
            addLabel: 'Add excluded item',
            vendorId: _vendorId ?? widget.serviceId,
          ),
          const SizedBox(height: 24),
          const Divider(color: AppColors.border),
          const SizedBox(height: 20),

          _SectionHeader(
            icon: Icons.compare_rounded,
            label: 'Before & After',
            color: AppColors.accent,
          ),
          const SizedBox(height: 10),
          _BeforeAfterEditor(
            pairs: _beforeAfterPairs,
            vendorId: _vendorId ?? widget.serviceId,
            onChanged: (v) => setState(() => _beforeAfterPairs = v),
          ),
          const SizedBox(height: 28),

          if (_contentError != null) ...[
            Text(_contentError!,
                style:
                    const TextStyle(color: AppColors.error, fontSize: 12)),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _contentSaving ? null : _saveContent,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                minimumSize: const Size.fromHeight(44),
              ),
              child: _contentSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Text('Save Content',
                      style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWarrantyTab() {
    if (_contentLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    InputDecoration inputDeco(String label) => InputDecoration(
          labelText: label,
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
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide:
                const BorderSide(color: AppColors.primary, width: 1.4),
          ),
        );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_warrantyHasPendingDiff) ...[
            _pendingBanner(true),
            const SizedBox(height: 16),
          ],
          SwitchListTile(
            value: _warrantyEnabled,
            onChanged: (v) => setState(() {
              _warrantyEnabled = v;
              if (!v) {
                _warrantyDaysCtrl.clear();
                _warrantyCoversCtrl.clear();
                _warrantyExclusionsCtrl.clear();
              }
            }),
            title: const Text(
              'Warranty Coverage',
              style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: AppColors.textPrimary),
            ),
            subtitle: const Text(
              'Offer a warranty on this service',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            activeThumbColor: AppColors.success,
            contentPadding: EdgeInsets.zero,
          ),
          if (_warrantyEnabled) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _warrantyDaysCtrl,
              keyboardType: TextInputType.number,
              decoration: inputDeco('Duration (Days) *'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _warrantyCoversCtrl,
              maxLines: 4,
              decoration: inputDeco('Warranty Covers').copyWith(
                hintText: 'One item per lineâ€¦',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _warrantyExclusionsCtrl,
              maxLines: 4,
              decoration: inputDeco('Warranty Does Not Cover').copyWith(
                hintText: 'One item per lineâ€¦',
                alignLabelWithHint: true,
              ),
            ),
          ],
          const SizedBox(height: 24),
          if (_warrantyError != null) ...[
            Text(_warrantyError!,
                style:
                    const TextStyle(color: AppColors.error, fontSize: 12)),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _warrantySaving ? null : _saveWarranty,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                minimumSize: const Size.fromHeight(44),
              ),
              child: _warrantySaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Text('Save Warranty',
                      style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAttributesTab() {
    if (_attrsLoading) return const Center(child: CircularProgressIndicator());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_attrsHasPendingDiff) _pendingBanner(true),
        Padding(
          padding: EdgeInsets.fromLTRB(20, _attrsHasPendingDiff ? 12 : 16, 20, 8),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _openCreateAttr,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Entry'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.accent,
                side: const BorderSide(color: AppColors.accent),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ),
        Expanded(
          child: _attrs.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.tune_outlined,
                          size: 40, color: AppColors.textSecondary),
                      SizedBox(height: 12),
                      Text('No entries yet.',
                          style: TextStyle(color: AppColors.textSecondary)),
                      SizedBox(height: 4),
                      Text('e.g. "1 AC â€“ ₹800", "2 ACs â€“ ₹1500"',
                          style: TextStyle(
                              fontSize: 12, color: AppColors.textHint)),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  itemCount: _attrs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final optId = _attrs[i].options.isNotEmpty
                        ? _attrs[i].options.first.id
                        : null;
                    final pendingPrice =
                        optId != null ? _pendingAttrPrices[optId] : null;
                    return _AttributeRow(
                      attr: _attrs[i],
                      onEdit: () => _openEditAttr(_attrs[i]),
                      onDelete: () => _confirmDeleteAttr(_attrs[i]),
                      pendingPrice: pendingPrice,
                      onRequestPriceChange: (pendingPrice != null ||
                              _attrPriceSubmitting ||
                              optId == null)
                          ? null
                          : () => _requestAttrPriceChange(_attrs[i]),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildAddonsTab() {
    if (_addonsLoading) return const Center(child: CircularProgressIndicator());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_addonsHasPendingDiff) _pendingBanner(true),
        Padding(
          padding: EdgeInsets.fromLTRB(
              20, _addonsHasPendingDiff ? 12 : 16, 20, 8),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _openCreateAddon,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Add-on'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.accent,
                side: const BorderSide(color: AppColors.accent),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ),
        Expanded(
          child: _addons.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.extension_outlined,
                          size: 40, color: AppColors.textSecondary),
                      SizedBox(height: 12),
                      Text('No add-ons yet.',
                          style: TextStyle(color: AppColors.textSecondary)),
                      SizedBox(height: 4),
                      Text('e.g. "Deep Clean", "AC Filter Change"',
                          style: TextStyle(
                              fontSize: 12, color: AppColors.textHint)),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  itemCount: _addons.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _AddonRow(
                    addon: _addons[i],
                    onEdit: () => _openEditAddon(_addons[i]),
                    onDelete: () => _confirmDeleteAddon(_addons[i]),
                  ),
                ),
        ),
      ],
    );
  }

  // â”€â”€ Catalog module tab helpers â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  InputDecoration _cfgInputDeco(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.primary, width: 1.4)),
      );

  Widget _cfgLabel(String text) => Text(text,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
          color: AppColors.textPrimary));

  Widget _cfgSaveRow(String module) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_pendingConfigIds.containsKey(module) && _pendingConfigIds[module] != null)
          _pendingBanner(true),
        const SizedBox(height: 8),
        Row(
          children: [
            if (_configsError != null)
              Expanded(
                child: Text(_configsError!,
                    style: const TextStyle(color: AppColors.error, fontSize: 12)),
              )
            else
              const Spacer(),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: _configsSaving ? null : () => _saveCatalogConfig(module),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                minimumSize: const Size(100, 44),
              ),
              child: _configsSaving
                  ? const SizedBox(width: 16, height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Submit for Review',
                      style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ],
    );
  }

  // â”€â”€ Tax tab â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  // â”€â”€ Loyalty tab â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  Widget _buildLoyaltyTab() {
    if (_configsLoading) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Loyalty Earn Enabled', style: TextStyle(fontSize: 13)),
            value: _loyaltyEarnEnabled,
            activeColor: AppColors.primary,
            onChanged: (v) => setState(() => _loyaltyEarnEnabled = v),
          ),
          const SizedBox(height: 8),
          _cfgLabel('Earn Rule'),
          const SizedBox(height: 4),
          DropdownButtonFormField<String>(
            value: _loyaltyRule,
            decoration: _cfgInputDeco(''),
            items: const [
              DropdownMenuItem(value: 'global', child: Text('Global rate')),
              DropdownMenuItem(value: 'fixed', child: Text('Fixed points')),
              DropdownMenuItem(value: 'percentage', child: Text('Points per ₹100')),
            ],
            onChanged: (v) => setState(() => _loyaltyRule = v ?? 'global'),
          ),
          if (_loyaltyRule == 'fixed') ...[
            const SizedBox(height: 12),
            _cfgLabel('Fixed Points per Booking'),
            const SizedBox(height: 4),
            TextField(
              controller: _loyaltyFixedCtrl,
              decoration: _cfgInputDeco('e.g. 50'),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            ),
          ] else if (_loyaltyRule == 'percentage') ...[
            const SizedBox(height: 12),
            _cfgLabel('Points per ₹100 spent'),
            const SizedBox(height: 4),
            TextField(
              controller: _loyaltyPercentCtrl,
              decoration: _cfgInputDeco('e.g. 5'),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            ),
          ],
          const SizedBox(height: 20),
          _cfgSaveRow('loyalty'),
        ],
      ),
    );
  }

  // â”€â”€ Scheduling tab â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  static const _dayLabels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  Widget _buildSchedulingTab() {
    if (_configsLoading) return const Center(child: CircularProgressIndicator());
    final slots = _schedGeneratedSlots;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Scheduling Enabled', style: TextStyle(fontSize: 13)),
            value: _schedEnabled,
            activeColor: AppColors.primary,
            onChanged: (v) => setState(() => _schedEnabled = v),
          ),
          const SizedBox(height: 12),
          _cfgLabel('Working Days'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: List.generate(7, (i) {
              final selected = _schedDays[i];
              return FilterChip(
                label: Text(_dayLabels[i]),
                selected: selected,
                onSelected: (v) => setState(() => _schedDays[i] = v),
                selectedColor: AppColors.primary.withValues(alpha: 0.15),
                checkmarkColor: AppColors.primary,
                labelStyle: TextStyle(
                    fontSize: 12,
                    color: selected ? AppColors.primary : AppColors.textSecondary),
              );
            }),
          ),
          const SizedBox(height: 12),
          _cfgLabel('Start Time'),
          const SizedBox(height: 4),
          _schedTimeRow(
            value: _schedStartTime,
            onTap: () async {
              final initial = _schedStartTime != null
                  ? _parseSchedTime(_schedStartTime!)
                  : const TimeOfDay(hour: 9, minute: 0);
              final picked = await showTimePicker(context: context, initialTime: initial);
              if (picked != null && mounted) setState(() => _schedStartTime = _formatSchedTime(picked));
            },
          ),
          const SizedBox(height: 12),
          _cfgLabel('End Time'),
          const SizedBox(height: 4),
          _schedTimeRow(
            value: _schedEndTime,
            onTap: () async {
              final initial = _schedEndTime != null
                  ? _parseSchedTime(_schedEndTime!)
                  : const TimeOfDay(hour: 18, minute: 0);
              final picked = await showTimePicker(context: context, initialTime: initial);
              if (picked != null && mounted) setState(() => _schedEndTime = _formatSchedTime(picked));
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _cfgLabel('Interval Hours'),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _schedIntervalHours,
                    decoration: _cfgInputDeco('0'),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _cfgLabel('Interval Minutes'),
                  const SizedBox(height: 4),
                  TextField(
                    controller: _schedIntervalMinutes,
                    decoration: _cfgInputDeco('30'),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                ]),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _cfgLabel('Max Bookings per Slot'),
          const SizedBox(height: 4),
          TextField(
            controller: _schedMaxCtrl,
            decoration: _cfgInputDeco('e.g. 5'),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
          if (slots.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Preview: ${slots.take(5).join(', ')}${slots.length > 5 ? '  +${slots.length - 5} more' : ''}',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ],
          const SizedBox(height: 20),
          _cfgSaveRow('scheduling'),
        ],
      ),
    );
  }

  // â”€â”€ Surge tab â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  Widget _buildSurgeTab() {
    if (_configsLoading) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cfgLabel('Charge Name'),
          const SizedBox(height: 4),
          TextField(controller: _surgeNameCtrl, decoration: _cfgInputDeco('e.g. Surge Fee')),
          const SizedBox(height: 12),
          _cfgLabel('Surge Type'),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
              ),
              segments: const [
                ButtonSegment(
                  value: 'percentage',
                  label: Text('Percent (%)', overflow: TextOverflow.ellipsis),
                ),
                ButtonSegment(
                  value: 'fixed',
                  label: Text('Fixed (₹)', overflow: TextOverflow.ellipsis),
                ),
              ],
              selected: {_surgeType},
              onSelectionChanged: (s) => setState(() => _surgeType = s.first),
            ),
          ),
          const SizedBox(height: 12),
          _cfgLabel(_surgeType == 'percentage' ? 'Surge Rate (%)' : 'Fixed Amount (₹)'),
          const SizedBox(height: 4),
          TextField(
            controller: _surgeValueCtrl,
            decoration: _cfgInputDeco(_surgeType == 'percentage' ? 'e.g. 15' : 'e.g. 100'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          ),
          const SizedBox(height: 20),
          _cfgSaveRow('surge'),
        ],
      ),
    );
  }

  // ── Pricing tab ────────────────────────────────────────────────────────────

  Widget _buildPricingTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _pendingBanner(_pendingEditId != null),
          const SizedBox(height: 12),
          _cfgLabel('Minimum Order Amount (₹)'),
          const SizedBox(height: 4),
          TextField(
            controller: _minOrderCtrl,
            decoration: _cfgInputDeco('Leave blank for no minimum'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          ),
          const SizedBox(height: 6),
          const Text(
            'Customers cannot book this service if their cart total is below this amount.',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          if (_pricingError != null) ...[
            const SizedBox(height: 8),
            Text(_pricingError!, style: const TextStyle(fontSize: 12, color: AppColors.error)),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _pricingSaving ? null : _saveMinOrder,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                minimumSize: const Size(0, 44),
              ),
              child: _pricingSaving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Save'),
            ),
          ),
        ],
      ),
    );
  }

  // ── FAQs tab ───────────────────────────────────────────────────────────────

  Widget _buildFaqsTab() {
    if (_faqsLoading) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _pendingBanner(_pendingConfigIds.containsKey('faqs')),
          const SizedBox(height: 8),
          const Text(
            'Add questions and answers about your service. Changes require admin approval.',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 16),
          ..._faqs.asMap().entries.map((e) {
            final i = e.key;
            final faq = e.value;
            return _FaqRow(
              question: faq['question'] ?? '',
              answer: faq['answer'] ?? '',
              onEdit: (q, a) {
                setState(() => _faqs[i] = {'question': q, 'answer': a});
              },
              onDelete: () => setState(() => _faqs.removeAt(i)),
            );
          }),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => setState(() => _faqs.add({'question': '', 'answer': ''})),
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('Add FAQ'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.primary,
              side: const BorderSide(color: AppColors.primary),
              minimumSize: const Size(0, 40),
            ),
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
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                minimumSize: const Size(0, 44),
              ),
              child: _faqsSaving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Submit for Approval'),
            ),
          ),
        ],
      ),
    );
  }

  // ── AMC Plans tab ──────────────────────────────────────────────────────────

  Widget _buildAmcPlansTab() {
    if (_amcLoading) return const Center(child: CircularProgressIndicator());

    // Build maps: amc_plan_id → pending edit/delete row.
    // These are rendered inline on their live plan card, not as standalone cards.
    final pendingEdits = <String, Map<String, dynamic>>{};
    final pendingDeletes = <String, Map<String, dynamic>>{};
    for (final p in _amcProposals) {
      final rt = p['request_type'] as String? ?? '';
      final st = p['status'] as String? ?? '';
      if (st == 'pending') {
        final planId = (p['request_data'] as Map?)?['existing_plan_id'] as String?;
        if (planId != null) {
          if (rt == 'vcs_amc_plan_edit') pendingEdits[planId] = Map<String, dynamic>.from(p);
          if (rt == 'vcs_amc_plan_delete') pendingDeletes[planId] = Map<String, dynamic>.from(p);
        }
      }
    }

    // Only render vcs_amc_plan_new rows; edit/delete rows are shown inline.
    final visibleProposals = _amcProposals
        .where((p) {
          final rt = p['request_type'] as String? ?? '';
          return rt != 'vcs_amc_plan_edit' && rt != 'vcs_amc_plan_delete';
        })
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Propose AMC plans for this service. Each proposal requires admin approval before going live.',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 16),
          if (_amcError)
            const Text('Failed to load proposals.', style: TextStyle(fontSize: 13, color: AppColors.error))
          else if (visibleProposals.isEmpty)
            const Text('No AMC plans yet. Propose one below.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary))
          else
            ...visibleProposals.map((p) {
              final data = Map<String, dynamic>.from(p['request_data'] as Map? ?? {});
              final status = p['status'] as String? ?? 'pending';
              final name = data['plan_name'] as String? ?? '—';
              final duration = data['package_duration'] as String? ?? '';
              final price = data['price_per_visit'];
              final priceStr = price != null ? '₹${(price as num).toInt()}/visit' : '';
              final reason = p['rejection_reason'] as String?;

              // Pending edit/delete attached to this live plan.
              final amcPlanId = p['amc_plan_id'] as String?;
              final planDeleted = p['plan_deleted'] as bool? ?? false;
              final pendingEdit = amcPlanId != null ? pendingEdits[amcPlanId] : null;
              final pendingDelete = amcPlanId != null ? pendingDeletes[amcPlanId] : null;
              final pendingEditData = pendingEdit != null
                  ? Map<String, dynamic>.from(pendingEdit['request_data'] as Map? ?? {})
                  : null;
              final pendingEditPrice = pendingEditData?['price_per_visit'];
              final pendingEditPriceStr = pendingEditPrice != null
                  ? '₹${(pendingEditPrice as num).toInt()}/visit'
                  : '';

              final Color statusColor;
              final String statusLabel;
              if (planDeleted) {
                statusColor = AppColors.textSecondary;
                statusLabel = 'Deleted';
              } else {
                switch (status) {
                  case 'completed':
                    statusColor = AppColors.success;
                    statusLabel = 'Live';
                  case 'rejected':
                    statusColor = AppColors.error;
                    statusLabel = 'Rejected';
                  default:
                    statusColor = const Color(0xFFE65100);
                    statusLabel = 'Pending';
                }
              }

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: pendingDelete != null
                        ? AppColors.error.withAlpha(80)
                        : pendingEdit != null
                            ? const Color(0xFFE65100).withAlpha(80)
                            : AppColors.border,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          if (duration.isNotEmpty || priceStr.isNotEmpty)
                            Text(
                              [duration, priceStr].where((s) => s.isNotEmpty).join(' · '),
                              style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                            ),
                          if (pendingDelete != null)
                            const Padding(
                              padding: EdgeInsets.only(top: 3),
                              child: Text(
                                'Delete pending approval',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: AppColors.error,
                                    fontWeight: FontWeight.w500),
                              ),
                            )
                          else if (pendingEdit != null && pendingEditPriceStr.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                'Edit pending: → $pendingEditPriceStr',
                                style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFFE65100),
                                    fontWeight: FontWeight.w500),
                              ),
                            ),
                          if (reason != null && reason.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text('Reason: $reason',
                                  style: const TextStyle(fontSize: 11, color: AppColors.error)),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: statusColor.withAlpha(20),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(statusLabel,
                              style: TextStyle(fontSize: 10, color: statusColor, fontWeight: FontWeight.w600)),
                        ),
                        if (status == 'pending') ...[
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_rounded, size: 16),
                                color: AppColors.primary,
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(),
                                tooltip: 'Edit',
                                onPressed: () async {
                                  final result = await showDialog<Map<String, dynamic>>(
                                    context: context,
                                    builder: (_) => _AmcPlanProposalDialog(initialData: data),
                                  );
                                  if (result != null && mounted) {
                                    try {
                                      await _updateAmcProposal(p['id'] as String, result);
                                      if (mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(content: Text('AMC plan updated.')),
                                        );
                                      }
                                    } catch (e) {
                                      if (mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                              content: Text('Failed to update: $e'),
                                              backgroundColor: AppColors.error),
                                        );
                                      }
                                    }
                                  }
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded, size: 16),
                                color: AppColors.error,
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(),
                                tooltip: 'Cancel',
                                onPressed: () => _cancelAmcProposal(p['id'] as String),
                              ),
                            ],
                          ),
                        ],
                        if (status == 'completed' && !planDeleted) ...[
                          if (pendingDelete != null) ...[
                            IconButton(
                              icon: const Icon(Icons.close_rounded, size: 16),
                              color: AppColors.error,
                              padding: const EdgeInsets.all(4),
                              constraints: const BoxConstraints(),
                              tooltip: 'Cancel Delete',
                              onPressed: () => _cancelAmcProposal(pendingDelete['id'] as String),
                            ),
                          ] else if (pendingEdit != null) ...[
                            IconButton(
                              icon: const Icon(Icons.close_rounded, size: 16),
                              color: AppColors.error,
                              padding: const EdgeInsets.all(4),
                              constraints: const BoxConstraints(),
                              tooltip: 'Cancel Edit',
                              onPressed: () => _cancelAmcProposal(pendingEdit['id'] as String),
                            ),
                          ] else ...[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit_rounded, size: 16),
                                  color: AppColors.primary,
                                  padding: const EdgeInsets.all(4),
                                  constraints: const BoxConstraints(),
                                  tooltip: 'Edit',
                                  onPressed: () async {
                                    final editData = Map<String, dynamic>.from(data);
                                    if (amcPlanId != null) editData['existing_plan_id'] = amcPlanId;
                                    final result = await showDialog<Map<String, dynamic>>(
                                      context: context,
                                      builder: (_) => _AmcPlanProposalDialog(initialData: editData),
                                    );
                                    if (result != null && mounted) {
                                      try {
                                        await _submitAmcProposal(result);
                                        if (mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(
                                                content: Text('Edit submitted for admin approval.')),
                                          );
                                        }
                                      } catch (e) {
                                        if (mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                                content: Text('Failed to submit: $e'),
                                                backgroundColor: AppColors.error),
                                          );
                                        }
                                      }
                                    }
                                  },
                                ),
                                if (amcPlanId != null)
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                                    color: AppColors.error,
                                    padding: const EdgeInsets.all(4),
                                    constraints: const BoxConstraints(),
                                    tooltip: 'Delete',
                                    onPressed: () async {
                                      final confirm = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text('Delete AMC Plan'),
                                          content: const Text(
                                              'Submit a request to delete this plan? Admin approval is required.'),
                                          actions: [
                                            TextButton(
                                                onPressed: () => Navigator.of(ctx).pop(false),
                                                child: const Text('Cancel')),
                                            FilledButton(
                                              onPressed: () => Navigator.of(ctx).pop(true),
                                              style: FilledButton.styleFrom(
                                                  backgroundColor: AppColors.error),
                                              child: const Text('Submit Delete'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirm == true && mounted) {
                                        try {
                                          await _submitAmcDeletion(amcPlanId);
                                          if (mounted) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(
                                                  content: Text('Delete request submitted for admin approval.')),
                                            );
                                          }
                                        } catch (e) {
                                          if (mounted) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                  content: Text('Failed: $e'),
                                                  backgroundColor: AppColors.error),
                                            );
                                          }
                                        }
                                      }
                                    },
                                  ),
                              ],
                            ),
                          ],
                        ],
                        if (status == 'rejected')
                          IconButton(
                            icon: const Icon(Icons.edit_rounded, size: 16),
                            color: AppColors.primary,
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(),
                            tooltip: 'Edit',
                            onPressed: () async {
                              final result = await showDialog<Map<String, dynamic>>(
                                context: context,
                                builder: (_) => _AmcPlanProposalDialog(initialData: data),
                              );
                              if (result != null && mounted) {
                                try {
                                  await _submitAmcProposal(result);
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text('Edit submitted for admin approval.')),
                                    );
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content: Text('Failed to submit: $e'),
                                          backgroundColor: AppColors.error),
                                    );
                                  }
                                }
                              }
                            },
                          ),
                      ],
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
                  context: context,
                  builder: (_) => const _AmcPlanProposalDialog(),
                );
                if (result != null && mounted) {
                  try {
                    await _submitAmcProposal(result);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('AMC plan submitted for admin approval.')),
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Failed to submit: $e'), backgroundColor: AppColors.error),
                      );
                    }
                  }
                }
              },
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Propose AMC Plan'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
                side: const BorderSide(color: AppColors.primary),
                foregroundColor: AppColors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Coupons tab ───────────────────────────────────────────────────────────

  Widget _buildCouponsTab() {
    return _ServiceCouponsTab(serviceId: widget.serviceId);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AMC Plan proposal dialog
// ─────────────────────────────────────────────────────────────────────────────

class _AmcPlanProposalDialog extends StatefulWidget {
  const _AmcPlanProposalDialog({this.initialData});
  final Map<String, dynamic>? initialData;
  @override
  State<_AmcPlanProposalDialog> createState() => _AmcPlanProposalDialogState();
}

class _AmcPlanProposalDialogState extends State<_AmcPlanProposalDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _discountValueCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.initialData != null) {
      final d = widget.initialData!;
      _nameCtrl.text = (d['plan_name'] as String?) ?? '';
      if (d['price_per_visit'] != null) {
        _priceCtrl.text = (d['price_per_visit'] as num).toStringAsFixed(0);
      }
      _packageDuration = (d['package_duration'] as String?) ?? 'yearly';
      _serviceInterval = (d['service_interval'] as String?) ?? 'monthly';
      final dt = (d['discount_type'] as String?) ?? 'percentage';
      final dv = (d['discount_value'] as num?)?.toDouble() ?? 0.0;
      if (dv > 0 && (dt == 'percentage' || dt == 'fixed')) {
        _discountType = dt;
        _discountValueCtrl.text = dv.toStringAsFixed(0);
      }
    }
    _priceCtrl.addListener(() => setState(() {}));
    _discountValueCtrl.addListener(() => setState(() {}));
  }

  String _packageDuration = 'yearly';
  String _serviceInterval = 'monthly';
  String _discountType = 'none';
  bool _submitting = false;

  static const _packageDurations = {
    'monthly': 'Monthly (1 month)',
    'quarterly': 'Quarterly (3 months)',
    'half_yearly': 'Half-Yearly (6 months)',
    'yearly': 'Yearly (12 months)',
  };

  static const _serviceIntervals = {
    'weekly': 'Weekly',
    'bi_weekly': 'Bi-Weekly',
    'monthly': 'Monthly',
  };

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _discountValueCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final discountValue = double.tryParse(_discountValueCtrl.text.trim()) ?? 0.0;
    final result = <String, dynamic>{
      'plan_name': _nameCtrl.text.trim(),
      'package_duration': _packageDuration,
      'service_interval': _serviceInterval,
      'price_per_visit': double.parse(_priceCtrl.text.trim()),
      'discount_type': _discountType == 'none' ? 'percentage' : _discountType,
      'discount_value': _discountType == 'none' ? 0.0 : discountValue,
    };
    final existingPlanId = widget.initialData?['existing_plan_id'];
    if (existingPlanId != null) result['existing_plan_id'] = existingPlanId;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                          widget.initialData != null ? 'Edit AMC Plan' : 'Propose AMC Plan',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.of(context).pop(),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                const Text('Plan Name', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(hintText: 'e.g. Annual Chair Cleaning'),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                ),
                const SizedBox(height: 16),

                const Text('Package Duration', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: _packageDuration,
                  items: _packageDurations.entries
                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, style: const TextStyle(fontSize: 13))))
                      .toList(),
                  onChanged: (v) => setState(() => _packageDuration = v!),
                  decoration: const InputDecoration(),
                ),
                const SizedBox(height: 16),

                const Text('Service Interval', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: _serviceInterval,
                  items: _serviceIntervals.entries
                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, style: const TextStyle(fontSize: 13))))
                      .toList(),
                  onChanged: (v) => setState(() => _serviceInterval = v!),
                  decoration: const InputDecoration(),
                ),
                const SizedBox(height: 16),

                const Text('Price Per Visit (₹)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _priceCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(hintText: '0.00'),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return 'Required';
                    if (double.tryParse(v.trim()) == null) return 'Invalid number';
                    return null;
                  },
                ),
                const SizedBox(height: 16),

                const Text('Discount (Optional)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<String>(
                        value: _discountType,
                        items: const [
                          DropdownMenuItem(value: 'none', child: Text('None', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'percentage', child: Text('Percentage %', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'fixed', child: Text('Fixed ₹', style: TextStyle(fontSize: 13))),
                        ],
                        onChanged: (v) => setState(() => _discountType = v!),
                        decoration: const InputDecoration(),
                      ),
                    ),
                    if (_discountType != 'none') ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _discountValueCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(hintText: '0'),
                          validator: (v) {
                            if (_discountType == 'none') return null;
                            if (v == null || v.trim().isEmpty) return 'Required';
                            if (double.tryParse(v.trim()) == null) return 'Invalid';
                            return null;
                          },
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 24),

                // ── Pricing Preview ──────────────────────────────────────────
                Builder(builder: (context) {
                  final price = double.tryParse(_priceCtrl.text.trim()) ?? 0;
                  final discountVal = double.tryParse(_discountValueCtrl.text.trim()) ?? 0;
                  final pkgDays = switch (_packageDuration) {
                    'monthly'     => 30,
                    'quarterly'   => 91,
                    'half_yearly' => 182,
                    'yearly'      => 365,
                    _             => 30,
                  };
                  final intDays = switch (_serviceInterval) {
                    'weekly'    => 7,
                    'bi_weekly' => 14,
                    'monthly'   => 30,
                    _           => 30,
                  };
                  final visits = intDays > 0
                      ? (pkgDays / intDays).floor().clamp(1, 9999)
                      : 1;
                  final original = price * visits;
                  final discountAmt = _discountType == 'percentage'
                      ? original * discountVal / 100
                      : (_discountType == 'fixed' ? discountVal : 0.0);
                  final finalPrice = (original - discountAmt).clamp(0.0, double.infinity);

                  final durationLabel = switch (_packageDuration) {
                    'monthly'     => 'Monthly',
                    'quarterly'   => 'Quarterly',
                    'half_yearly' => 'Half-Yearly',
                    'yearly'      => 'Yearly',
                    _             => 'Custom',
                  };
                  final intervalLabel = switch (_serviceInterval) {
                    'weekly'    => 'Weekly',
                    'bi_weekly' => 'Bi-Weekly',
                    'monthly'   => 'Monthly',
                    _           => 'Monthly',
                  };

                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withAlpha(10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.primary.withAlpha(40)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.calculate_rounded, size: 14, color: AppColors.primary),
                            const SizedBox(width: 6),
                            const Text('Pricing Preview',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primary)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _AmcPreviewRow('Package Duration', durationLabel),
                        _AmcPreviewRow('Service Interval', intervalLabel),
                        _AmcPreviewRow('Number of Visits', '$visits visit${visits == 1 ? '' : 's'}'),
                        const Divider(height: 14),
                        _AmcPreviewRow('Price Per Visit', '₹${price.toStringAsFixed(0)}'),
                        _AmcPreviewRow('Original Total', '₹${original.toStringAsFixed(0)}'),
                        if (discountAmt > 0)
                          _AmcPreviewRow('Discount', '- ₹${discountAmt.toStringAsFixed(0)}',
                              color: AppColors.error),
                        const Divider(height: 14),
                        _AmcPreviewRow('Final AMC Price', '₹${finalPrice.toStringAsFixed(0)}',
                            bold: true, color: AppColors.success),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 20),

                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _submitting ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      minimumSize: const Size(0, 44),
                    ),
                    child: Text(widget.initialData != null ? 'Save Changes' : 'Submit for Approval'),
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

// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
// Section header
// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

class _AmcPreviewRow extends StatelessWidget {
  const _AmcPreviewRow(this.label, this.value, {this.bold = false, this.color});
  final String label;
  final String value;
  final bool bold;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? AppColors.textPrimary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: 12,
                  color: bold ? effectiveColor : AppColors.textSecondary)),
          Text(value,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                  color: effectiveColor)),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.label,
    required this.color,
  });
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary),
        ),
      ],
    );
  }
}

// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
// Editable text list
// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

class _EditableItemList extends StatefulWidget {
  const _EditableItemList({
    required this.items,
    required this.onChanged,
    required this.addLabel,
    required this.vendorId,
  });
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
  void initState() {
    super.initState();
    _items = List.from(widget.items);
  }

  @override
  void didUpdateWidget(_EditableItemList old) {
    super.didUpdateWidget(old);
    if (old.items != widget.items) _items = List.from(widget.items);
  }

  void _delete(int i) {
    setState(() => _items.removeAt(i));
    widget.onChanged(List.from(_items));
  }

  void _openAdd() {
    final ctrl = TextEditingController();
    String? imgUrl;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: SizedBox(
            width: 400,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Add Item',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Item name *',
                      isDense: true,
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ImageUploadField(
                    label: 'Image (optional)',
                    url: imgUrl ?? '',
                    vendorId: widget.vendorId,
                    onChanged: (url) => setDlg(() => imgUrl = url),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 4),
                      FilledButton(
                        style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact),
                        onPressed: () {
                          final v = ctrl.text.trim();
                          if (v.isEmpty) return;
                          setState(() => _items.add({
                                'name': v,
                                'image_url': (imgUrl?.isEmpty ?? true) ? null : imgUrl,
                              }));
                          widget.onChanged(List.from(_items));
                          Navigator.of(ctx).pop();
                        },
                        child: const Text('Add',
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
  }

  void _openEdit(int i) {
    final item = _items[i];
    final ctrl = TextEditingController(text: item['name'] as String? ?? '');
    String? imgUrl = item['image_url'] as String?;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: SizedBox(
            width: 400,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Edit Item',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Item name *',
                      isDense: true,
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ImageUploadField(
                    label: 'Image (optional)',
                    url: imgUrl ?? '',
                    vendorId: widget.vendorId,
                    onChanged: (url) => setDlg(() => imgUrl = url),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 4),
                      FilledButton(
                        style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact),
                        onPressed: () {
                          final v = ctrl.text.trim();
                          if (v.isEmpty) return;
                          setState(() => _items[i] = {
                                'name': v,
                                'image_url': (imgUrl?.isEmpty ?? true) ? null : imgUrl,
                              });
                          widget.onChanged(List.from(_items));
                          Navigator.of(ctx).pop();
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
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_items.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('No items yet.',
                style: TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
          ),
        if (_items.isNotEmpty)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: _items.length,
            onReorder: (oldIdx, newIdx) {
              if (newIdx > oldIdx) newIdx--;
              setState(() {
                final item = _items.removeAt(oldIdx);
                _items.insert(newIdx, item);
              });
              widget.onChanged(List.from(_items));
            },
            proxyDecorator: (child, _, _) => Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(6),
                child: child),
            itemBuilder: (_, i) {
              final item = _items[i];
              final name = item['name'] as String? ?? '';
              final imgUrl = item['image_url'] as String?;
              final hasImage = imgUrl != null && imgUrl.isNotEmpty;
              return Container(
                key: ValueKey('item_$i'),
                margin: const EdgeInsets.only(bottom: 4),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    ReorderableDragStartListener(
                      index: i,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Icon(Icons.drag_handle_rounded,
                            size: 16, color: AppColors.textSecondary),
                      ),
                    ),
                    if (hasImage)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Image.network(imgUrl!, width: 32, height: 32,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const SizedBox(width: 32, height: 32)),
                        ),
                      ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(name,
                            style: const TextStyle(fontSize: 13)),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined,
                          size: 14, color: AppColors.textSecondary),
                      onPressed: () => _openEdit(i),
                      tooltip: 'Edit',
                      padding: const EdgeInsets.all(8),
                      constraints: const BoxConstraints(),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded,
                          size: 14, color: AppColors.error),
                      onPressed: () => _delete(i),
                      tooltip: 'Remove',
                      padding: const EdgeInsets.all(8),
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              );
            },
          ),
        TextButton.icon(
          onPressed: _openAdd,
          icon: const Icon(Icons.add_rounded, size: 14),
          label: Text(widget.addLabel, style: const TextStyle(fontSize: 12)),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.accent,
            padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
          ),
        ),
      ],
    );
  }
}

// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
// Before & After image pair editor
// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

class _BeforeAfterEditor extends StatefulWidget {
  const _BeforeAfterEditor({
    required this.pairs,
    required this.vendorId,
    required this.onChanged,
  });
  final List<Map<String, String>> pairs;
  final String vendorId;
  final ValueChanged<List<Map<String, String>>> onChanged;

  @override
  State<_BeforeAfterEditor> createState() => _BeforeAfterEditorState();
}

class _BeforeAfterEditorState extends State<_BeforeAfterEditor> {
  late List<Map<String, String>> _pairs;

  @override
  void initState() {
    super.initState();
    _pairs = widget.pairs.map((p) => Map<String, String>.from(p)).toList();
  }

  @override
  void didUpdateWidget(_BeforeAfterEditor old) {
    super.didUpdateWidget(old);
    if (old.pairs != widget.pairs) {
      _pairs =
          widget.pairs.map((p) => Map<String, String>.from(p)).toList();
    }
  }

  void _addPair() {
    setState(() => _pairs.add({'before_url': '', 'after_url': ''}));
    widget.onChanged(List.from(_pairs));
  }

  void _deletePair(int i) {
    setState(() => _pairs.removeAt(i));
    widget.onChanged(List.from(_pairs));
  }

  void _setUrl(int i, String key, String url) {
    setState(() => _pairs[i] = Map.from(_pairs[i])..[key] = url);
    widget.onChanged(List.from(_pairs));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_pairs.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('No pairs yet.',
                style: TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
          ),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: _pairs.length,
          onReorder: (oldIdx, newIdx) {
            if (newIdx > oldIdx) newIdx--;
            setState(() {
              final pair = _pairs.removeAt(oldIdx);
              _pairs.insert(newIdx, pair);
            });
            widget.onChanged(List.from(_pairs));
          },
          proxyDecorator: (child, _, _) => Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(8),
              child: child),
          itemBuilder: (_, i) {
            final pair = _pairs[i];
            return Container(
              key: ValueKey('pair_$i'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ReorderableDragStartListener(
                        index: i,
                        child: const Icon(Icons.drag_handle_rounded,
                            size: 16, color: AppColors.textSecondary),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Pair ${i + 1}',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close_rounded,
                            size: 14, color: AppColors.error),
                        onPressed: () => _deletePair(i),
                        tooltip: 'Remove pair',
                        padding: const EdgeInsets.all(4),
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _ImageUploadField(
                          label: 'Before',
                          url: pair['before_url'] ?? '',
                          vendorId: widget.vendorId,
                          onChanged: (url) => _setUrl(i, 'before_url', url),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _ImageUploadField(
                          label: 'After',
                          url: pair['after_url'] ?? '',
                          vendorId: widget.vendorId,
                          onChanged: (url) => _setUrl(i, 'after_url', url),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        TextButton.icon(
          onPressed: _addPair,
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 14),
          label: const Text('Add Before/After Pair',
              style: TextStyle(fontSize: 12)),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.accent,
            padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
          ),
        ),
      ],
    );
  }
}

// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
// Image upload field
// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

const _kVendorContentBucket = 'vendor-requests';

class _ImageUploadField extends StatefulWidget {
  const _ImageUploadField({
    required this.label,
    required this.url,
    required this.vendorId,
    required this.onChanged,
  });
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
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: true,
    );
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
    final path =
        '${widget.vendorId}/content/$ts.${file.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')}';
    setState(() => _uploading = true);
    try {
      final mime = const {
            'jpg': 'image/jpeg',
            'jpeg': 'image/jpeg',
            'png': 'image/png',
            'gif': 'image/gif',
            'webp': 'image/webp',
          }[ext] ??
          'image/jpeg';
      await Supabase.instance.client.storage
          .from(_kVendorContentBucket)
          .uploadBinary(path, bytes,
              fileOptions: FileOptions(contentType: mime, upsert: true));
      final url = Supabase.instance.client.storage
          .from(_kVendorContentBucket)
          .getPublicUrl(path);
      if (mounted) {
        setState(() => _uploading = false);
        widget.onChanged(url);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Upload failed: $e'),
          backgroundColor: AppColors.error,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = widget.url.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary),
        ),
        const SizedBox(height: 6),
        if (hasImage)
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.network(
                  widget.url,
                  height: 90,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    height: 90,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.broken_image_outlined,
                        color: AppColors.textSecondary),
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: GestureDetector(
                  onTap: () => widget.onChanged(''),
                  child: Container(
                    decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.all(4),
                    child: const Icon(Icons.close_rounded,
                        size: 12, color: Colors.white),
                  ),
                ),
              ),
              Positioned(
                bottom: 4,
                right: 4,
                child: GestureDetector(
                  onTap: _uploading ? null : _pick,
                  child: Container(
                    decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.all(4),
                    child: const Icon(Icons.edit_rounded,
                        size: 12, color: Colors.white),
                  ),
                ),
              ),
            ],
          )
        else
          GestureDetector(
            onTap: _uploading ? null : _pick,
            child: Container(
              height: 90,
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.border),
              ),
              child: _uploading
                  ? const Center(
                      child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.accent)))
                  : const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.upload_rounded,
                            size: 20, color: AppColors.textSecondary),
                        SizedBox(height: 4),
                        Text('Upload',
                            style: TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary)),
                      ],
                    ),
            ),
          ),
      ],
    );
  }
}

// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
// Attribute row
// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

class _AttributeRow extends StatelessWidget {
  const _AttributeRow({
    required this.attr,
    required this.onEdit,
    required this.onDelete,
    this.pendingPrice,
    this.onRequestPriceChange,
  });
  final _Attr attr;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final double? pendingPrice;
  final VoidCallback? onRequestPriceChange;

  @override
  Widget build(BuildContext context) {
    final price =
        attr.options.isNotEmpty ? attr.options.first.priceAdjustment : 0.0;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                Text(
                  attr.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: AppColors.textPrimary,
                  ),
                ),
                if (price > 0) ...[
                  const SizedBox(height: 2),
                  Text(
                    '₹${price.toStringAsFixed(0)}',
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                ],
                if (pendingPrice != null) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.orange.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                          color: Colors.orange.withValues(alpha: 0.5)),
                    ),
                    child: Text(
                      '₹${pendingPrice!.toStringAsFixed(0)} pending approval',
                      style: const TextStyle(
                          fontSize: 11, color: Colors.orange),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (onRequestPriceChange != null)
            IconButton(
              icon: const Icon(Icons.price_change_outlined, size: 15),
              tooltip: 'Request price change',
              color: AppColors.textSecondary,
              onPressed: onRequestPriceChange,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 15),
            tooltip: 'Edit entry',
            color: AppColors.textSecondary,
            onPressed: onEdit,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 15),
            tooltip: 'Delete entry',
            color: AppColors.error,
            onPressed: onDelete,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
        ],
      ),
    );
  }
}

// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
// Attribute form dialog (Add / Edit entry)
// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

class _AttrFormDialog extends StatefulWidget {
  const _AttrFormDialog({
    this.existing,
    required this.serviceName,
    required this.onSave,
  });
  final _Attr? existing;
  final String serviceName;
  final Future<void> Function({
    required String name,
    required double price,
    required String discountType,
    required double discountValue,
  }) onSave;

  @override
  State<_AttrFormDialog> createState() => _AttrFormDialogState();
}

class _AttrFormDialogState extends State<_AttrFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _price;
  late final TextEditingController _discountValue;
  String _discountType = 'percentage';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    final firstOpt = e?.options.isNotEmpty == true ? e!.options.first : null;
    _price = TextEditingController(
        text: (firstOpt?.priceAdjustment ?? 0) == 0
            ? ''
            : firstOpt!.priceAdjustment.toStringAsFixed(0));
    _discountType = firstOpt?.discountType ?? 'percentage';
    _discountValue = TextEditingController(
        text: (firstOpt?.discountValue ?? 0) > 0
            ? firstOpt!.discountValue.toStringAsFixed(0)
            : '');
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _discountValue.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(
        name: _name.text.trim(),
        price: double.tryParse(_price.text.trim()) ?? 0.0,
        discountType: _discountType,
        discountValue: double.tryParse(_discountValue.text.trim()) ?? 0.0,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Error: $e'),
          backgroundColor: AppColors.error,
        ));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _inputDeco(String hint) => InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  Icon(
                    isEdit
                        ? Icons.edit_rounded
                        : Icons.add_circle_outline_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isEdit ? 'Edit Entry' : 'Add Entry',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded,
                        color: Colors.white70),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),

            // Form
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(
                    MediaQuery.sizeOf(context).width < 460 ? 16 : 24),
                child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Service label
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.primary
                            .withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: AppColors.primary
                                .withValues(alpha: 0.18)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                              Icons.miscellaneous_services_rounded,
                              size: 16,
                              color: AppColors.primary),
                          const SizedBox(width: 8),
                          const Text('Service:',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w500)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              widget.serviceName,
                              style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Icon(Icons.lock_outline,
                              size: 13,
                              color: AppColors.textSecondary),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    TextFormField(
                      controller: _name,
                      decoration: _inputDeco('e.g. 2 ACs').copyWith(
                          labelText: 'Name *'),
                      textCapitalization: TextCapitalization.words,
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'Required' : null,
                    ),
                    const SizedBox(height: 16),

                    TextFormField(
                      controller: _price,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                            RegExp(r'^\d*\.?\d{0,2}')),
                      ],
                      decoration: _inputDeco('e.g. 2000').copyWith(
                        labelText: 'Price (₹) *',
                        prefixText: '₹ ',
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return 'Required';
                        if (double.tryParse(v.trim()) == null) {
                          return 'Enter a valid number';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 20),

                    // Discount
                    const Text(
                      'DISCOUNT (OPTIONAL)',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                          letterSpacing: 0.8),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          height: 44,
                          child: ToggleButtons(
                          isSelected: [
                            _discountType == 'percentage',
                            _discountType == 'flat',
                          ],
                          onPressed: (i) => setState(() =>
                              _discountType =
                                  i == 0 ? 'percentage' : 'flat'),
                          borderRadius: BorderRadius.circular(8),
                          selectedColor: Colors.white,
                          fillColor: AppColors.primary,
                          textStyle: const TextStyle(fontSize: 13),
                          constraints: const BoxConstraints(
                              minWidth: 48, minHeight: 44, maxHeight: 44),
                          children: const [
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: 10),
                              child: Text('%'),
                            ),
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: 10),
                              child: Text('₹'),
                            ),
                          ],
                        ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: TextFormField(
                              controller: _discountValue,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                    RegExp(r'^\d*\.?\d{0,2}')),
                              ],
                              decoration: _inputDeco(
                                _discountType == 'percentage'
                                    ? 'Discount %'
                                    : 'Discount ₹',
                              ).copyWith(
                                prefixText: _discountType == 'percentage'
                                    ? null
                                    : '₹ ',
                                suffixText: _discountType == 'percentage'
                                    ? '%'
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            ),

            // Footer
            Container(
              padding: EdgeInsets.fromLTRB(
                  MediaQuery.sizeOf(context).width < 460 ? 16 : 24,
                  12,
                  MediaQuery.sizeOf(context).width < 460 ? 16 : 24,
                  16),
              decoration: const BoxDecoration(
                border: Border(
                    top: BorderSide(color: AppColors.border)),
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(0, 44),
                    ),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(0, 44),
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : Text(isEdit ? 'Save Changes' : 'Add Entry'),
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

// ═══════════════════════════════════════════════════════════════════════════
// Add-on row
// ═══════════════════════════════════════════════════════════════════════════

class _AddonRow extends StatelessWidget {
  const _AddonRow({
    required this.addon,
    required this.onEdit,
    required this.onDelete,
  });
  final _VendorAddon addon;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                Text(
                  addon.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      '₹${addon.price.toStringAsFixed(0)}',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textSecondary),
                    ),
                    if (addon.discountType != 'none' && addon.discountValue > 0) ...[
                      const SizedBox(width: 6),
                      Text(
                        addon.discountType == 'percentage'
                            ? '${addon.discountValue.toStringAsFixed(0)}% off'
                            : '₹${addon.discountValue.toStringAsFixed(0)} off',
                        style: const TextStyle(
                            fontSize: 11, color: AppColors.success),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 15),
            tooltip: 'Edit add-on',
            color: AppColors.textSecondary,
            onPressed: onEdit,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 15),
            tooltip: 'Delete add-on',
            color: AppColors.error,
            onPressed: onDelete,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Add-on form dialog
// ═══════════════════════════════════════════════════════════════════════════

class _AddonFormDialog extends StatefulWidget {
  const _AddonFormDialog({
    this.existing,
    required this.serviceName,
    required this.onSave,
  });
  final _VendorAddon? existing;
  final String serviceName;
  final Future<void> Function({
    required String name,
    String? description,
    required double price,
    required String discountType,
    required double discountValue,
  }) onSave;

  @override
  State<_AddonFormDialog> createState() => _AddonFormDialogState();
}

class _AddonFormDialogState extends State<_AddonFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _price;
  late final TextEditingController _discountValue;
  String _discountType = 'none';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _description = TextEditingController(text: e?.description ?? '');
    _price = TextEditingController(
        text: e != null && e.price > 0 ? e.price.toStringAsFixed(0) : '');
    _discountType = e?.discountType ?? 'none';
    _discountValue = TextEditingController(
        text: e != null && e.discountValue > 0
            ? e.discountValue.toStringAsFixed(0)
            : '');
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _price.dispose();
    _discountValue.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(
        name: _name.text.trim(),
        description: _description.text.trim().isEmpty
            ? null
            : _description.text.trim(),
        price: double.tryParse(_price.text.trim()) ?? 0.0,
        discountType: _discountType,
        discountValue: double.tryParse(_discountValue.text.trim()) ?? 0.0,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Error: $e'),
          backgroundColor: AppColors.error,
        ));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _inputDeco(String hint) => InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  Icon(
                    isEdit
                        ? Icons.edit_rounded
                        : Icons.add_circle_outline_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isEdit ? 'Edit Add-on' : 'Add Add-on',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(
                    MediaQuery.sizeOf(context).width < 460 ? 16 : 24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextFormField(
                        controller: _name,
                        decoration:
                            _inputDeco('e.g. Deep Clean').copyWith(labelText: 'Name *'),
                        textCapitalization: TextCapitalization.words,
                        validator: (v) =>
                            v == null || v.trim().isEmpty ? 'Required' : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _description,
                        maxLines: 2,
                        decoration: _inputDeco('Optional description').copyWith(
                          labelText: 'Description',
                          alignLabelWithHint: true,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _price,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                              RegExp(r'^\d*\.?\d{0,2}')),
                        ],
                        decoration: _inputDeco('e.g. 500').copyWith(
                          labelText: 'Price (₹) *',
                          prefixText: '₹ ',
                        ),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return 'Required';
                          if (double.tryParse(v.trim()) == null) {
                            return 'Enter a valid number';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'DISCOUNT (OPTIONAL)',
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                            letterSpacing: 0.8),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            height: 44,
                            child: ToggleButtons(
                              isSelected: [
                                _discountType == 'none',
                                _discountType == 'percentage',
                                _discountType == 'fixed',
                              ],
                              onPressed: (i) => setState(() => _discountType =
                                  i == 0 ? 'none' : i == 1 ? 'percentage' : 'fixed'),
                              borderRadius: BorderRadius.circular(8),
                              selectedColor: Colors.white,
                              fillColor: AppColors.primary,
                              textStyle: const TextStyle(fontSize: 12),
                              constraints: const BoxConstraints(
                                  minWidth: 48, minHeight: 44, maxHeight: 44),
                              children: const [
                                Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 8),
                                  child: Text('None'),
                                ),
                                Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 8),
                                  child: Text('%'),
                                ),
                                Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 8),
                                  child: Text('₹'),
                                ),
                              ],
                            ),
                          ),
                          if (_discountType != 'none')
                            SizedBox(
                              width: MediaQuery.sizeOf(context).width < 460
                                  ? double.infinity
                                  : 180,
                              height: 44,
                              child: TextFormField(
                                controller: _discountValue,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                inputFormatters: [
                                  FilteringTextInputFormatter.allow(
                                      RegExp(r'^\d*\.?\d{0,2}')),
                                ],
                                decoration: _inputDeco(
                                  _discountType == 'percentage'
                                      ? 'Discount %'
                                      : 'Discount ₹',
                                ).copyWith(
                                  prefixText:
                                      _discountType == 'percentage' ? null : '₹ ',
                                  suffixText:
                                      _discountType == 'percentage' ? '%' : null,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Container(
              padding: EdgeInsets.fromLTRB(
                  MediaQuery.sizeOf(context).width < 460 ? 16 : 24,
                  12,
                  MediaQuery.sizeOf(context).width < 460 ? 16 : 24,
                  16),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(0, 44),
                    ),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(0, 44),
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : Text(isEdit ? 'Save Changes' : 'Add Add-on'),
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

// ═══════════════════════════════════════════════════════════════════════════════
// FAQ row editor — inline question + answer fields with delete button
// ═══════════════════════════════════════════════════════════════════════════════

class _FaqRow extends StatefulWidget {
  const _FaqRow({
    required this.question,
    required this.answer,
    required this.onEdit,
    required this.onDelete,
  });

  final String question;
  final String answer;
  final void Function(String q, String a) onEdit;
  final VoidCallback onDelete;

  @override
  State<_FaqRow> createState() => _FaqRowState();
}

class _FaqRowState extends State<_FaqRow> {
  late final TextEditingController _qCtrl;
  late final TextEditingController _aCtrl;

  @override
  void initState() {
    super.initState();
    _qCtrl = TextEditingController(text: widget.question);
    _aCtrl = TextEditingController(text: widget.answer);
  }

  @override
  void dispose() {
    _qCtrl.dispose();
    _aCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Question', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
              ),
              GestureDetector(
                onTap: widget.onDelete,
                child: const Icon(Icons.delete_outline_rounded, size: 16, color: AppColors.error),
              ),
            ],
          ),
          const SizedBox(height: 4),
          TextField(
            controller: _qCtrl,
            onChanged: (v) => widget.onEdit(v, _aCtrl.text),
            decoration: InputDecoration(
              hintText: 'e.g. How long does it take?',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppColors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppColors.border),
              ),
            ),
            maxLines: 2,
            minLines: 1,
          ),
          const SizedBox(height: 8),
          const Text('Answer', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
          const SizedBox(height: 4),
          TextField(
            controller: _aCtrl,
            onChanged: (v) => widget.onEdit(_qCtrl.text, v),
            decoration: InputDecoration(
              hintText: 'Your answer...',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppColors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppColors.border),
              ),
            ),
            maxLines: 4,
            minLines: 2,
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Service coupons tab (embedded in VendorServiceConfigDialog)
// ─────────────────────────────────────────────────────────────────────────────

class _ServiceCouponsTab extends ConsumerWidget {
  final String serviceId;

  const _ServiceCouponsTab({required this.serviceId});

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
          customerEligibility:
              result['customer_eligibility'] as String? ?? 'all_customers',
          maxOrderWiseLimit: result['max_order_wise_limit'] as int?,
          selectedCustomerIds:
              (result['selected_customer_ids'] as List?)?.cast<String>() ?? [],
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
          customerEligibility:
              result['customer_eligibility'] as String? ?? 'all_customers',
          maxOrderWiseLimit: result['max_order_wise_limit'] as int?,
          selectedCustomerIds:
              (result['selected_customer_ids'] as List?)?.cast<String>() ?? [],
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.error,
        ));
      }
    }
  }

  Future<void> _confirmDelete(
      BuildContext context, WidgetRef ref, VendorCouponModel coupon) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Coupon'),
        content:
            Text('Delete coupon "${coupon.code}"? This cannot be undone.'),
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.error,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final couponsAsync = ref.watch(vendorCouponsProvider);

    return Stack(
      children: [
        couponsAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Failed to load coupons',
                    style: TextStyle(color: AppColors.textSecondary)),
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
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.discount_outlined,
                          size: 48, color: AppColors.textHint),
                      const SizedBox(height: 10),
                      Text('No coupons yet',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(color: AppColors.textSecondary)),
                      const SizedBox(height: 4),
                      Text(
                        'Coupons you create apply to all your VCS services.',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: AppColors.textHint),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
                  itemCount: coupons.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final c = coupons[i];
                    return _CouponMiniTile(
                      coupon: c,
                      onEdit: () => _openForm(context, ref, existing: c),
                      onDelete: () => _confirmDelete(context, ref, c),
                    );
                  },
                ),
        ),
        Positioned(
          bottom: 16,
          right: 16,
          child: FloatingActionButton.extended(
            heroTag: 'coupons_tab_fab',
            onPressed: () => _openForm(context, ref),
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.add, size: 20),
            label: const Text('New Coupon'),
          ),
        ),
      ],
    );
  }
}

class _CouponMiniTile extends StatelessWidget {
  final VendorCouponModel coupon;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _CouponMiniTile({
    required this.coupon,
    required this.onEdit,
    required this.onDelete,
  });

  Color _statusColor(String s) => switch (s) {
        'Active' => AppColors.success,
        'Scheduled' => AppColors.info,
        'Exhausted' => AppColors.warning,
        _ => AppColors.textHint,
      };

  @override
  Widget build(BuildContext context) {
    final status = coupon.statusLabel;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: AppColors.border),
      ),
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        coupon.code,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          letterSpacing: 1,
                          fontFamily: 'monospace',
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color:
                              _statusColor(status).withOpacity(0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          status,
                          style: TextStyle(
                              fontSize: 9.5,
                              color: _statusColor(status),
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    coupon.discountLabel,
                    style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.accent,
                        fontWeight: FontWeight.w600),
                  ),
                  if (coupon.minOrderAmount != null)
                    Text(
                      'Min ₹${coupon.minOrderAmount!.toStringAsFixed(0)}',
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.textSecondary),
                    ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 18),
              onPressed: onEdit,
              color: AppColors.textSecondary,
              visualDensity: VisualDensity.compact,
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 18),
              onPressed: onDelete,
              color: AppColors.error,
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}
