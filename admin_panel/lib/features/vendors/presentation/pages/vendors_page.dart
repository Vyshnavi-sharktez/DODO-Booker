import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../../core/rbac/permission_guard.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/admin_search_bar.dart';
import '../../../../core/widgets/highlighted_text.dart';
import '../../application/providers/vendors_providers.dart';
import '../../domain/models/vendor.dart';
import '../../../vendor_tiers/domain/models/vendor_tier.dart';
import '../widgets/vendor_form_dialog.dart';
import '../../../bulk_upload/data/modules/vendor_bulk_module.dart';
import '../../../bulk_upload/presentation/bulk_upload_dialog.dart';
import '../../../../core/widgets/pagination_bar.dart';
import '../../../vendor_serving_areas/application/providers/vendor_serving_areas_providers.dart';

// ── Profile completeness (matches vendor app required fields) ─────────────────

bool _isVendorProfileIncomplete(Vendor v) =>
    v.businessName.trim().isEmpty ||
    (v.ownerName == null || v.ownerName!.trim().isEmpty) ||
    v.email.trim().isEmpty ||
    (v.address == null || v.address!.trim().isEmpty);

// ── Status display config ─────────────────────────────────────────────────────

const _statusConfig = <String, (String, Color, Color)>{
  'active': ('Active', Color(0xFF38A169), Color(0xFFF0FFF4)),
  'inactive': ('Inactive', Color(0xFF718096), Color(0xFFF7FAFC)),
  'pending': ('Pending', Color(0xFFDD6B20), Color(0xFFFEEBC8)),
  'suspended': ('Suspended', Color(0xFFE53E3E), Color(0xFFFFF5F5)),
};

const _allStatuses = ['active', 'inactive', 'pending', 'suspended'];

class VendorsPage extends ConsumerStatefulWidget {
  const VendorsPage({super.key});

  @override
  ConsumerState<VendorsPage> createState() => _VendorsPageState();
}

class _VendorsPageState extends ConsumerState<VendorsPage> {
  String _searchQuery = '';
  String? _cityFilter;
  String? _statusFilter;
  int _page = 1;
  static const int _pageSize = 10;

  // IDs currently being notified — prevents duplicate sends from rapid taps.
  final Set<String> _notifyingIds = {};

  List<Vendor> _applyFilters(List<Vendor> all) {
    var result = all;
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      result = result
          .where((v) =>
              v.businessName.toLowerCase().contains(q) ||
              (v.ownerName?.toLowerCase().contains(q) ?? false) ||
              v.phone.contains(q) ||
              v.email.toLowerCase().contains(q) ||
              (v.vendorNumber?.toLowerCase().contains(q) ?? false))
          .toList();
    }
    if (_cityFilter != null) {
      result = result.where((v) => v.city == _cityFilter).toList();
    }
    if (_statusFilter != null) {
      result = result.where((v) => v.status == _statusFilter).toList();
    }
    return result;
  }

  List<String> _uniqueCities(List<Vendor> vendors) {
    return vendors
        .map((v) => v.city)
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
  }

  Future<void> _showMarkAllPreferredDialog() async {
    final feeCtrl = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mark All Vendors as Preferred'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Global Preferred Vendor Fee (₹)',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            const Text(
              'Applied to vendors with no custom fee. Vendors with their own fee keep it.',
              style: TextStyle(fontSize: 11, color: Colors.grey),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: feeCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                hintText: '0.00',
                prefixText: '₹ ',
                isDense: true,
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    final globalFee = double.tryParse(feeCtrl.text) ?? 0.0;
    feeCtrl.dispose();
    if (result != true) return;
    try {
      await ref.read(vendorsRepositoryProvider).markAllAsPreferred(
            globalFee: globalFee,
          );
      await ref.read(vendorsNotifierProvider.notifier).refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All active vendors marked as preferred.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    }
  }

  void _openCreate() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => VendorFormDialog(
        onSave: ({
          required businessName,
          ownerName,
          required phone,
          required email,
          required city,
          address,
          required status,
          required isActive,
          rating,
          latitude,
          longitude,
          commissionRate,
          required isPreferredVendor,
          required preferredVendorFee,
        }) async {
          await ref.read(vendorsNotifierProvider.notifier).createVendor(
                businessName: businessName,
                ownerName: ownerName,
                phone: phone,
                email: email,
                city: city,
                address: address,
                status: status,
                isActive: isActive,
                rating: rating,
                latitude: latitude,
                longitude: longitude,
                commissionRate: commissionRate ?? 0.0,
                isPreferredVendor: isPreferredVendor,
                preferredVendorFee: preferredVendorFee,
              );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Vendor added successfully')),
            );
          }
        },
      ),
    );
  }

  Future<void> _confirmDelete(Vendor vendor) async {
    // Fetch active service count first so the warning is accurate.
    final serviceCount = await ref
        .read(vendorsRepositoryProvider)
        .fetchVendorActiveServiceCount(vendor.id);
    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Delete Vendor'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Are you sure you want to delete "${vendor.businessName}"?'),
            if (serviceCount > 0) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.error.withOpacity(0.3)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        color: AppColors.error, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'This vendor has $serviceCount active '
                        '${serviceCount == 1 ? 'service' : 'services'} listed on the customer platform. '
                        'Deleting will remove all of them from customers and assignment.',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            const Text(
              'The vendor will be removed and logged out, while all booking and financial history will be preserved.',
              style: TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(vendorsNotifierProvider.notifier)
          .deleteVendor(vendor.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vendor deleted')),
      );
    } catch (e) {
      if (mounted) {
        showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            title: const Text('Delete Failed'),
            content: Text(e.toString()),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    }
  }

  Future<void> _openDeletedVendorsDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _DeletedVendorsDialog(ref: ref),
    );
  }

  Future<void> _toggle(Vendor vendor) async {
    if (vendor.isActive) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: const Text('Deactivate Vendor'),
          content: Text(
            'Are you sure you want to deactivate "${vendor.businessName}"?\n\n'
            'They will no longer be able to receive or accept bookings.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style:
                  FilledButton.styleFrom(backgroundColor: AppColors.error),
              child: const Text('Deactivate'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    try {
      await ref
          .read(vendorsNotifierProvider.notifier)
          .toggleActive(vendor.id, currentIsActive: vendor.isActive);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Update failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _notifyVendor(Vendor vendor) async {
    if (_notifyingIds.contains(vendor.id)) return;
    setState(() => _notifyingIds.add(vendor.id));
    try {
      await ref
          .read(vendorsNotifierProvider.notifier)
          .notifyVendorToCompleteProfile(vendor.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Profile reminder sent to ${vendor.phone}',
            ),
            backgroundColor: const Color(0xFF38A169),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to send notification: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _notifyingIds.remove(vendor.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(vendorsNotifierProvider);

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Responsive Header ─────────────────────────────────────────────
          LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final narrow = w < 650;
              final compact = w < 900;
              Widget buttons = Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  PermissionGuard(
                    permission: 'vendor.delete',
                    fallback: const SizedBox.shrink(),
                    child: compact
                        ? Tooltip(
                            message: 'Deleted Vendors',
                            child: OutlinedButton(
                              onPressed: _openDeletedVendorsDialog,
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.all(10),
                                minimumSize: Size.zero,
                              ),
                              child: const Icon(
                                  Icons.restore_from_trash_rounded, size: 16),
                            ),
                          )
                        : OutlinedButton.icon(
                            onPressed: _openDeletedVendorsDialog,
                            icon: const Icon(Icons.restore_from_trash_rounded,
                                size: 16),
                            label: const Text('Deleted Vendors'),
                          ),
                  ),
                  PermissionGuard(
                    permission: 'vendor.create',
                    fallback: const SizedBox.shrink(),
                    child: compact
                        ? Tooltip(
                            message: 'Bulk Upload',
                            child: OutlinedButton(
                              onPressed: () => BulkUploadDialog.show(
                                context,
                                VendorBulkModule(),
                                onComplete: () => ref
                                    .read(vendorsNotifierProvider.notifier)
                                    .refresh(),
                              ),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.all(10),
                                minimumSize: Size.zero,
                              ),
                              child: const Icon(Icons.upload_file_rounded,
                                  size: 16),
                            ),
                          )
                        : OutlinedButton.icon(
                            onPressed: () => BulkUploadDialog.show(
                              context,
                              VendorBulkModule(),
                              onComplete: () => ref
                                  .read(vendorsNotifierProvider.notifier)
                                  .refresh(),
                            ),
                            icon: const Icon(Icons.upload_file_rounded,
                                size: 16),
                            label: const Text('Bulk Upload'),
                          ),
                  ),
                  PermissionGuard(
                    permission: 'vendor.update',
                    fallback: const SizedBox.shrink(),
                    child: compact
                        ? Tooltip(
                            message: 'Mark All Preferred',
                            child: OutlinedButton(
                              onPressed: _showMarkAllPreferredDialog,
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.all(10),
                                minimumSize: Size.zero,
                              ),
                              child: const Icon(Icons.star_rounded, size: 16),
                            ),
                          )
                        : OutlinedButton.icon(
                            onPressed: _showMarkAllPreferredDialog,
                            icon: const Icon(Icons.star_rounded, size: 16),
                            label: const Text('Mark All Preferred'),
                          ),
                  ),
                  PermissionGuard(
                    permission: 'vendor.create',
                    fallback: const SizedBox.shrink(),
                    child: compact
                        ? Tooltip(
                            message: 'Add Vendor',
                            child: FilledButton(
                              onPressed: _openCreate,
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                padding: const EdgeInsets.all(10),
                                minimumSize: Size.zero,
                              ),
                              child: const Icon(Icons.add_rounded, size: 18),
                            ),
                          )
                        : FilledButton.icon(
                            onPressed: _openCreate,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Add Vendor'),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10),
                            ),
                          ),
                  ),
                ],
              );
              return Flex(
                direction: narrow ? Axis.vertical : Axis.horizontal,
                crossAxisAlignment: narrow
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Vendors',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Manage vendor onboarding and lifecycle',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  if (narrow) const SizedBox(height: 12) else const Spacer(),
                  buttons,
                ],
              );
            },
          ),
          const SizedBox(height: 20),

          // ── Search + Filters ──────────────────────────────────────────────
          state.when(
            loading: () => const SizedBox.shrink(),
            error: (err, st) => const SizedBox.shrink(),
            data: (all) => Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // Search
                AdminSearchBar(
                  hintText: 'Search name, phone, email…',
                  width: 280,
                  onChanged: (q) => setState(() { _searchQuery = q; _page = 1; }),
                ),

                // City filter
                SizedBox(
                  width: 180,
                  child: DropdownButtonFormField<String>(
                    // ignore: deprecated_member_use
                    value: _cityFilter,
                    decoration: const InputDecoration(
                      hintText: 'Locality',
                      prefixIcon:
                          Icon(Icons.location_city_rounded, size: 18),
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('All Localities'),
                      ),
                      ..._uniqueCities(all).map(
                        (c) => DropdownMenuItem(
                          value: c,
                          child: Text(c),
                        ),
                      ),
                    ],
                    onChanged: (v) => setState(() { _cityFilter = v; _page = 1; }),
                    isExpanded: true,
                  ),
                ),

                // Status filter
                SizedBox(
                  width: 170,
                  child: DropdownButtonFormField<String>(
                    // ignore: deprecated_member_use
                    value: _statusFilter,
                    decoration: const InputDecoration(
                      hintText: 'Status',
                      prefixIcon: Icon(Icons.flag_rounded, size: 18),
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('Status'),
                      ),
                      ..._allStatuses.map(
                        (s) => DropdownMenuItem(
                          value: s,
                          child: Text(
                            _statusConfig[s]?.$1 ??
                                s[0].toUpperCase() + s.substring(1),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (v) => setState(() { _statusFilter = v; _page = 1; }),
                    isExpanded: true,
                  ),
                ),

                // Clear filters button
                if (_cityFilter != null || _statusFilter != null)
                  TextButton.icon(
                    onPressed: () => setState(() {
                      _cityFilter = null;
                      _statusFilter = null;
                      _page = 1;
                    }),
                    icon: const Icon(Icons.filter_alt_off_rounded,
                        size: 16),
                    label: const Text('Clear'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // ── Body ──────────────────────────────────────────────────────────
          Expanded(
            child: state.when(
              loading: () =>
                  const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline_rounded,
                        size: 48, color: AppColors.error),
                    const SizedBox(height: 12),
                    Text(
                      'Failed to load vendors',
                      style: TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      e.toString(),
                      style: TextStyle(
                          color: AppColors.textSecondary, fontSize: 13),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: () => ref
                          .read(vendorsNotifierProvider.notifier)
                          .refresh(),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
              data: (all) {
                final filtered = _applyFilters(all);
                if (all.isEmpty) {
                  return _EmptyState(
                    message: 'No vendors yet',
                    sub:
                        'Click "Add Vendor" to register the first one.',
                    onAdd: _openCreate,
                  );
                }
                if (filtered.isEmpty) {
                  return _EmptyState(
                    message: 'No vendors match your filters',
                    sub: 'Try adjusting your search or filters.',
                  );
                }
                final paged = filtered.skip((_page - 1) * _pageSize).take(_pageSize).toList();
                final areaNames = ref.watch(allVendorAreaNamesProvider).valueOrNull ?? {};
                return Column(
                  children: [
                    Expanded(
                      child: _VendorsTable(
                        searchQuery: _searchQuery,
                        vendors: paged,
                        totalCount: all.length,
                        vendorAreaNames: areaNames,
                        onDelete: _confirmDelete,
                        onToggle: _toggle,
                        onViewDetails: (v) =>
                            context.push('/dashboard/vendors/${v.id}'),
                        onNotify: _notifyVendor,
                        notifyingIds: _notifyingIds,
                      ),
                    ),
                    PaginationBar(
                      totalItems: filtered.length,
                      currentPage: _page,
                      pageSize: _pageSize,
                      onPageChanged: (p) => setState(() => _page = p),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ── Table ──────────────────────────────────────────────────────────────────────

class _VendorsTable extends StatelessWidget {
  final List<Vendor> vendors;
  final int totalCount;
  final Map<String, List<String>> vendorAreaNames;
  final void Function(Vendor) onDelete;
  final void Function(Vendor) onToggle;
  final void Function(Vendor) onViewDetails;
  final void Function(Vendor) onNotify;
  final Set<String> notifyingIds;
  final String searchQuery;

  const _VendorsTable({
    required this.vendors,
    required this.totalCount,
    required this.vendorAreaNames,
    required this.onDelete,
    required this.onToggle,
    required this.onViewDetails,
    required this.onNotify,
    required this.notifyingIds,
    this.searchQuery = '',
  });

  static const double _minTableWidth = 960;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final tableWidth = constraints.maxWidth < _minTableWidth
                      ? _minTableWidth
                      : constraints.maxWidth;
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: tableWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            color: AppColors.background,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            child: const Row(
                              children: [
                                _HeaderCell('Name', flex: 3),
                                _HeaderCell('Phone', flex: 2),
                                _HeaderCell('Tier', flex: 2),
                                _HeaderCell('Serving Areas', flex: 3),
                                _HeaderCell('Status', flex: 2),
                                _HeaderCell('Rating', flex: 1),
                                _HeaderCell('Created', flex: 2),
                                _HeaderCell('Actions', flex: 2,
                                    align: TextAlign.center),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Expanded(
                            child: ListView.separated(
                              key: const PageStorageKey<String>('vendors_list'),
                              itemCount: vendors.length,
                              separatorBuilder: (_, idx) =>
                                  const Divider(height: 1),
                              itemBuilder: (ctx, i) {
                                final v = vendors[i];
                                return _VendorRow(
                                  vendor: v,
                                  areaNames: vendorAreaNames[v.id] ?? [],
                                  onDelete: () => onDelete(v),
                                  onToggle: () => onToggle(v),
                                  onViewDetails: () => onViewDetails(v),
                                  onNotify: () => onNotify(v),
                                  isNotifying: notifyingIds.contains(v.id),
                                  searchQuery: searchQuery,
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Container(
              color: AppColors.background,
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 10),
              child: Text(
                vendors.length == totalCount
                    ? '${vendors.length} vendor${vendors.length == 1 ? '' : 's'}'
                    : '${vendors.length} of $totalCount vendor${totalCount == 1 ? '' : 's'}',
                style: TextStyle(
                    fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderCell extends StatelessWidget {
  final String label;
  final int flex;
  final TextAlign align;

  const _HeaderCell(this.label,
      {required this.flex, this.align = TextAlign.left});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      flex: flex,
      child: Text(
        label,
        textAlign: align,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: AppColors.textSecondary,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _VendorRow extends StatelessWidget {
  final Vendor vendor;
  final List<String> areaNames;
  final VoidCallback onDelete;
  final VoidCallback onToggle;
  final VoidCallback onViewDetails;
  final VoidCallback onNotify;
  final bool isNotifying;
  final String searchQuery;

  const _VendorRow({
    required this.vendor,
    required this.areaNames,
    required this.onDelete,
    required this.onToggle,
    required this.onViewDetails,
    required this.onNotify,
    this.isNotifying = false,
    this.searchQuery = '',
  });

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts[0][0].toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final createdStr = vendor.createdAt != null
        ? DateFormat('dd MMM yyyy').format(vendor.createdAt!)
        : '—';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          // Avatar + Business Name + Owner Name
          Expanded(
            flex: 3,
            child: Row(
              children: [
                _VendorAvatar(
                  imageUrl: vendor.profileImageUrl,
                  initials: _initials(vendor.businessName),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      HighlightedText(
                        text: vendor.businessName,
                        query: searchQuery,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (vendor.ownerName != null &&
                          vendor.ownerName!.isNotEmpty)
                        HighlightedText(
                          text: vendor.ownerName!,
                          query: searchQuery,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (vendor.vendorNumber != null) ...[
                        const SizedBox(height: 3),
                        GestureDetector(
                          onTap: onViewDetails,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withAlpha(20),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                  color: AppColors.primary.withAlpha(60),
                                  width: 1),
                            ),
                            child: Text(
                              vendor.vendorNumber!,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Phone
          Expanded(
            flex: 2,
            child: HighlightedText(
              text: vendor.phone,
              query: searchQuery,
              style: TextStyle(
                  fontSize: 13, color: AppColors.textPrimary),
              overflow: TextOverflow.ellipsis,
            ),
          ),

          // Tier Badge
          Expanded(
            flex: 2,
            child: _VendorTierPill(tier: vendor.vendorTier),
          ),

          // Serving Areas
          Expanded(
            flex: 3,
            child: areaNames.isEmpty
                ? Row(
                    children: [
                      Icon(Icons.location_off_rounded,
                          size: 13, color: AppColors.textSecondary),
                      const SizedBox(width: 4),
                      Text(
                        'None assigned',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ],
                  )
                : Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final name in areaNames.take(3))
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                                color:
                                    AppColors.primary.withValues(alpha: 0.25)),
                          ),
                          child: Text(
                            name,
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.primary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      if (areaNames.length > 3)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Text(
                            '+${areaNames.length - 3}',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),

          // Account status + availability
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _StatusBadge(status: vendor.status),
                const SizedBox(height: 4),
                _OnlineDot(isOnline: vendor.isOnline),
              ],
            ),
          ),

          // Rating
          Expanded(
            flex: 1,
            child: vendor.rating != null
                ? Row(
                    children: [
                      Icon(Icons.star_rounded,
                          size: 14, color: Colors.amber.shade600),
                      const SizedBox(width: 3),
                      Text(
                        vendor.rating!.toStringAsFixed(1),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  )
                : Text(
                    '—',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.textSecondary),
                  ),
          ),

          // Created
          Expanded(
            flex: 2,
            child: Text(
              createdStr,
              style: TextStyle(
                  fontSize: 13, color: AppColors.textSecondary),
            ),
          ),

          // Actions
          Expanded(
            flex: 2,
            child: Consumer(
              builder: (context, ref, _) {
                final canUpdate =
                    ref.watch(hasPermissionProvider('vendor.update'));
                final canDelete =
                    ref.watch(hasPermissionProvider('vendor.delete'));
                final profileIncomplete =
                    _isVendorProfileIncomplete(vendor);
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (canUpdate)
                      Transform.scale(
                        scale: 0.8,
                        child: Switch(
                          value: vendor.isActive,
                          onChanged: (_) => onToggle(),
                          activeThumbColor: AppColors.success,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    if (profileIncomplete)
                      isNotifying
                          ? const SizedBox(
                              width: 28,
                              height: 28,
                              child: Padding(
                                padding: EdgeInsets.all(6),
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFFDD6B20)),
                              ),
                            )
                          : IconButton(
                              onPressed: onNotify,
                              icon: const Icon(
                                  Icons.notifications_active_outlined,
                                  size: 16,
                                  color: Color(0xFFDD6B20)),
                              tooltip: 'Remind vendor to complete profile',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                            ),
                    IconButton(
                      onPressed: onViewDetails,
                      icon: Icon(Icons.open_in_new_rounded,
                          size: 16, color: AppColors.primary),
                      tooltip: 'View Details',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                          minWidth: 28, minHeight: 28),
                    ),
                    if (canDelete)
                      IconButton(
                        onPressed: onDelete,
                        icon: Icon(Icons.delete_outline_rounded,
                            size: 16, color: AppColors.error),
                        tooltip: 'Delete',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                            minWidth: 28, minHeight: 28),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _VendorAvatar extends StatelessWidget {
  const _VendorAvatar({required this.imageUrl, required this.initials});
  final String? imageUrl;
  final String initials;

  @override
  Widget build(BuildContext context) {
    return CircleAvatar(
      radius: 18,
      backgroundColor: AppColors.primaryLight,
      backgroundImage: imageUrl != null ? NetworkImage(imageUrl!) : null,
      onBackgroundImageError: imageUrl != null ? (err, st) {} : null,
      child: imageUrl == null
          ? Text(
              initials,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            )
          : null,
    );
  }
}

class _OnlineDot extends StatelessWidget {
  final bool isOnline;
  const _OnlineDot({required this.isOnline});

  @override
  Widget build(BuildContext context) {
    final color =
        isOnline ? const Color(0xFF38A169) : AppColors.textSecondary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          isOnline ? 'Online' : 'Offline',
          style: TextStyle(fontSize: 11, color: color),
        ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;
  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final cfg = _statusConfig[status];
    final label = cfg?.$1 ?? status;
    final color = cfg?.$2 ?? AppColors.textSecondary;
    final bg = cfg?.$3 ?? AppColors.background;

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration:
                  BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Empty state ────────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  final String message;
  final String sub;
  final VoidCallback? onAdd;

  const _EmptyState({
    required this.message,
    required this.sub,
    this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.store_outlined,
            size: 56,
            color: AppColors.textSecondary.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            sub,
            style: TextStyle(
                fontSize: 13, color: AppColors.textSecondary),
          ),
          if (onAdd != null) ...[
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add Vendor'),
              style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary),
            ),
          ],
        ],
      ),
    );
  }
}

class _VendorTierPill extends StatelessWidget {
  final VendorTier? tier;

  const _VendorTierPill({this.tier});

  @override
  Widget build(BuildContext context) {
    if (tier == null) {
      return Text(
        'Unranked',
        style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: tier!.color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: tier!.color.withValues(alpha: 0.3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(tier!.iconData, size: 14, color: tier!.color),
              const SizedBox(width: 4),
              Text(
                tier!.name,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: tier!.color,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DeletedVendorsDialog extends StatefulWidget {
  final WidgetRef ref;
  const _DeletedVendorsDialog({required this.ref});

  @override
  State<_DeletedVendorsDialog> createState() => _DeletedVendorsDialogState();
}

class _DeletedVendorsDialogState extends State<_DeletedVendorsDialog> {
  List<Map<String, dynamic>>? _deletedVendors;
  String? _error;
  bool _loading = true;
  String? _reactivatingId;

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
      final rows = await widget.ref
          .read(vendorsRepositoryProvider)
          .fetchDeletedVendors();
      if (mounted) {
        setState(() {
          _deletedVendors = rows;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _reactivate(Map<String, dynamic> row) async {
    final id = row['id'] as String;
    final name = (row['business_name'] as String?)?.isNotEmpty == true
        ? row['business_name'] as String
        : (row['phone'] as String? ?? 'Vendor');
    setState(() => _reactivatingId = id);
    try {
      await widget.ref
          .read(vendorsNotifierProvider.notifier)
          .reactivateVendor(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"$name" has been reactivated.')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _reactivatingId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Reactivation failed: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _reactivatingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('dd MMM yyyy, hh:mm a');
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: const Text('Deleted Vendors'),
      content: SizedBox(
        width: 560,
        height: 400,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Text(
                      'Failed to load deleted vendors:\n$_error',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.error),
                    ),
                  )
                : (_deletedVendors == null || _deletedVendors!.isEmpty)
                    ? Center(
                        child: Text(
                          'No deleted vendors.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _deletedVendors!.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final r = _deletedVendors![i];
                          final id = r['id'] as String;
                          final name =
                              (r['business_name'] as String?)?.isNotEmpty == true
                                  ? r['business_name'] as String
                                  : 'Unnamed Vendor';
                          final phone = r['phone'] as String? ?? '';
                          final vNum = r['vendor_number'] as String? ?? '';
                          final deletedAtRaw = r['deleted_at'] as String?;
                          final deletedAt = deletedAtRaw != null
                              ? DateTime.tryParse(deletedAtRaw)?.toLocal()
                              : null;
                          final isBusy = _reactivatingId == id;

                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            title: Text(
                              vNum.isNotEmpty ? '$name ($vNum)' : name,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              [
                                if (phone.isNotEmpty) phone,
                                if (deletedAt != null)
                                  'Deleted ${fmt.format(deletedAt)}',
                              ].join(' • '),
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            trailing: FilledButton.icon(
                              onPressed: isBusy ? null : () => _reactivate(r),
                              icon: isBusy
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.restore_rounded, size: 16),
                              label: const Text('Reactivate'),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.success,
                              ),
                            ),
                          );
                        },
                      ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

