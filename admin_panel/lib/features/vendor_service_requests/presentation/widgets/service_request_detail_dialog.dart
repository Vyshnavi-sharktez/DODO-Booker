import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../service_faqs/presentation/widgets/custom_service_faqs_dialog.dart';
import '../../application/providers/vendor_service_requests_providers.dart';
import '../../domain/models/vendor_service_request.dart';

class ServiceRequestDetailDialog extends ConsumerStatefulWidget {
  const ServiceRequestDetailDialog({super.key, required this.request});

  final VendorServiceRequest request;

  @override
  ConsumerState<ServiceRequestDetailDialog> createState() =>
      _ServiceRequestDetailDialogState();
}

class _ServiceRequestDetailDialogState
    extends ConsumerState<ServiceRequestDetailDialog> {
  bool _showRejectForm = false;
  bool _busy = false;
  final _reasonCtrl = TextEditingController();

  List<Map<String, dynamic>>? _attrs; // null = loading, list = loaded
  List<Map<String, dynamic>>? _addons; // null = loading, list = loaded

  // edit_service diff state
  VendorServiceRequest? _liveParent;
  bool _parentLoading = false;
  Set<String> _changedSections = {};
  int? _proposalAttrCount;
  int? _liveAttrCount;
  List<Map<String, dynamic>> _proposalAttrsList = const [];
  List<Map<String, dynamic>> _liveAttrsList = const [];
  int? _proposalAddonCount;
  int? _liveAddonCount;
  List<Map<String, dynamic>> _proposalAddonsList = const [];
  List<Map<String, dynamic>> _liveAddonsList = const [];

  // vcs_amc_plan_edit diff state
  Map<String, dynamic>? _liveAmcPlan;
  bool _liveAmcPlanLoading = false;

  @override
  void initState() {
    super.initState();
    if (widget.request.isNewService) {
      _loadAttrs();
      _loadAddons();
    }
    if (widget.request.isEditService) _loadParent();
    if (widget.request.isVcsAmcPlanEdit || widget.request.isVcsAmcPlanDelete) _loadLiveAmcPlan();
  }

  // ── Slot config accept ────────────────────────────────────────────────────
  Future<void> _slotConfigAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .acceptSlotConfig(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── InstaHelp accept ──────────────────────────────────────────────────────
  Future<void> _instaHelpAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .acceptInstaHelp(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadAttrs() async {
    try {
      final data = await Supabase.instance.client
          .from('service_attributes')
          .select('name, service_attribute_options(option_name, price_adjustment, discount_type, discount_value)')
          .eq('custom_service_id', widget.request.id)
          .order('name', ascending: true);
      if (mounted) {
        setState(() => _attrs = List<Map<String, dynamic>>.from(data as List));
      }
    } catch (_) {
      if (mounted) setState(() => _attrs = []);
    }
  }

  Future<void> _loadAddons() async {
    try {
      final data = await Supabase.instance.client
          .from('vendor_service_addons')
          .select('name, description, price, discount_type, discount_value, is_active')
          .eq('custom_service_id', widget.request.id)
          .order('sort_order', ascending: true);
      if (mounted) {
        setState(() => _addons = List<Map<String, dynamic>>.from(data as List));
      }
    } catch (_) {
      if (mounted) setState(() => _addons = []);
    }
  }

  static bool _attrsListEq(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b,
  ) {
    if (a.length != b.length) return false;
    String sig(Map<String, dynamic> m) {
      final opts = (m['service_attribute_options'] as List<dynamic>? ?? [])
          .map((o) {
        final om = o as Map<String, dynamic>;
        final oname = (om['option_name'] ?? '').toString().trim();
        final p = ((om['price_adjustment'] as num?)?.toDouble() ?? 0)
            .toStringAsFixed(2);
        final dt = (om['discount_type'] ?? 'none').toString();
        final dv = ((om['discount_value'] as num?)?.toDouble() ?? 0)
            .toStringAsFixed(2);
        return '$oname:$p:$dt:$dv';
      }).toList()
        ..sort();
      return '${(m['name'] ?? '').toString().trim()}|${opts.join(',')}';
    }

    final sa = a.map(sig).toList()..sort();
    final sb = b.map(sig).toList()..sort();
    for (int i = 0; i < sa.length; i++) {
      if (sa[i] != sb[i]) return false;
    }
    return true;
  }

  static bool _addonsListEq(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b,
  ) {
    if (a.length != b.length) return false;
    String sig(Map<String, dynamic> m) {
      final name = (m['name'] ?? '').toString().trim();
      final desc = (m['description'] ?? '').toString().trim();
      final p = ((m['price'] as num?)?.toDouble() ?? 0).toStringAsFixed(2);
      final dt = (m['discount_type'] ?? 'none').toString();
      final dv =
          ((m['discount_value'] as num?)?.toDouble() ?? 0).toStringAsFixed(2);
      final act = (m['is_active'] as bool? ?? true) ? '1' : '0';
      return '$name|$desc|$p|$dt|$dv|$act';
    }

    final sa = a.map(sig).toList()..sort();
    final sb = b.map(sig).toList()..sort();
    for (int i = 0; i < sa.length; i++) {
      if (sa[i] != sb[i]) return false;
    }
    return true;
  }

  static List<Map<String, dynamic>>? _parseMapListSnapshot(dynamic raw) {
    if (raw is! List) return null;
    return raw
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  Future<void> _loadParent() async {
    if (widget.request.parentRequestId == null) return;
    setState(() => _parentLoading = true);
    try {
      final parentId = widget.request.parentRequestId!;
      final reqData = widget.request.requestData ?? const {};
      final editSection = reqData['edit_section'] as String?;

      // Check already-loaded list first to avoid extra round-trip.
      var parent =
          (ref.read(vendorServiceRequestsNotifierProvider).valueOrNull ?? [])
              .where((r) => r.id == parentId)
              .firstOrNull;
      parent ??= await ref
          .read(vendorServiceRequestsRepositoryProvider)
          .fetchById(parentId);

      // Load attributes and add-ons for both proposal and live parent rows.
      // When an edit_service request has already been completed or rejected,
      // prefer the pre-move snapshots saved in request_data so that moved/deleted
      // rows don't falsely render as "Entries: 1 -> 0".
      final db = Supabase.instance.client;
      const attrSelect =
          'name, service_attribute_options(option_name, price_adjustment, discount_type, discount_value)';
      const addonSelect =
          'name, description, price, discount_type, discount_value, is_active';

      final snapLiveAttrs = _parseMapListSnapshot(reqData['snapshot_live_attrs']);
      final snapPropAttrs =
          _parseMapListSnapshot(reqData['snapshot_proposal_attrs']);
      final snapLiveAddons =
          _parseMapListSnapshot(reqData['snapshot_live_addons']);
      final snapPropAddons =
          _parseMapListSnapshot(reqData['snapshot_proposal_addons']);

      List<Map<String, dynamic>> proposalAttrs;
      List<Map<String, dynamic>> liveAttrs;
      if (snapPropAttrs != null && snapLiveAttrs != null) {
        proposalAttrs = snapPropAttrs;
        liveAttrs = snapLiveAttrs;
      } else {
        final proposalAttrsRaw = await db
            .from('service_attributes')
            .select(attrSelect)
            .eq('custom_service_id', widget.request.id)
            .order('name', ascending: true);
        final liveAttrsRaw = await db
            .from('service_attributes')
            .select(attrSelect)
            .eq('custom_service_id', parentId)
            .order('name', ascending: true);
        proposalAttrs =
            List<Map<String, dynamic>>.from(proposalAttrsRaw as List);
        liveAttrs = List<Map<String, dynamic>>.from(liveAttrsRaw as List);

        // Legacy fallback for already-completed requests without saved snapshots:
        // when approved, attributes were moved from proposal -> parent.
        if (widget.request.isCompleted &&
            proposalAttrs.isEmpty &&
            liveAttrs.isNotEmpty &&
            (editSection == null || editSection == 'attrs')) {
          proposalAttrs = liveAttrs;
          liveAttrs = const [];
        }
      }

      List<Map<String, dynamic>> proposalAddons;
      List<Map<String, dynamic>> liveAddons;
      if (snapPropAddons != null && snapLiveAddons != null) {
        proposalAddons = snapPropAddons;
        liveAddons = snapLiveAddons;
      } else {
        final proposalAddonsRaw = await db
            .from('vendor_service_addons')
            .select(addonSelect)
            .eq('custom_service_id', widget.request.id)
            .order('sort_order', ascending: true);
        final liveAddonsRaw = await db
            .from('vendor_service_addons')
            .select(addonSelect)
            .eq('custom_service_id', parentId)
            .order('sort_order', ascending: true);
        proposalAddons =
            List<Map<String, dynamic>>.from(proposalAddonsRaw as List);
        liveAddons = List<Map<String, dynamic>>.from(liveAddonsRaw as List);

        // Legacy fallback for already-completed requests without saved snapshots:
        // when approved, add-ons were moved from proposal -> parent.
        if (widget.request.isCompleted &&
            proposalAddons.isEmpty &&
            liveAddons.isNotEmpty &&
            (editSection == null || editSection == 'addons')) {
          proposalAddons = liveAddons;
          liveAddons = const [];
        }
      }

      if (!mounted) return;

      final changed = <String>{};
      if (editSection != null && editSection.isNotEmpty) {
        // Explicit section-scoped edit request
        changed.add(editSection);
      } else {
        if (parent != null) {
          // Warranty diff.
          if (widget.request.warrantyEnabled != parent.warrantyEnabled ||
              widget.request.warrantyDays != parent.warrantyDays ||
              _norm(widget.request.warrantyCovers) !=
                  _norm(parent.warrantyCovers) ||
              _norm(widget.request.warrantyExclusions) !=
                  _norm(parent.warrantyExclusions)) {
            changed.add('warranty');
          }
          // Content diff.
          if (!_itemListEq(
                  widget.request.includedItems, parent.includedItems) ||
              !_itemListEq(
                  widget.request.excludedItems, parent.excludedItems) ||
              widget.request.beforeAfterPairs.length !=
                  parent.beforeAfterPairs.length) {
            changed.add('content');
          }
        }

        // Attributes diff.
        if (!_attrsListEq(proposalAttrs, liveAttrs)) {
          changed.add('attrs');
        }

        // Add-ons diff.
        if (!_addonsListEq(proposalAddons, liveAddons)) {
          changed.add('addons');
        }
      }

      setState(() {
        _liveParent = parent;
        _changedSections = changed;
        _proposalAttrCount = proposalAttrs.length;
        _liveAttrCount = liveAttrs.length;
        _proposalAttrsList = proposalAttrs;
        _liveAttrsList = liveAttrs;
        _proposalAddonCount = proposalAddons.length;
        _liveAddonCount = liveAddons.length;
        _proposalAddonsList = proposalAddons;
        _liveAddonsList = liveAddons;
        _parentLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _parentLoading = false);
    }
  }

  static String? _norm(String? s) =>
      (s == null || s.trim().isEmpty) ? null : s.trim();

  static bool _itemListEq(List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i]['name'] != b[i]['name'] || a[i]['image_url'] != b[i]['image_url']) return false;
    }
    return true;
  }

  static List<Map<String, dynamic>> _parseItemList(List? raw) =>
      (raw ?? []).map((e) => e is Map
          ? {'name': (e['name'] ?? '').toString(), 'image_url': e['image_url'] as String?}
          : {'name': e.toString(), 'image_url': null})
      .where((m) => (m['name'] as String).isNotEmpty)
      .toList();

  // Dynamic title.
  String get _dialogTitle {
    if (widget.request.isInstaHelp) {
      return '${widget.request.requestTypeLabel} — Pending Review';
    }
    if (widget.request.isSlotConfig) {
      return widget.request.isPending
          ? 'Slot Config Change — Pending Review'
          : widget.request.requestTypeLabel;
    }
    if (widget.request.isConfigChange) {
      return widget.request.isPending
          ? 'Config Change — Pending Review'
          : 'Config Change';
    }
    if (widget.request.isDisableRequest) {
      return widget.request.isPending
          ? 'Disable/Enable Request — Pending Review'
          : 'Disable/Enable Request';
    }
    if (widget.request.isCalendarOverride) {
      return widget.request.isPending
          ? 'Calendar Override — Pending Review'
          : 'Calendar Override';
    }
    if (widget.request.isVcsAmcPlanEdit) {
      return widget.request.isPending
          ? 'AMC Plan Edit — Pending Review'
          : 'AMC Plan Edit';
    }
    if (widget.request.isVcsAmcPlanDelete) {
      return widget.request.isPending
          ? 'AMC Plan Delete — Pending Review'
          : 'AMC Plan Delete';
    }
    if (!widget.request.isEditService) return widget.request.requestTypeLabel;
    final suffix = widget.request.isPending ? ' — Pending Review' : ' Request';
    final explicitSec = widget.request.editSection;
    final sec = explicitSec ??
        (_changedSections.length == 1 ? _changedSections.first : null);
    return switch (sec) {
      'warranty' => 'Warranty Edit$suffix',
      'content'  => 'Service Content Edit$suffix',
      'attrs'    => 'Attributes / Variants Edit$suffix',
      'addons'   => 'Service Add-ons Edit$suffix',
      _          => 'Service Edit$suffix',
    };
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _serviceAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .accept(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _serviceReject() async {
    final reason = _reasonCtrl.text.trim();
    if (reason.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a rejection reason.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .reject(widget.request.id, reason: reason);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header ──────────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
              decoration: const BoxDecoration(
                color: AppColors.primary,
                borderRadius:
                    BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  Icon(
                    r.isInstaHelp
                        ? Icons.flash_on_rounded
                        : r.isEditService
                            ? Icons.edit_note_rounded
                            : r.isVcsAmcPlanEdit
                                ? Icons.edit_note_rounded
                                : r.isVcsAmcPlanDelete
                                    ? Icons.delete_outline_rounded
                                    : r.isDeleteService || r.isPendingDeletion
                                    ? Icons.delete_outline_rounded
                                    : r.isSlotConfig
                                        ? Icons.schedule_rounded
                                        : r.isPriceChange
                                            ? Icons.edit_outlined
                                            : Icons.inbox_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _dialogTitle,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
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

            // ── Body ────────────────────────────────────────────────────────
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: r.isInstaHelp
                    ? _buildInstaHelpBody(r)
                    : r.isSlotConfig
                        ? _buildSlotConfigBody(r)
                        : r.isEditService
                            ? _buildEditServiceBody(r)
                            : r.isConfigChange
                                ? _buildConfigChangeBody(r)
                                : r.isDisableRequest
                                    ? _buildDisableRequestBody(r)
                                    : r.isCalendarOverride
                                        ? _buildCalendarOverrideBody(r)
                                        : r.isVcsAmcPlan
                                            ? _buildVcsAmcPlanBody(r)
                                            : r.isAttrPriceChange
                                                ? _buildAttrPriceChangeBody(r)
                                                : _buildBody(r),
              ),
            ),

            // ── Footer ──────────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
              decoration: const BoxDecoration(
                border: Border(
                    top: BorderSide(color: AppColors.border)),
              ),
              child: _buildFooter(r),
            ),
          ],
        ),
      ),
    );
  }

  // ── InstaHelp body ─────────────────────────────────────────────────────────

  Widget _buildInstaHelpBody(VendorServiceRequest r) {
    final data = r.requestData ?? {};

    Widget dataSection() {
      final rows = <Widget>[];

      if (r.isInstaHelpDuration) {
        final label = data['label'] as String? ?? r.serviceName;
        final minutes = data['duration_minutes'] as int?;
        final price = (data['price'] as num?)?.toDouble();
        final discountType = data['discount_type'] as String? ?? 'none';
        final discountValue = (data['discount_value'] as num?)?.toDouble() ?? 0;
        final isActive = data['is_active'] as bool? ?? true;
        final slotStart = data['slot_start_time'] as String?;
        final slotEnd = data['slot_end_time'] as String?;
        final interval = data['slot_interval_minutes'] as int?;
        final maxBook = data['max_bookings_per_slot'] as int?;

        rows.add(_DetailRow('Label', label));
        if (minutes != null) rows.add(_DetailRow('Duration', '$minutes min'));
        if (price != null) rows.add(_DetailRow('Price', '₹${price.toStringAsFixed(0)}'));
        if (discountType != 'none' && discountValue > 0) {
          rows.add(_DetailRow('Discount',
              discountType == 'percentage' ? '${discountValue.toStringAsFixed(0)}%' : '₹${discountValue.toStringAsFixed(0)} off'));
        }
        rows.add(_DetailRow('Active', isActive ? 'Yes' : 'No'));
        if (slotStart != null) rows.add(_DetailRow('Slot Times', '$slotStart – $slotEnd'));
        if (interval != null) rows.add(_DetailRow('Slot Interval', '$interval min'));
        if (maxBook != null) rows.add(_DetailRow('Max Bookings/Slot', '$maxBook'));
      } else if (r.isInstaHelpActivity) {
        final title = data['title'] as String? ?? r.serviceName;
        final included = _parseItemList(data['included_items'] as List?);
        final excluded = _parseItemList(data['excluded_items'] as List?);
        final isActive = data['is_active'] as bool? ?? true;

        rows.add(_DetailRow('Title', title));
        rows.add(_DetailRow('Active', isActive ? 'Yes' : 'No'));
        if (included.isNotEmpty) {
          rows.add(Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _BulletList(label: 'Included Items', items: included),
          ));
        }
        if (excluded.isNotEmpty) {
          rows.add(Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _BulletList(label: 'Excluded Items', items: excluded),
          ));
        }
      } else if (r.isInstaHelpSlotConfig) {
        final days = (data['working_days'] as List?)?.map((e) => e.toString()).toList() ?? [];
        const dayNames = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
        final dayLabels = days.map((d) {
          final i = int.tryParse(d) ?? -1;
          return (i >= 0 && i < 7) ? dayNames[i] : d;
        }).join(', ');
        rows.add(_DetailRow('Working Days', dayLabels.isEmpty ? '—' : dayLabels));
        rows.add(_DetailRow('Start Time', data['start_time'] as String? ?? '—'));
        rows.add(_DetailRow('End Time', data['end_time'] as String? ?? '—'));
        rows.add(_DetailRow('Slot Interval', '${data['slot_interval_minutes'] ?? '—'} min'));
        rows.add(_DetailRow('Max Bookings/Slot', '${data['max_bookings_per_slot'] ?? '—'}'));
        rows.add(_DetailRow('Active', (data['is_active'] as bool? ?? true) ? 'Yes' : 'No'));
      } else if (r.isInstaHelpFinancialConfig) {
        rows.add(_DetailRow('GST', '${data['gst_percent'] ?? 0}%'));
        rows.add(_DetailRow('Surge Fee', (data['surge_fee_enabled'] as bool? ?? false) ? 'Enabled' : 'Disabled'));
        if (data['surge_fee_enabled'] == true) {
          final sfType = data['surge_fee_type'] as String? ?? 'percentage';
          final sfVal = (data['surge_fee_value'] as num?)?.toDouble() ?? 0;
          rows.add(_DetailRow('Surge Value', sfType == 'percentage' ? '${sfVal.toStringAsFixed(0)}%' : '₹${sfVal.toStringAsFixed(0)}'));
        }
        rows.add(_DetailRow('Service Charge', (data['service_charge_enabled'] as bool? ?? false) ? 'Enabled' : 'Disabled'));
        if (data['service_charge_enabled'] == true) {
          final scType = data['service_charge_type'] as String? ?? 'percentage';
          final scVal = (data['service_charge_value'] as num?)?.toDouble() ?? 0;
          rows.add(_DetailRow('Charge Value', scType == 'percentage' ? '${scVal.toStringAsFixed(0)}%' : '₹${scVal.toStringAsFixed(0)}'));
        }
      }

      if (rows.isEmpty) return const SizedBox.shrink();

      final isEdit = r.requestType.contains('edit_');
      final isDel  = r.requestType.contains('delete_');
      final sectionLabel = isDel
          ? 'Service Being Deleted'
          : isEdit
              ? 'Proposed Changes'
              : 'New Entry';

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ProposedHeader(label: sectionLabel),
          const SizedBox(height: 12),
          ...rows,
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusBadge(status: r.status),
        const SizedBox(height: 20),

        const _SectionLabel('Vendor'),
        const SizedBox(height: 12),
        _DetailRow('Business', r.vendorName),
        if (r.vendorTier != null) _DetailRow('Tier', r.vendorTier!),
        _DetailRow('Submitted', r.formattedDate),
        const SizedBox(height: 20),

        dataSection(),

        if (r.isRejected &&
            r.rejectionReason != null &&
            r.rejectionReason!.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason'),
          const SizedBox(height: 8),
          _ReasonBox(reason: r.rejectionReason!),
        ],

        if (_showRejectForm) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason *'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Explain why this request is being rejected…',
            ),
          ),
        ],
      ],
    );
  }

  // ── slot_config body ───────────────────────────────────────────────────────

  Widget _buildSlotConfigBody(VendorServiceRequest r) {
    final data = r.requestData ?? {};
    final oldMax = data['old_max_bookings'];
    final newMax = data['new_max_bookings'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusBadge(status: r.status),
        const SizedBox(height: 20),

        const _SectionLabel('Vendor'),
        const SizedBox(height: 12),
        _DetailRow('Business', r.vendorName),
        if (r.vendorTier != null) _DetailRow('Tier', r.vendorTier!),
        _DetailRow('Submitted', r.formattedDate),
        const SizedBox(height: 20),

        const _SectionLabel('Service Details'),
        const SizedBox(height: 12),
        if (r.vendorCategoryName != null)
          _DetailRow('Category', r.vendorCategoryName!),
        if (r.vendorNodeName != null)
          _DetailRow('Sub-Category', r.vendorNodeName!),
        _DetailRow('Service Name', r.serviceName),
        const SizedBox(height: 20),

        _ChangedSection(
          icon: Icons.schedule_rounded,
          title: 'Slot Config Change',
          children: [
            _DiffRow(
              'Max Bookings / Slot',
              oldMax != null ? '$oldMax' : '—',
              newMax != null ? '$newMax' : '—',
            ),
          ],
        ),

        if (r.isRejected &&
            r.rejectionReason != null &&
            r.rejectionReason!.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason'),
          const SizedBox(height: 8),
          _ReasonBox(reason: r.rejectionReason!),
        ],

        if (_showRejectForm) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason *'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Explain why this request is being rejected…',
            ),
          ),
        ],
      ],
    );
  }

  // ── edit_service body ──────────────────────────────────────────────────────

  Widget _buildEditServiceBody(VendorServiceRequest r) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusBadge(status: r.status),
        const SizedBox(height: 20),

        const _SectionLabel('Vendor'),
        const SizedBox(height: 12),
        _DetailRow('Business', r.vendorName),
        if (r.vendorTier != null) _DetailRow('Tier', r.vendorTier!),
        _DetailRow('Submitted', r.formattedDate),
        const SizedBox(height: 20),

        const _SectionLabel('Service'),
        const SizedBox(height: 12),
        if (r.vendorCategoryName != null)
          _DetailRow('Category', r.vendorCategoryName!),
        if (r.vendorNodeName != null)
          _DetailRow('Sub-Category', r.vendorNodeName!),
        _DetailRow('Service Name', _liveParent?.serviceName ?? r.serviceName),
        const SizedBox(height: 20),

        if (_parentLoading)
          const Center(child: CircularProgressIndicator())
        else if (_liveParent != null && _changedSections.isEmpty)
          _buildNoChangesNote()
        else ...[
          if (_liveParent != null) ...[
            const _SectionLabel('Proposed Changes'),
            const SizedBox(height: 12),
          ],
          if (_changedSections.contains('warranty'))
            _buildWarrantyDiff(r, _liveParent!),
          if (_changedSections.contains('warranty') &&
              (_changedSections.contains('content') ||
                  _changedSections.contains('attrs') ||
                  _changedSections.contains('addons')))
            const SizedBox(height: 12),
          if (_changedSections.contains('content'))
            _buildContentDiff(r, _liveParent!),
          if (_changedSections.contains('content') &&
              (_changedSections.contains('attrs') ||
                  _changedSections.contains('addons')))
            const SizedBox(height: 12),
          if (_changedSections.contains('attrs'))
            _buildAttrsDiff(),
          if (_changedSections.contains('attrs') &&
              _changedSections.contains('addons'))
            const SizedBox(height: 12),
          if (_changedSections.contains('addons'))
            _buildAddonsDiff(),
        ],

        if (r.isRejected &&
            r.rejectionReason != null &&
            r.rejectionReason!.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason'),
          const SizedBox(height: 8),
          _ReasonBox(reason: r.rejectionReason!),
        ],

        if (_showRejectForm) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason *'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Explain why this request is being rejected…',
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildNoChangesNote() {
    return Container(
      padding: const EdgeInsets.all(12),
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
          Expanded(
            child: Text(
              'No differences detected against the live service.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWarrantyDiff(
      VendorServiceRequest proposal, VendorServiceRequest live) {
    final rows = <Widget>[];

    if (proposal.warrantyEnabled != live.warrantyEnabled) {
      rows.add(_DiffRow(
        'Coverage',
        live.warrantyEnabled ? 'Enabled' : 'Disabled',
        proposal.warrantyEnabled ? 'Enabled' : 'Disabled',
      ));
    }
    if (proposal.warrantyDays != live.warrantyDays) {
      rows.add(_DiffRow(
        'Duration',
        live.warrantyDays != null ? '${live.warrantyDays} days' : '—',
        proposal.warrantyDays != null ? '${proposal.warrantyDays} days' : '—',
      ));
    }
    if (_norm(proposal.warrantyCovers) != _norm(live.warrantyCovers)) {
      rows.add(_DiffMultiLine(
        label: 'Covers',
        liveText: live.warrantyCovers,
        proposedText: proposal.warrantyCovers,
      ));
    }
    if (_norm(proposal.warrantyExclusions) != _norm(live.warrantyExclusions)) {
      rows.add(_DiffMultiLine(
        label: 'Does Not Cover',
        liveText: live.warrantyExclusions,
        proposedText: proposal.warrantyExclusions,
      ));
    }

    if (rows.isEmpty) return const SizedBox.shrink();
    return _ChangedSection(
      icon: Icons.shield_outlined,
      title: 'Warranty',
      children: rows,
    );
  }

  Widget _buildContentDiff(
      VendorServiceRequest proposal, VendorServiceRequest live) {
    final rows = <Widget>[];

    if (!_itemListEq(proposal.includedItems, live.includedItems)) {
      rows.add(_DiffItemList(
        label: "What's Included",
        liveCount: live.includedItems.length,
        items: proposal.includedItems,
      ));
    }
    if (!_itemListEq(proposal.excludedItems, live.excludedItems)) {
      rows.add(_DiffItemList(
        label: "What's Excluded",
        liveCount: live.excludedItems.length,
        items: proposal.excludedItems,
      ));
    }
    if (proposal.beforeAfterPairs.length != live.beforeAfterPairs.length) {
      rows.add(_DiffRow(
        'Before/After Pairs',
        '${live.beforeAfterPairs.length}',
        '${proposal.beforeAfterPairs.length}',
      ));
    }

    if (rows.isEmpty) return const SizedBox.shrink();
    return _ChangedSection(
      icon: Icons.article_outlined,
      title: 'Content',
      children: rows,
    );
  }

  static String _attrSig(Map<String, dynamic> m) {
    final opts = (m['service_attribute_options'] as List<dynamic>? ?? [])
        .map((o) {
      final om = o as Map<String, dynamic>;
      final oname = (om['option_name'] ?? '').toString().trim();
      final p =
          ((om['price_adjustment'] as num?)?.toDouble() ?? 0).toStringAsFixed(2);
      final dt = (om['discount_type'] ?? 'none').toString();
      final dv =
          ((om['discount_value'] as num?)?.toDouble() ?? 0).toStringAsFixed(2);
      return '$oname:$p:$dt:$dv';
    }).toList()
      ..sort();
    return '${(m['name'] ?? '').toString().trim()}|${opts.join(',')}';
  }

  static String _addonSig(Map<String, dynamic> m) {
    final name = (m['name'] ?? '').toString().trim();
    final desc = (m['description'] ?? '').toString().trim();
    final p = ((m['price'] as num?)?.toDouble() ?? 0).toStringAsFixed(2);
    final dt = (m['discount_type'] ?? 'none').toString();
    final dv =
        ((m['discount_value'] as num?)?.toDouble() ?? 0).toStringAsFixed(2);
    final act = (m['is_active'] as bool? ?? true) ? '1' : '0';
    return '$name|$desc|$p|$dt|$dv|$act';
  }

  Widget _buildAttrsDiff() {
    final liveByName = <String, Map<String, dynamic>>{
      for (final a in _liveAttrsList)
        (a['name'] ?? '').toString().trim().toLowerCase(): a,
    };
    final propByName = <String, Map<String, dynamic>>{
      for (final a in _proposalAttrsList)
        (a['name'] ?? '').toString().trim().toLowerCase(): a,
    };

    final removedAttrs = _liveAttrsList
        .where((a) =>
            !propByName.containsKey((a['name'] ?? '').toString().trim().toLowerCase()))
        .toList();

    return _ChangedSection(
      icon: Icons.tune_outlined,
      title: 'Attributes / Variants',
      children: [
        _DiffRow(
          'Entries',
          '${_liveAttrCount ?? 0}',
          '${_proposalAttrCount ?? 0}',
        ),
        if (_proposalAttrsList.isNotEmpty || removedAttrs.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final attr in _proposalAttrsList)
            Builder(builder: (_) {
              final key = (attr['name'] ?? '').toString().trim().toLowerCase();
              final prev = liveByName[key];
              final status = prev == null
                  ? 'Added'
                  : (_attrSig(prev) != _attrSig(attr) ? 'Updated' : null);
              return _AdminAttrRow(attr: attr, diffStatus: status);
            }),
          for (final removed in removedAttrs)
            _AdminAttrRow(attr: removed, diffStatus: 'Removed'),
        ],
      ],
    );
  }

  Widget _buildAddonsDiff() {
    final liveByName = <String, Map<String, dynamic>>{
      for (final a in _liveAddonsList)
        (a['name'] ?? '').toString().trim().toLowerCase(): a,
    };
    final propByName = <String, Map<String, dynamic>>{
      for (final a in _proposalAddonsList)
        (a['name'] ?? '').toString().trim().toLowerCase(): a,
    };

    final removedAddons = _liveAddonsList
        .where((a) =>
            !propByName.containsKey((a['name'] ?? '').toString().trim().toLowerCase()))
        .toList();

    return _ChangedSection(
      icon: Icons.add_box_outlined,
      title: 'Add-ons',
      children: [
        _DiffRow(
          'Entries',
          '${_liveAddonCount ?? 0}',
          '${_proposalAddonCount ?? 0}',
        ),
        if (_proposalAddonsList.isNotEmpty || removedAddons.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final addon in _proposalAddonsList)
            Builder(builder: (_) {
              final key =
                  (addon['name'] ?? '').toString().trim().toLowerCase();
              final prev = liveByName[key];
              final status = prev == null
                  ? 'Added'
                  : (_addonSig(prev) != _addonSig(addon) ? 'Updated' : null);
              return _AdminAddonRow(
                addon: addon,
                previousAddon: prev,
                diffStatus: status,
              );
            }),
          for (final removed in removedAddons)
            _AdminAddonRow(
              addon: removed,
              diffStatus: 'Removed',
            ),
        ],
      ],
    );
  }

  // ── existing body ──────────────────────────────────────────────────────────

  Widget _buildBody(VendorServiceRequest r) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusBadge(status: r.status),
        const SizedBox(height: 20),

        const _SectionLabel('Vendor'),
        const SizedBox(height: 12),
        _DetailRow('Business', r.vendorName),
        if (r.vendorTier != null) _DetailRow('Tier', r.vendorTier!),
        _DetailRow('Submitted', r.formattedDate),
        const SizedBox(height: 20),

        const _SectionLabel('Service Details'),
        const SizedBox(height: 12),
        if (r.vendorCategoryName != null)
          _DetailRow('Category', r.vendorCategoryName!),
        if (r.vendorNodeName != null)
          _DetailRow('Sub-Category', r.vendorNodeName!),
        _DetailRow('Service Name', r.serviceName),

        if (r.isPriceChange) ...[
          const SizedBox(height: 8),
          _ChangedSection(
            icon: Icons.edit_outlined,
            title: 'Price Change',
            children: [
              if (r.newServiceName != null &&
                  r.newServiceName!.isNotEmpty &&
                  r.newServiceName != r.serviceName)
                _DiffRow('Name', r.serviceName, r.newServiceName!),
              _DiffRow('Price', r.formattedPrice, r.formattedNewPrice),
            ],
          ),
        ] else if (r.isDeleteService || r.isPendingDeletion) ...[
          _DetailRow('Current Price', r.formattedPrice),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.error.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.error.withValues(alpha: 0.3)),
            ),
            child: const Text(
              'The vendor is requesting permanent removal of this service.',
              style: TextStyle(fontSize: 13, color: AppColors.textPrimary),
            ),
          ),
        ] else ...[
          if (r.description != null && r.description!.isNotEmpty)
            _DetailRow('Description', r.description!),
          _DetailRow('Price', r.formattedPrice),
          if (r.hasDiscount) ...[
            _DetailRow(
              'Discount',
              r.discountType == 'percentage'
                  ? '${r.discountValue.toStringAsFixed(0)}%'
                  : '₹${r.discountValue.toStringAsFixed(0)} off',
            ),
            _DetailRow('Active (Discounted) Price', r.formattedActivePrice),
          ],
          if (r.imageUrl != null) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(
                r.imageUrl!,
                height: 160,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  height: 80,
                  color: AppColors.border,
                  child: const Center(
                    child: Icon(Icons.broken_image_outlined,
                        color: AppColors.textSecondary),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          const _SectionLabel('Warranty'),
          const SizedBox(height: 12),
          _DetailRow('Coverage', r.warrantyEnabled ? 'Enabled' : 'Disabled'),
          if (r.warrantyEnabled) ...[
            if (r.warrantyDays != null)
              _DetailRow('Duration', '${r.warrantyDays} days'),
            if (r.warrantyCovers != null && r.warrantyCovers!.isNotEmpty) ...[
              const SizedBox(height: 8),
              _MultiLineDetail(label: 'Covers', text: r.warrantyCovers!),
            ],
            if (r.warrantyExclusions != null && r.warrantyExclusions!.isNotEmpty) ...[
              const SizedBox(height: 8),
              _MultiLineDetail(label: 'Does Not Cover', text: r.warrantyExclusions!),
            ],
          ],

          // ── Content ────────────────────────────────────────────────────
          if (r.includedItems.isNotEmpty ||
              r.excludedItems.isNotEmpty ||
              r.beforeAfterPairs.isNotEmpty) ...[
            const SizedBox(height: 20),
            const _SectionLabel('Content'),
            if (r.includedItems.isNotEmpty) ...[
              const SizedBox(height: 12),
              _BulletList(label: "What's Included", items: r.includedItems),
            ],
            if (r.excludedItems.isNotEmpty) ...[
              const SizedBox(height: 12),
              _BulletList(label: "What's Excluded", items: r.excludedItems),
            ],
            if (r.beforeAfterPairs.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Before & After',
                  style: const TextStyle(
                      fontSize: 13, color: AppColors.textSecondary)),
              const SizedBox(height: 8),
              for (int i = 0; i < r.beforeAfterPairs.length; i++)
                _BeforeAfterPairRow(
                    pair: r.beforeAfterPairs[i], index: i + 1),
            ],
          ],

          // ── Attributes / Variants ───────────────────────────────────────
          if (_attrs == null) ...[
            const SizedBox(height: 20),
            const _SectionLabel('Attributes / Variants'),
            const SizedBox(height: 12),
            const Center(
              child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          ] else if (_attrs!.isNotEmpty) ...[
            const SizedBox(height: 20),
            const _SectionLabel('Attributes / Variants'),
            const SizedBox(height: 12),
            for (final attr in _attrs!)
              _AdminAttrRow(attr: attr),
          ],

          // ── Add-ons ─────────────────────────────────────────────────────
          if (_addons != null && _addons!.isNotEmpty) ...[
            const SizedBox(height: 20),
            const _SectionLabel('Add-ons'),
            const SizedBox(height: 12),
            for (final addon in _addons!)
              _AdminAddonRow(addon: addon),
          ],
        ],

        if (r.isRejected &&
            r.rejectionReason != null &&
            r.rejectionReason!.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason'),
          const SizedBox(height: 8),
          _ReasonBox(reason: r.rejectionReason!),
        ],

        if (_showRejectForm) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason *'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Explain why this request is being rejected…',
            ),
          ),
        ],
      ],
    );
  }

  // ── config_change accept ──────────────────────────────────────────────────
  Future<void> _configChangeAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .acceptConfigChange(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── attr_price_change accept ──────────────────────────────────────────────
  Future<void> _attrPriceChangeAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .acceptAttrPriceChange(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── disable_request accept ────────────────────────────────────────────────
  Future<void> _disableRequestAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .acceptDisableRequest(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── calendar_override accept ──────────────────────────────────────────────
  Future<void> _calendarOverrideAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .acceptCalendarOverride(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadLiveAmcPlan() async {
    final planId = widget.request.requestData?['existing_plan_id'] as String?;
    if (planId == null) return;
    setState(() => _liveAmcPlanLoading = true);
    try {
      final data = await Supabase.instance.client
          .from('amc_plans')
          .select('plan_name, package_duration, service_interval, price_per_visit, discount_type, discount_value')
          .eq('id', planId)
          .maybeSingle();
      if (mounted) setState(() { _liveAmcPlan = data != null ? Map<String, dynamic>.from(data) : null; _liveAmcPlanLoading = false; });
    } catch (_) {
      if (mounted) setState(() => _liveAmcPlanLoading = false);
    }
  }

  // ── vcs_amc_plan_new accept ───────────────────────────────────────────────
  Future<void> _vcsAmcPlanAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .acceptVcsAmcPlan(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── vcs_amc_plan_delete accept ────────────────────────────────────────────
  Future<void> _vcsAmcPlanDeleteAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .acceptVcsAmcPlanDelete(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  // ── vcs_amc_plan_edit accept ──────────────────────────────────────────────
  Future<void> _vcsAmcPlanEditAccept() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .acceptVcsAmcPlanEdit(widget.request.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── vcs_amc_plan_new / edit body ──────────────────────────────────────────
  Widget _buildVcsAmcPlanBody(VendorServiceRequest r) {
    final data = r.requestData ?? {};
    final name     = data['plan_name']         as String? ?? '—';
    final duration = data['package_duration']  as String? ?? '—';
    final interval = data['service_interval']  as String? ?? '—';
    final price    = data['price_per_visit'];
    final discountType  = data['discount_type']  as String? ?? 'none';
    final discountValue = data['discount_value'];

    String priceStr(dynamic p) => p != null ? '₹${(p as num).toInt()}' : '—';
    String discStr(String dt, dynamic dv) {
      if (dt == 'none' || (dv as num?)?.toDouble() == 0) return 'None';
      return dt == 'percentage'
          ? '${(dv as num?)?.toInt() ?? 0}%'
          : '₹${(dv as num?)?.toInt() ?? 0} off';
    }

    Widget diffSection() {
      if (r.isVcsAmcPlanDelete) {
        if (_liveAmcPlanLoading) return const Center(child: CircularProgressIndicator());
        final live = _liveAmcPlan ?? {};
        return _ChangedSection(
          icon: Icons.delete_outline_rounded,
          title: 'AMC Plan — Delete Request',
          children: [
            _DetailRow('Plan Name', live['plan_name'] as String? ?? '—'),
            _DetailRow('Package Duration', live['package_duration'] as String? ?? '—'),
            _DetailRow('Service Interval', live['service_interval'] as String? ?? '—'),
            _DetailRow('Price / Visit', priceStr(live['price_per_visit'])),
            _DetailRow('Discount', discStr(
                live['discount_type'] as String? ?? 'none', live['discount_value'])),
          ],
        );
      }
      if (!r.isVcsAmcPlanEdit) {
        // New plan — show proposed values only.
        return _ChangedSection(
          icon: Icons.add_circle_outline_rounded,
          title: 'New AMC Plan',
          children: [
            _DetailRow('Plan Name', name),
            _DetailRow('Package Duration', duration),
            _DetailRow('Service Interval', interval),
            _DetailRow('Price / Visit', priceStr(price)),
            _DetailRow('Discount', discStr(discountType, discountValue)),
          ],
        );
      }
      // Edit — show before → after diff.
      if (_liveAmcPlanLoading) {
        return const Center(child: CircularProgressIndicator());
      }
      final live = _liveAmcPlan ?? {};
      return _ChangedSection(
        icon: Icons.edit_note_rounded,
        title: 'AMC Plan Edit',
        children: [
          if ((live['plan_name'] ?? '—') != name)
            _DiffRow('Plan Name', live['plan_name'] as String? ?? '—', name),
          if ((live['package_duration'] ?? '—') != duration)
            _DiffRow('Package Duration', live['package_duration'] as String? ?? '—', duration),
          if ((live['service_interval'] ?? '—') != interval)
            _DiffRow('Service Interval', live['service_interval'] as String? ?? '—', interval),
          if (priceStr(live['price_per_visit']) != priceStr(price))
            _DiffRow('Price / Visit', priceStr(live['price_per_visit']), priceStr(price)),
          if (discStr(live['discount_type'] as String? ?? 'none', live['discount_value']) !=
              discStr(discountType, discountValue))
            _DiffRow('Discount',
                discStr(live['discount_type'] as String? ?? 'none', live['discount_value']),
                discStr(discountType, discountValue)),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusBadge(status: r.status),
        const SizedBox(height: 20),
        const _SectionLabel('Vendor'),
        const SizedBox(height: 12),
        _DetailRow('Business', r.vendorName),
        if (r.vendorTier != null) _DetailRow('Tier', r.vendorTier!),
        _DetailRow('Submitted', r.formattedDate),
        const SizedBox(height: 20),
        const _SectionLabel('Service'),
        const SizedBox(height: 12),
        _DetailRow('Service Name', r.serviceName),
        const SizedBox(height: 20),
        diffSection(),
        if (r.isRejected && r.rejectionReason != null && r.rejectionReason!.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason'),
          const SizedBox(height: 8),
          _ReasonBox(reason: r.rejectionReason!),
        ],
        if (_showRejectForm) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason *'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Explain why this request is being rejected…',
            ),
          ),
        ],
      ],
    );
  }

  // ── config_change body ────────────────────────────────────────────────────
  Widget _buildConfigChangeBody(VendorServiceRequest r) {
    final data = r.requestData ?? {};
    final module = data['module'] as String? ?? '—';
    final config = data['config'] as Map<String, dynamic>? ?? {};

    // Build module-specific preview widgets
    Widget modulePreview;
    switch (module) {
      case 'faqs':
        final faqs = (data['faqs'] as List?) ?? [];
        modulePreview = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: faqs.isEmpty
              ? [const Text('No FAQs submitted.', style: TextStyle(fontSize: 13, color: AppColors.textSecondary))]
              : faqs.asMap().entries.map((e) {
                  final faq = e.value as Map<String, dynamic>;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Q: ${faq['question'] ?? ''}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text('A: ${faq['answer'] ?? ''}', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                      ],
                    ),
                  );
                }).toList(),
        );
      case 'showcase':
        final photos = List<String>.from((data['photos'] as List?) ?? []);
        modulePreview = photos.isEmpty
            ? const Text('No photos submitted.', style: TextStyle(fontSize: 13, color: AppColors.textSecondary))
            : Wrap(
                spacing: 8,
                runSpacing: 8,
                children: photos.map((url) => ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.network(url, width: 72, height: 72, fit: BoxFit.cover,
                      errorBuilder: (ctx, e, st) => Container(
                        width: 72, height: 72, color: AppColors.border,
                        child: const Icon(Icons.broken_image_outlined, color: AppColors.textSecondary, size: 20),
                      )),
                )).toList(),
              );
      case 'amc_plans':
        final planIds = List<String>.from((data['plan_ids'] as List?) ?? []);
        modulePreview = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: planIds.isEmpty
              ? [const Text('No plans selected.', style: TextStyle(fontSize: 13, color: AppColors.textSecondary))]
              : planIds.map((id) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      const Icon(Icons.build_circle_outlined, size: 14, color: AppColors.primary),
                      const SizedBox(width: 6),
                      Expanded(child: Text(id, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary))),
                    ],
                  ),
                )).toList(),
        );
      default:
        modulePreview = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final entry in config.entries)
              _DetailRow(entry.key, '${entry.value}'),
          ],
        );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusBadge(status: r.status),
        const SizedBox(height: 20),

        const _SectionLabel('Vendor'),
        const SizedBox(height: 12),
        _DetailRow('Business', r.vendorName),
        if (r.vendorTier != null) _DetailRow('Tier', r.vendorTier!),
        _DetailRow('Submitted', r.formattedDate),
        const SizedBox(height: 20),

        const _SectionLabel('Service'),
        const SizedBox(height: 12),
        _DetailRow('Service Name', r.serviceName),
        const SizedBox(height: 20),

        _ProposedHeader(label: 'Proposed Changes — ${module.toUpperCase()}'),
        const SizedBox(height: 12),
        modulePreview,

        if (r.isRejected &&
            r.rejectionReason != null &&
            r.rejectionReason!.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason'),
          const SizedBox(height: 8),
          _ReasonBox(reason: r.rejectionReason!),
        ],

        if (_showRejectForm) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason *'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Explain why this request is being rejected…',
            ),
          ),
        ],
      ],
    );
  }

  // ── attr_price_change body ────────────────────────────────────────────────
  Widget _buildAttrPriceChangeBody(VendorServiceRequest r) {
    final data = r.requestData ?? {};
    final optionName  = data['option_name'] as String? ?? '—';
    final newPrice    = (data['new_price'] as num?)?.toDouble();
    final currentPrice = r.price;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusBadge(status: r.status),
        const SizedBox(height: 20),

        const _SectionLabel('Vendor'),
        const SizedBox(height: 12),
        _DetailRow('Business', r.vendorName),
        if (r.vendorTier != null) _DetailRow('Tier', r.vendorTier!),
        _DetailRow('Submitted', r.formattedDate),
        const SizedBox(height: 20),

        const _SectionLabel('Service'),
        const SizedBox(height: 12),
        _DetailRow('Service Name', r.serviceName),
        const SizedBox(height: 20),

        _ProposedHeader(label: 'Variant Price Change'),
        const SizedBox(height: 12),
        _DetailRow('Variant', optionName),
        if (currentPrice != null)
          _DetailRow('Current Price', '₹${currentPrice.toStringAsFixed(0)}'),
        if (newPrice != null)
          _DetailRow('Requested Price', '₹${newPrice.toStringAsFixed(0)}'),

        if (r.isRejected &&
            r.rejectionReason != null &&
            r.rejectionReason!.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason'),
          const SizedBox(height: 8),
          _ReasonBox(reason: r.rejectionReason!),
        ],

        if (_showRejectForm) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason *'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'Explain why this price change is rejected...',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              isDense: true,
            ),
          ),
        ],
      ],
    );
  }

  // ── disable_request body ──────────────────────────────────────────────────
  Widget _buildDisableRequestBody(VendorServiceRequest r) {
    final data = r.requestData ?? {};
    final targetActive = data['target_active'] as bool? ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusBadge(status: r.status),
        const SizedBox(height: 20),

        const _SectionLabel('Vendor'),
        const SizedBox(height: 12),
        _DetailRow('Business', r.vendorName),
        if (r.vendorTier != null) _DetailRow('Tier', r.vendorTier!),
        _DetailRow('Submitted', r.formattedDate),
        const SizedBox(height: 20),

        const _SectionLabel('Service'),
        const SizedBox(height: 12),
        _DetailRow('Service Name', r.serviceName),
        const SizedBox(height: 20),

        _ChangedSection(
          icon: Icons.power_settings_new_rounded,
          title: 'Service Status Change',
          children: [
            _DiffRow(
              'Status',
              targetActive ? 'Inactive' : 'Active',
              targetActive ? 'Active' : 'Inactive',
            ),
          ],
        ),

        if (r.isRejected &&
            r.rejectionReason != null &&
            r.rejectionReason!.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason'),
          const SizedBox(height: 8),
          _ReasonBox(reason: r.rejectionReason!),
        ],

        if (_showRejectForm) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason *'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Explain why this request is being rejected…',
            ),
          ),
        ],
      ],
    );
  }

  // ── calendar_override body ────────────────────────────────────────────────
  Widget _buildCalendarOverrideBody(VendorServiceRequest r) {
    final data = r.requestData ?? {};
    final startDate = data['start_date'] as String? ?? '—';
    final endDate = data['end_date'] as String? ?? '—';
    final isFullDay = data['is_full_day'] as bool? ?? true;
    final reason = data['reason'] as String?;
    final isAvailable = data['is_available'] as bool? ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusBadge(status: r.status),
        const SizedBox(height: 20),

        const _SectionLabel('Vendor'),
        const SizedBox(height: 12),
        _DetailRow('Business', r.vendorName),
        if (r.vendorTier != null) _DetailRow('Tier', r.vendorTier!),
        _DetailRow('Submitted', r.formattedDate),
        const SizedBox(height: 20),

        _ProposedHeader(
          label: isAvailable
              ? 'Proposed — Mark Available'
              : 'Proposed — Mark Unavailable',
        ),
        const SizedBox(height: 12),
        _DetailRow('Start Date', startDate),
        _DetailRow('End Date', endDate),
        _DetailRow('Full Day', isFullDay ? 'Yes' : 'No'),
        _DetailRow('Mark As', isAvailable ? 'Available' : 'Unavailable'),
        if (reason != null && reason.isNotEmpty)
          _DetailRow('Reason', reason),

        if (r.isRejected &&
            r.rejectionReason != null &&
            r.rejectionReason!.isNotEmpty) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason'),
          const SizedBox(height: 8),
          _ReasonBox(reason: r.rejectionReason!),
        ],

        if (_showRejectForm) ...[
          const SizedBox(height: 20),
          const _SectionLabel('Rejection Reason *'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _reasonCtrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Explain why this request is being rejected…',
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _toggleActive(bool value) async {
    setState(() => _busy = true);
    try {
      await ref
          .read(vendorServiceRequestsNotifierProvider.notifier)
          .toggleActive(widget.request.id, isActive: value);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildFooter(VendorServiceRequest r) {
    if (r.isCompleted || r.isRejected || r.isDeleted || r.isNeedsCatalog) {
      return _closeOnly();
    }

    if (_showRejectForm) {
      return Row(
        children: [
          TextButton(
            onPressed:
                _busy ? null : () => setState(() => _showRejectForm = false),
            child: const Text('Back'),
          ),
          const Spacer(),
          OutlinedButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: _busy ? null : _serviceReject,
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Confirm Rejection'),
          ),
        ],
      );
    }

    final isDeletion = r.isDeleteService || r.isPendingDeletion ||
        r.requestType == 'instahelp_delete_duration' ||
        r.requestType == 'instahelp_delete_activity';
    final acceptLabel = isDeletion ? 'Approve Deletion' : 'Accept';
    final onAccept = r.isInstaHelp
        ? _instaHelpAccept
        : r.isSlotConfig
            ? _slotConfigAccept
            : r.isConfigChange
                ? _configChangeAccept
                : r.isDisableRequest
                    ? _disableRequestAccept
                    : r.isCalendarOverride
                        ? _calendarOverrideAccept
                        : r.isVcsAmcPlanNew
                            ? _vcsAmcPlanAccept
                            : r.isVcsAmcPlanEdit
                                ? _vcsAmcPlanEditAccept
                                : r.isVcsAmcPlanDelete
                                    ? _vcsAmcPlanDeleteAccept
                                    : r.isAttrPriceChange
                                        ? _attrPriceChangeAccept
                                        : _serviceAccept;

    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        OutlinedButton(
          onPressed:
              _busy ? null : () => setState(() => _showRejectForm = true),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.error,
            side: BorderSide(color: AppColors.error.withValues(alpha: 0.6)),
          ),
          child: const Text('Reject'),
        ),
        const SizedBox(width: 12),
        FilledButton(
          onPressed: _busy ? null : onAccept,
          style: FilledButton.styleFrom(
            backgroundColor: isDeletion ? AppColors.error : AppColors.primary,
          ),
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : Text(acceptLabel),
        ),
      ],
    );
  }

  Widget _closeOnly() {
    final r = widget.request;
    final showQA = r.isCompleted && r.isNewService;
    return Row(
      children: [
        if (showQA)
          OutlinedButton.icon(
            onPressed: () => CustomServiceFaqsDialog.show(
              context,
              customServiceId: r.id,
              serviceName: r.serviceName,
              showQuestions: true,
            ),
            icon: const Icon(Icons.help_outline_rounded, size: 16),
            label: const Text('Customer Q&A'),
          ),
        if (r.isCompleted && !r.isPriceChange && !r.isSlotConfig) ...[
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                r.isActive ? 'Active' : 'Inactive',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: r.isActive ? AppColors.success : AppColors.textSecondary,
                ),
              ),
              Switch(
                value: r.isActive,
                onChanged: _busy ? null : _toggleActive,
                activeColor: AppColors.success,
              ),
            ],
          ),
        ],
        const Spacer(),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

// ── Proposed header (no live value available to compare) ──────────────────────

class _ProposedHeader extends StatelessWidget {
  const _ProposedHeader({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBE6),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFFFD666)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded,
              size: 14, color: Color(0xFFB45309)),
          const SizedBox(width: 6),
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFFB45309),
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Diff section widgets ──────────────────────────────────────────────────────

class _ChangedSection extends StatelessWidget {
  const _ChangedSection({
    required this.icon,
    required this.title,
    required this.children,
  });
  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBE6),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFFD666)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: const Color(0xFFB45309)),
              const SizedBox(width: 6),
              Text(
                title.toUpperCase(),
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFB45309),
                  letterSpacing: 0.6,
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

class _DiffRow extends StatelessWidget {
  const _DiffRow(this.label, this.liveValue, this.proposedValue);
  final String label;
  final String liveValue;
  final String proposedValue;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
          ),
          Expanded(
            child: Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(liveValue,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                      decoration: TextDecoration.lineThrough,
                    )),
                const Icon(Icons.arrow_forward_rounded,
                    size: 11, color: Color(0xFFB45309)),
                Text(proposedValue,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF78350F),
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DiffMultiLine extends StatelessWidget {
  const _DiffMultiLine({
    required this.label,
    required this.liveText,
    required this.proposedText,
  });
  final String label;
  final String? liveText;
  final String? proposedText;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 12, color: AppColors.textSecondary)),
          const SizedBox(height: 4),
          if (liveText != null && liveText!.isNotEmpty) ...[
            Text(liveText!,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  decoration: TextDecoration.lineThrough,
                )),
            const SizedBox(height: 2),
          ],
          Text(
            proposedText?.isNotEmpty == true ? proposedText! : '(cleared)',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF78350F),
            ),
          ),
        ],
      ),
    );
  }
}

class _DiffItemList extends StatelessWidget {
  const _DiffItemList({
    required this.label,
    required this.liveCount,
    required this.items,
  });
  final String label;
  final int liveCount;
  final List<Map<String, dynamic>> items;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text(label,
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
            const SizedBox(width: 6),
            Text(
              '$liveCount → ${items.length}',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFB45309)),
            ),
          ]),
          const SizedBox(height: 4),
          ...items.map((item) {
            final name = item['name'] as String? ?? '';
            return Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('• ',
                      style: TextStyle(fontSize: 12, color: Color(0xFF92400E))),
                  Expanded(
                    child: Text(name,
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF78350F))),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label.toUpperCase(),
      style: const TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        color: AppColors.textSecondary,
        letterSpacing: 0.8,
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(
                  fontSize: 13, color: AppColors.textSecondary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReasonBox extends StatelessWidget {
  const _ReasonBox({required this.reason});
  final String reason;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border:
            Border.all(color: AppColors.error.withValues(alpha: 0.3)),
      ),
      child: Text(
        reason,
        style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
      ),
    );
  }
}

class _MultiLineDetail extends StatelessWidget {
  const _MultiLineDetail({required this.label, required this.text});
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final lines = text.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 6),
        ...lines.map(
          (l) => Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('• ',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.textSecondary)),
                Expanded(
                  child: Text(l.trim(),
                      style: const TextStyle(
                          fontSize: 13, color: AppColors.textPrimary)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ItemPhotoPh extends StatelessWidget {
  const _ItemPhotoPh({this.size = 100});
  final double size;
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _StripePainter(),
        child: Center(
          child: Text('photo',
              style: TextStyle(
                  fontSize: size * 0.13,
                  color: const Color(0xFF9CA3AF),
                  letterSpacing: 0.5)),
        ),
      ),
    );
  }
}

class _StripePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFE9EAEC));
    final p = Paint()
      ..color = const Color(0xFFD5D7DA)
      ..strokeWidth = 7
      ..style = PaintingStyle.stroke;
    const step = 14.0;
    for (double i = -size.height; i < size.width + size.height; i += step) {
      canvas.drawLine(Offset(i, 0), Offset(i + size.height, size.height), p);
    }
  }
  @override
  bool shouldRepaint(_StripePainter _) => false;
}

class _BulletList extends StatelessWidget {
  const _BulletList({required this.label, required this.items});
  final String label;
  final List<Map<String, dynamic>> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(height: 8),
        ...List.generate(items.length, (i) {
          final item = items[i];
          final name = item['name'] as String? ?? '';
          final imgUrl = (item['image_url'] as String?)?.trim();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      label.toLowerCase().contains('includ')
                          ? Icons.check_circle_rounded
                          : Icons.cancel_rounded,
                      size: 15,
                      color: label.toLowerCase().contains('includ')
                          ? AppColors.success
                          : AppColors.error,
                    ),
                    const SizedBox(width: 8),
                    if (imgUrl != null && imgUrl.isNotEmpty) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(imgUrl, width: 100, height: 100,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                const _ItemPhotoPh()),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(name,
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.textPrimary)),
                    ),
                  ],
                ),
              ),
              if (i < items.length - 1)
                const Divider(height: 1, thickness: 0.5),
            ],
          );
        }),
      ],
    );
  }
}

class _BeforeAfterPairRow extends StatelessWidget {
  const _BeforeAfterPairRow({required this.pair, required this.index});
  final Map<String, String> pair;
  final int index;

  @override
  Widget build(BuildContext context) {
    final before = pair['before_url'] ?? '';
    final after = pair['after_url'] ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Pair $index',
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(child: _PairImage(label: 'Before', url: before)),
              const SizedBox(width: 10),
              Expanded(child: _PairImage(label: 'After', url: after)),
            ],
          ),
        ],
      ),
    );
  }
}

class _PairImage extends StatelessWidget {
  const _PairImage({required this.label, required this.url});
  final String label;
  final String url;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 11, color: AppColors.textSecondary)),
        const SizedBox(height: 4),
        if (url.isEmpty)
          Container(
            height: 80,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Center(
              child: Text('—',
                  style: TextStyle(color: AppColors.textSecondary)),
            ),
          )
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.network(
              url,
              height: 80,
              width: double.infinity,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                height: 80,
                color: AppColors.border,
                child: const Icon(Icons.broken_image_outlined,
                    color: AppColors.textSecondary),
              ),
            ),
          ),
      ],
    );
  }
}

class _AdminAttrRow extends StatelessWidget {
  const _AdminAttrRow({required this.attr, this.diffStatus});
  final Map<String, dynamic> attr;
  final String? diffStatus; // 'Added' | 'Updated' | 'Removed' | null

  String _discountLabel(Map<String, dynamic> opt) {
    final type = opt['discount_type'] as String? ?? 'none';
    final value = (opt['discount_value'] as num?)?.toDouble() ?? 0;
    if (type == 'none' || value == 0) return '';
    if (type == 'percentage') return '${value.toStringAsFixed(0)}% off';
    return '₹${value.toStringAsFixed(0)} off';
  }

  Widget _buildDiffPill(String status) {
    final (Color fg, Color bg) = switch (status) {
      'Added' => (const Color(0xFF15803D), const Color(0xFFDCFCE7)),
      'Removed' => (AppColors.error, AppColors.error.withValues(alpha: 0.12)),
      _ => (const Color(0xFFB45309), const Color(0xFFFEF3C7)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        status,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final attrName = (attr['name'] as String? ?? '—').trim();
    final opts =
        (attr['service_attribute_options'] as List<dynamic>?) ?? [];
    final isRemoved = diffStatus == 'Removed';

    // When a vendor adds a variant entry in Service Config, it creates 1 attribute
    // and 1 option with the same name. Render that cleanly on a single line instead
    // of repeating the same name twice vertically.
    final isSingleMatchingOption = opts.length == 1 &&
        ((opts.first as Map<String, dynamic>)['option_name'] as String? ?? '')
                .trim()
                .toLowerCase() ==
            attrName.toLowerCase();

    if (isSingleMatchingOption) {
      final opt = opts.first as Map<String, dynamic>;
      final price = (opt['price_adjustment'] as num?)?.toDouble() ?? 0;
      final discLabel = _discountLabel(opt);

      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isRemoved
                  ? AppColors.error.withValues(alpha: 0.35)
                  : AppColors.border,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  attrName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isRemoved
                        ? AppColors.textSecondary
                        : AppColors.textPrimary,
                    decoration:
                        isRemoved ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
              if (diffStatus != null) ...[
                _buildDiffPill(diffStatus!),
                const SizedBox(width: 8),
              ],
              Text(
                '₹${price.toStringAsFixed(0)}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isRemoved
                      ? AppColors.textSecondary
                      : AppColors.textPrimary,
                  decoration: isRemoved ? TextDecoration.lineThrough : null,
                ),
              ),
              if (discLabel.isNotEmpty) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    discLabel,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.success,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isRemoved
                ? AppColors.error.withValues(alpha: 0.35)
                : AppColors.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    attrName,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isRemoved
                          ? AppColors.textSecondary
                          : AppColors.textPrimary,
                      decoration:
                          isRemoved ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                if (diffStatus != null) _buildDiffPill(diffStatus!),
              ],
            ),
            if (opts.isNotEmpty) ...[
              const SizedBox(height: 6),
              ...opts.map((raw) {
                final opt = raw as Map<String, dynamic>;
                final name = opt['option_name'] as String? ?? '—';
                final price =
                    (opt['price_adjustment'] as num?)?.toDouble() ?? 0;
                final discLabel = _discountLabel(opt);
                return Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(
                    children: [
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(name,
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary)),
                      ),
                      Text('₹${price.toStringAsFixed(0)}',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary)),
                      if (discLabel.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.success.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(discLabel,
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.success,
                                  fontWeight: FontWeight.w500)),
                        ),
                      ],
                    ],
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
}

class _AdminAddonRow extends StatelessWidget {
  const _AdminAddonRow({
    required this.addon,
    this.previousAddon,
    this.diffStatus,
  });
  final Map<String, dynamic> addon;
  final Map<String, dynamic>? previousAddon;
  final String? diffStatus; // 'Added' | 'Updated' | 'Removed' | null

  String _discountLabel() {
    final type = addon['discount_type'] as String? ?? 'none';
    final value = (addon['discount_value'] as num?)?.toDouble() ?? 0;
    if (type == 'none' || value == 0) return '';
    if (type == 'percentage') return '${value.toStringAsFixed(0)}% off';
    return '₹${value.toStringAsFixed(0)} off';
  }

  Widget _buildDiffPill(String status) {
    final (Color fg, Color bg) = switch (status) {
      'Added' => (const Color(0xFF15803D), const Color(0xFFDCFCE7)),
      'Removed' => (AppColors.error, AppColors.error.withValues(alpha: 0.12)),
      _ => (const Color(0xFFB45309), const Color(0xFFFEF3C7)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        status,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = addon['name'] as String? ?? '—';
    final desc = (addon['description'] as String?)?.trim();
    final price = (addon['price'] as num?)?.toDouble() ?? 0;
    final prevPrice = (previousAddon?['price'] as num?)?.toDouble();
    final discLabel = _discountLabel();
    final isActive = addon['is_active'] as bool? ?? true;
    final isRemoved = diffStatus == 'Removed';

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isRemoved
                ? AppColors.error.withValues(alpha: 0.35)
                : AppColors.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isRemoved
                          ? AppColors.textSecondary
                          : AppColors.textPrimary,
                      decoration:
                          isRemoved ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                if (diffStatus != null) ...[
                  _buildDiffPill(diffStatus!),
                  const SizedBox(width: 8),
                ],
                if (prevPrice != null && prevPrice != price) ...[
                  Text(
                    '₹${prevPrice.toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.arrow_forward_rounded,
                    size: 11,
                    color: Color(0xFFB45309),
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  '₹${price.toStringAsFixed(0)}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isRemoved
                        ? AppColors.textSecondary
                        : AppColors.textPrimary,
                    decoration: isRemoved ? TextDecoration.lineThrough : null,
                  ),
                ),
                if (discLabel.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.success.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      discLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.success,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
                if (!isActive) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.error.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Inactive',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.error,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (desc != null && desc.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                desc,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'needs_catalog' => ('Needs Catalog', AppColors.primary),
      'completed' => ('Completed', AppColors.success),
      'rejected' => ('Rejected', AppColors.error),
      'pending_deletion' => ('Pending Deletion', const Color(0xFFF59E0B)),
      'deleted' => ('Deleted', AppColors.error),
      _ => ('Pending Review', const Color(0xFFF59E0B)),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
