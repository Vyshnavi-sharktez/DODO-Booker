import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/admin_search_bar.dart';
import '../../../../core/widgets/clickable.dart';
import '../../../../core/widgets/highlighted_text.dart';
import '../../application/providers/customer_search_providers.dart';
import '../../application/providers/customers_providers.dart';
import '../../domain/models/customer.dart';
import '../../domain/models/customer_search_record.dart';
import '../widgets/customer_create_dialog.dart';
import '../widgets/customer_edit_dialog.dart';
import '../../../bulk_upload/data/modules/customer_bulk_module.dart';
import '../../../bulk_upload/presentation/bulk_upload_dialog.dart';
import '../../../../core/rbac/permission_guard.dart';
import '../../../../core/widgets/pagination_bar.dart';

final _dateFmtShort = DateFormat('dd MMM yyyy');

// ── Filter enum ───────────────────────────────────────────────────────────────

enum _StatusFilter { all, active, inactive }

// ── Page ──────────────────────────────────────────────────────────────────────

class CustomersPage extends ConsumerStatefulWidget {
  const CustomersPage({super.key});

  @override
  ConsumerState<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends ConsumerState<CustomersPage> {
  String _searchQuery = '';
  _StatusFilter _statusFilter = _StatusFilter.all;
  int _page = 1;
  static const int _pageSize = 10;

  @override
  void dispose() {
    super.dispose();
  }

  // ── Filtering ──────────────────────────────────────────────────────────────

  List<Customer> _applyFilters(
      List<Customer> all, Map<String, CustomerSearchRecord>? index) {
    var result = all;
    if (_searchQuery.isNotEmpty) {
      result = result.where((c) {
        final record = index?[c.id];
        return record != null
            ? record.matches(_searchQuery)
            : _basicMatch(c, _searchQuery.toLowerCase());
      }).toList();
    }
    switch (_statusFilter) {
      case _StatusFilter.active:
        result = result.where((c) => c.isActive).toList();
      case _StatusFilter.inactive:
        result = result.where((c) => !c.isActive).toList();
      case _StatusFilter.all:
        break;
    }
    return result;
  }

  bool _basicMatch(Customer c, String q) =>
      c.fullName.toLowerCase().contains(q) ||
      c.phone.toLowerCase().contains(q) ||
      c.email.toLowerCase().contains(q) ||
      c.id.toLowerCase().contains(q) ||
      (c.customerNumber?.toLowerCase().contains(q) ?? false);

  // ── Actions ────────────────────────────────────────────────────────────────

  void _openCreate() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CustomerCreateDialog(
        onSave: ({
          required fullName,
          required phone,
          required email,
          profileImageUrl,
          required isActive,
          required addresses,
        }) async {
          await ref.read(customersNotifierProvider.notifier).createCustomer(
                fullName: fullName,
                phone: phone,
                email: email,
                profileImageUrl: profileImageUrl,
                isActive: isActive,
                addresses: addresses,
              );
          ref.invalidate(customerSearchIndexProvider);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Customer created successfully')),
            );
          }
        },
      ),
    );
  }

  void _openDetails(Customer c) {
    context.push('/dashboard/customers/${c.id}');
  }

  void _openEdit(Customer c) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CustomerEditDialog(
        customer: c,
        onSave: ({
          required fullName,
          required phone,
          required email,
          profileImageUrl,
          required isActive,
        }) async {
          await ref
              .read(customersNotifierProvider.notifier)
              .updateCustomer(
                c.id,
                fullName: fullName,
                phone: phone,
                email: email,
                profileImageUrl: profileImageUrl,
                isActive: isActive,
              );
          ref.invalidate(customerSearchIndexProvider);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                  content: Text('Customer updated successfully')),
            );
          }
        },
      ),
    );
  }

  Future<void> _confirmDelete(Customer c) async {
    bool hasBookings;
    try {
      hasBookings = await ref
          .read(customersRepositoryProvider)
          .hasBookings(c.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not check booking history: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return;
    }

    if (!mounted) return;

    if (hasBookings) {
      final deactivate = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: const Text('Cannot Permanently Delete'),
          content: Text(
            '"${c.fullName}" has booking history.\n\n'
            'Permanently deleting this customer would break historical records. '
            'Would you like to deactivate them instead? '
            'Deactivated customers are hidden from active listings but all their history is preserved.',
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
      if (deactivate != true || !mounted) return;
      if (c.isActive) {
        await _toggleActive(c);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('"${c.fullName}" is already inactive.')),
        );
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Delete Customer'),
        content: Text(
          'Are you sure you want to permanently delete "${c.fullName}"?\n\n'
          'This will also remove their addresses, wishlist, and loyalty data. '
          'This action cannot be undone.',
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
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref
          .read(customersNotifierProvider.notifier)
          .deleteCustomer(c.id);
      ref.invalidate(customerSearchIndexProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('"${c.fullName}" deleted')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      if (msg.contains('BLOCKING_BOOKINGS') || msg.contains('BLOCKING_REFUNDS')) {
        final reason = msg.contains('BLOCKING_REFUNDS')
            ? '"${c.fullName}" has refund requests on record.\n\n'
              'Deleting would break financial records. '
              'Would you like to deactivate them instead?'
            : '"${c.fullName}" has booking history.\n\n'
              'Deleting would break historical records. '
              'Would you like to deactivate them instead?';
        final deactivate = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            title: const Text('Cannot Permanently Delete'),
            content: Text(reason),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                style: FilledButton.styleFrom(
                    backgroundColor: AppColors.error),
                child: const Text('Deactivate'),
              ),
            ],
          ),
        );
        if (deactivate == true && mounted) {
          if (c.isActive) {
            await _toggleActive(c);
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                  content: Text('"${c.fullName}" is already inactive.')),
            );
          }
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Delete failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _toggleActive(Customer c) async {
    try {
      await ref
          .read(customersNotifierProvider.notifier)
          .toggleActive(c.id, currentIsActive: c.isActive);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              c.isActive
                  ? '${c.fullName} deactivated'
                  : '${c.fullName} activated',
            ),
          ),
        );
      }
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

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(customersNotifierProvider);
    final searchIndex = ref.watch(customerSearchIndexProvider).valueOrNull;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ────────────────────────────────────────────────────────
          Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Customers',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Manage customer accounts and profiles',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              PermissionGuard(
                permission: 'customer.create',
                fallback: const SizedBox.shrink(),
                child: OutlinedButton.icon(
                  onPressed: () => BulkUploadDialog.show(
                    context,
                    CustomerBulkModule(),
                    onComplete: () =>
                        ref.read(customersNotifierProvider.notifier).refresh(),
                  ),
                  icon: const Icon(Icons.upload_file_rounded, size: 16),
                  label: const Text('Bulk Upload'),
                ),
              ),
              const SizedBox(width: 10),
              PermissionGuard(
                permission: 'customer.create',
                fallback: const SizedBox.shrink(),
                child: FilledButton.icon(
                  onPressed: _openCreate,
                  icon: const Icon(Icons.person_add_rounded, size: 16),
                  label: const Text('New Customer'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Stats cards ───────────────────────────────────────────────────
          state.when(
            loading: () => const SizedBox.shrink(),
            error: (e, st) => const SizedBox.shrink(),
            data: (all) => _StatsRow(customers: all),
          ),

          const SizedBox(height: 16),

          // ── Search + Filters ──────────────────────────────────────────────
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AdminSearchBar(
                hintText:
                    'Search name, phone, booking ID, service, vendor…',
                width: 360,
                onChanged: (q) => setState(() { _searchQuery = q; _page = 1; }),
              ),
              _FilterChip(
                label: 'All',
                selected: _statusFilter == _StatusFilter.all,
                onTap: () =>
                    setState(() { _statusFilter = _StatusFilter.all; _page = 1; }),
              ),
              _FilterChip(
                label: 'Active',
                selected: _statusFilter == _StatusFilter.active,
                color: AppColors.success,
                onTap: () =>
                    setState(() { _statusFilter = _StatusFilter.active; _page = 1; }),
              ),
              _FilterChip(
                label: 'Inactive',
                selected: _statusFilter == _StatusFilter.inactive,
                color: AppColors.error,
                onTap: () => setState(
                    () { _statusFilter = _StatusFilter.inactive; _page = 1; }),
              ),
            ],
          ),
          const SizedBox(height: 16),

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
                    Text('Failed to load customers',
                        style: TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text(e.toString(),
                        style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13),
                        textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: () => ref
                          .read(customersNotifierProvider.notifier)
                          .refresh(),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
              data: (all) {
                final filtered = _applyFilters(all, searchIndex);
                if (all.isEmpty) {
                  return const _EmptyState(
                    message: 'No customers yet',
                    sub:
                        'Customers will appear here once they register on the platform.',
                  );
                }
                if (filtered.isEmpty) {
                  return const _EmptyState(
                    message: 'No customers match your filters',
                    sub: 'Try adjusting your search or filters.',
                  );
                }
                final paged = filtered.skip((_page - 1) * _pageSize).take(_pageSize).toList();
                return Column(
                  children: [
                    Expanded(
                      child: _CustomersTable(
                        customers: paged,
                        totalCount: all.length,
                        searchQuery: _searchQuery,
                        onViewDetails: _openDetails,
                        onEdit: _openEdit,
                        onToggleActive: _toggleActive,
                        onDelete: _confirmDelete,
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

// ── Stats row ─────────────────────────────────────────────────────────────────

class _StatsRow extends StatelessWidget {
  final List<Customer> customers;

  const _StatsRow({required this.customers});

  @override
  Widget build(BuildContext context) {
    final total = customers.length;
    final active = customers.where((c) => c.isActive).length;
    final inactive = total - active;

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 600;
        final cards = [
          _StatCard(label: 'Total Customers', value: '$total', icon: Icons.people_rounded, color: AppColors.primary),
          _StatCard(label: 'Active', value: '$active', icon: Icons.check_circle_rounded, color: AppColors.success),
          _StatCard(label: 'Inactive', value: '$inactive', icon: Icons.cancel_rounded, color: AppColors.error),
        ];
        if (narrow) {
          final w = (constraints.maxWidth - 12) / 2;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: cards.map((c) => SizedBox(width: w, child: c)).toList(),
          );
        }
        return Row(children: [
          Expanded(child: cards[0]),
          const SizedBox(width: 12),
          Expanded(child: cards[1]),
          const SizedBox(width: 12),
          Expanded(child: cards[2]),
        ]);
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 20, color: color),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ],
        ),
    );
  }
}

// ── Filter chip ───────────────────────────────────────────────────────────────

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.selected,
    this.color = AppColors.primary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Clickable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: 0.1)
              : AppColors.background,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? color.withValues(alpha: 0.5)
                : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: selected ? color : AppColors.textSecondary,
            fontWeight:
                selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

// ── Table ─────────────────────────────────────────────────────────────────────

class _CustomersTable extends StatelessWidget {
  final List<Customer> customers;
  final int totalCount;
  final String searchQuery;
  final void Function(Customer) onViewDetails;
  final void Function(Customer) onEdit;
  final void Function(Customer) onToggleActive;
  final void Function(Customer) onDelete;

  const _CustomersTable({
    required this.customers,
    required this.totalCount,
    required this.searchQuery,
    required this.onViewDetails,
    required this.onEdit,
    required this.onToggleActive,
    required this.onDelete,
  });

  static const double _minTableWidth = 720;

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
                                SizedBox(width: 48),
                                _HCell('Customer', flex: 4),
                                _HCell('Phone', flex: 3),
                                _HCell('Email', flex: 4),
                                _HCell('Status', flex: 2),
                                _HCell('Joined', flex: 2),
                                _HCell('Actions', flex: 2,
                                    align: TextAlign.center),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Expanded(
                            child: ListView.separated(
                              key: const PageStorageKey<String>('customers_list'),
                              itemCount: customers.length,
                              separatorBuilder: (ctx, i) =>
                                  const Divider(height: 1),
                              itemBuilder: (ctx, i) {
                                return _CustomerRow(
                                  key: ValueKey(customers[i].id),
                                  customer: customers[i],
                                  searchQuery: searchQuery,
                                  onViewDetails: () =>
                                      onViewDetails(customers[i]),
                                  onEdit: () => onEdit(customers[i]),
                                  onToggleActive: () =>
                                      onToggleActive(customers[i]),
                                  onDelete: () => onDelete(customers[i]),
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
                customers.length == totalCount
                    ? '${customers.length} customer${customers.length == 1 ? '' : 's'}'
                    : '${customers.length} of $totalCount customer${totalCount == 1 ? '' : 's'}',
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

class _HCell extends StatelessWidget {
  final String label;
  final int flex;
  final TextAlign align;

  const _HCell(this.label,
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

class _CustomerRow extends StatelessWidget {
  final Customer customer;
  final String searchQuery;
  final VoidCallback onViewDetails;
  final VoidCallback onEdit;
  final VoidCallback onToggleActive;
  final VoidCallback onDelete;

  const _CustomerRow({
    super.key,
    required this.customer,
    required this.searchQuery,
    required this.onViewDetails,
    required this.onEdit,
    required this.onToggleActive,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = customer;
    final joinedStr =
        c.createdAt != null ? _dateFmtShort.format(c.createdAt!) : '—';

    return Padding(
      padding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          // Avatar
          SizedBox(
            width: 48,
            child: _RowAvatar(
                imageUrl: c.profileImageUrl, name: c.fullName),
          ),

          // Full Name
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HighlightedText(
                  text: c.fullName.isEmpty ? '—' : c.fullName,
                  query: searchQuery,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                Row(
                  children: [
                    if (c.customerNumber != null)
                      Container(
                        margin: const EdgeInsets.only(top: 2, right: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          c.customerNumber!,
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    if (c.authUserId == null)
                      Container(
                        margin: const EdgeInsets.only(top: 2),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'Admin Created',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primary,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),

          // Phone
          Expanded(
            flex: 3,
            child: HighlightedText(
              text: c.phone.isEmpty ? '—' : c.phone,
              query: searchQuery,
              style: TextStyle(
                  fontSize: 13, color: AppColors.textSecondary),
            ),
          ),

          // Email
          Expanded(
            flex: 4,
            child: HighlightedText(
              text: c.email.isEmpty ? '—' : c.email,
              query: searchQuery,
              style: TextStyle(
                  fontSize: 13, color: AppColors.textSecondary),
            ),
          ),

          // Status badge
          Expanded(
            flex: 2,
            child: _StatusBadge(isActive: c.isActive),
          ),

          // Joined date
          Expanded(
            flex: 2,
            child: Text(
              joinedStr,
              style: TextStyle(
                  fontSize: 12, color: AppColors.textSecondary),
            ),
          ),

          // Actions
          Expanded(
            flex: 2,
            child: Consumer(
              builder: (context, ref, _) {
                final canEdit =
                    ref.watch(hasPermissionProvider('customer.update'));
                final canDelete =
                    ref.watch(hasPermissionProvider('customer.delete'));
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      onPressed: onViewDetails,
                      icon: const Icon(Icons.visibility_rounded, size: 16),
                      tooltip: 'View Details',
                      color: AppColors.textSecondary,
                      visualDensity: VisualDensity.compact,
                    ),
                    if (canEdit) ...[
                      IconButton(
                        onPressed: onEdit,
                        icon: const Icon(Icons.edit_rounded, size: 16),
                        tooltip: 'Edit',
                        color: AppColors.accent,
                        visualDensity: VisualDensity.compact,
                      ),
                      IconButton(
                        onPressed: onToggleActive,
                        tooltip: c.isActive ? 'Deactivate' : 'Activate',
                        icon: Icon(
                          c.isActive
                              ? Icons.toggle_on_rounded
                              : Icons.toggle_off_rounded,
                          size: 20,
                          color: c.isActive
                              ? AppColors.success
                              : AppColors.textSecondary,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                    if (canDelete)
                      IconButton(
                        onPressed: onDelete,
                        icon: const Icon(Icons.delete_outline_rounded, size: 16),
                        tooltip: 'Delete',
                        color: AppColors.error,
                        visualDensity: VisualDensity.compact,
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

class _RowAvatar extends StatelessWidget {
  final String? imageUrl;
  final String name;

  const _RowAvatar({this.imageUrl, required this.name});

  @override
  Widget build(BuildContext context) {
    if (imageUrl != null && imageUrl!.isNotEmpty) {
      return CircleAvatar(
        radius: 16,
        backgroundImage: NetworkImage(imageUrl!),
        backgroundColor: AppColors.border,
        onBackgroundImageError: (e, st) {},
      );
    }
    return CircleAvatar(
      radius: 16,
      backgroundColor: AppColors.primary.withValues(alpha: 0.1),
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: AppColors.primary,
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final bool isActive;

  const _StatusBadge({required this.isActive});

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isActive
              ? AppColors.success.withValues(alpha: 0.1)
              : AppColors.error.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          isActive ? 'Active' : 'Inactive',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: isActive ? AppColors.success : AppColors.error,
          ),
        ),
      ),
    );
  }
}

// ── Empty state ───────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  final String message;
  final String sub;

  const _EmptyState({required this.message, required this.sub});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.people_outline_rounded,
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
          Text(sub,
              style: TextStyle(
                  fontSize: 13, color: AppColors.textSecondary),
              textAlign: TextAlign.center),
        ],
      ),
    );
  }
}
