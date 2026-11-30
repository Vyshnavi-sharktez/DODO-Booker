import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/admin_search_bar.dart';
import '../../../../core/widgets/pagination_bar.dart';
import '../../application/providers/vendor_service_requests_providers.dart';
import '../../domain/models/vendor_service_request.dart';
import '../widgets/service_request_detail_dialog.dart';

class VendorServiceRequestsPage extends ConsumerStatefulWidget {
  const VendorServiceRequestsPage({super.key});

  @override
  ConsumerState<VendorServiceRequestsPage> createState() =>
      _VendorServiceRequestsPageState();
}

class _VendorServiceRequestsPageState
    extends ConsumerState<VendorServiceRequestsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final requestsAsync = ref.watch(vendorServiceRequestsNotifierProvider);
    final cloneGroupsAsync = ref.watch(dodoCloneGroupsProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header ──────────────────────────────────────────────────────
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Vendor Requests',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                      ),
                      const SizedBox(height: 4),
                      requestsAsync.when(
                        loading: () => const SizedBox.shrink(),
                        error: (_, __) => const SizedBox.shrink(),
                        data: (all) {
                          final pending = all
                              .where((r) => r.isPending || r.isPendingDeletion)
                              .toList();
                          if (pending.isEmpty) {
                            return Text(
                              'Manage vendor requests',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: AppColors.textSecondary),
                            );
                          }
                          final addCount =
                              pending.where((r) => r.isNewService && !r.isPendingDeletion).length;
                          final delCount = pending
                              .where((r) => r.isDeleteService || r.isPendingDeletion)
                              .length;
                          final otherCount =
                              pending.length - addCount - delCount;
                          final parts = <String>[
                            if (addCount > 0)
                              '$addCount addition${addCount == 1 ? '' : 's'}',
                            if (delCount > 0)
                              '$delCount removal${delCount == 1 ? '' : 's'}',
                            if (otherCount > 0)
                              '$otherCount update${otherCount == 1 ? '' : 's'}',
                          ];
                          final summary = parts.isNotEmpty
                              ? '${pending.length} pending review (${parts.join(', ')})'
                              : '${pending.length} pending review';
                          return Text(
                            summary,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: const Color(0xFFF59E0B),
                                  fontWeight: FontWeight.w600,
                                ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded),
                  tooltip: 'Refresh',
                  onPressed: () {
                    ref
                        .read(vendorServiceRequestsNotifierProvider.notifier)
                        .refresh();
                    ref.read(dodoCloneGroupsProvider.notifier).refresh();
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),

            // ── Top tabs ────────────────────────────────────────────────────
            Container(
              decoration: const BoxDecoration(
                border: Border(
                    bottom: BorderSide(color: AppColors.border, width: 0.8)),
              ),
              child: TabBar(
                controller: _tabController,
                labelColor: AppColors.primary,
                unselectedLabelColor: AppColors.textSecondary,
                indicatorColor: AppColors.primary,
                indicatorWeight: 2.5,
                labelStyle: const TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w600),
                unselectedLabelStyle:
                    const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                tabs: [
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.storefront_rounded, size: 16),
                        const SizedBox(width: 6),
                        const Text('Custom Services'),
                        const SizedBox(width: 6),
                        requestsAsync.whenOrNull(
                          data: (all) {
                            final c = all
                                .where((r) =>
                                    !r.isInstaHelp &&
                                    !r.isDodoCloneBulkPending &&
                                    (r.isPending || r.isPendingDeletion))
                                .length;
                            if (c == 0) return null;
                            return _TabBadge(count: c);
                          },
                        ) ?? const SizedBox.shrink(),
                      ],
                    ),
                  ),
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.flash_on_rounded, size: 16),
                        const SizedBox(width: 6),
                        const Text('InstaHelp Services'),
                        const SizedBox(width: 6),
                        requestsAsync.whenOrNull(
                          data: (all) {
                            final c = all
                                .where((r) =>
                                    r.isInstaHelp && r.isPending)
                                .length;
                            if (c == 0) return null;
                            return _TabBadge(count: c);
                          },
                        ) ?? const SizedBox.shrink(),
                      ],
                    ),
                  ),
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.copy_all_rounded, size: 16),
                        const SizedBox(width: 6),
                        const Text('DODO Clones'),
                        const SizedBox(width: 6),
                        cloneGroupsAsync.whenOrNull(
                          data: (groups) {
                            final c =
                                groups.where((g) => g.isActionable).length;
                            if (c == 0) return null;
                            return _TabBadge(count: c);
                          },
                        ) ?? const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ── Tab content ─────────────────────────────────────────────────
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: const [
                  _RequestsTab(isInstaHelp: false),
                  _RequestsTab(isInstaHelp: true),
                  _DodoCloneTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Generic tab (Custom Services or InstaHelp)
// ─────────────────────────────────────────────────────────────────────────────

class _RequestsTab extends ConsumerStatefulWidget {
  const _RequestsTab({required this.isInstaHelp});
  final bool isInstaHelp;

  @override
  ConsumerState<_RequestsTab> createState() => _RequestsTabState();
}

class _RequestsTabState extends ConsumerState<_RequestsTab>
    with AutomaticKeepAliveClientMixin {
  String _filter = 'all';
  String _searchQuery = '';
  int _page = 1;
  static const int _pageSize = 10;

  @override
  bool get wantKeepAlive => true;

  List<VendorServiceRequest> _applyFilters(List<VendorServiceRequest> all) {
    var list = all
        .where((r) => widget.isInstaHelp
            ? r.isInstaHelp
            : (!r.isInstaHelp && !r.isDodoCloneBulkPending))
        .toList();
    if (_filter != 'all') {
      list = list
          .where((r) => _filter == 'pending'
              ? (r.isPending || r.isPendingDeletion)
              : r.status == _filter)
          .toList();
    }
    if (_searchQuery.isNotEmpty) {
      list = list
          .where((r) =>
              r.serviceName.toLowerCase().contains(_searchQuery) ||
              r.vendorName.toLowerCase().contains(_searchQuery))
          .toList();
    }
    return list;
  }

  void _openDetail(VendorServiceRequest r) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => ServiceRequestDetailDialog(request: r),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final requestsAsync = ref.watch(vendorServiceRequestsNotifierProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AdminSearchBar(
          hintText: widget.isInstaHelp
              ? 'Search by mode or vendor name…'
              : 'Search by service or vendor name…',
          onChanged: (q) =>
              setState(() { _searchQuery = q.toLowerCase(); _page = 1; }),
        ),
        const SizedBox(height: 12),
        _FilterChips(
          filters: const [
            ('pending', 'Pending'),
            ('completed', 'Completed'),
            ('rejected', 'Rejected'),
            ('all', 'All'),
          ],
          selected: _filter,
          counts: requestsAsync.whenOrNull(
            data: (all) {
              final subset = all
                  .where((r) => widget.isInstaHelp
                      ? r.isInstaHelp
                      : (!r.isInstaHelp && !r.isDodoCloneBulkPending))
                  .toList();
              return {
                'all': subset.length,
                'pending': subset
                    .where((r) => r.isPending || r.isPendingDeletion)
                    .length,
                'completed': subset.where((r) => r.isCompleted).length,
                'rejected': subset.where((r) => r.isRejected).length,
              };
            },
          ),
          onSelect: (f) => setState(() { _filter = f; _page = 1; }),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: requestsAsync.when(
            loading: () =>
                const Center(child: CircularProgressIndicator()),
            error: (e, _) =>
                Center(child: Text('Error loading requests: $e')),
            data: (all) {
              final list = _applyFilters(all);
              if (list.isEmpty) {
                return _EmptyState(filter: _filter, query: _searchQuery);
              }
              final paged = list
                  .skip((_page - 1) * _pageSize)
                  .take(_pageSize)
                  .toList();
              return Column(
                children: [
                  Expanded(
                    child: widget.isInstaHelp
                        ? _InstaHelpTable(list: paged, onDetail: _openDetail)
                        : _CustomServiceTable(list: paged, onDetail: _openDetail),
                  ),
                  PaginationBar(
                    totalItems: list.length,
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
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Custom Services card list
// ─────────────────────────────────────────────────────────────────────────────

class _CustomServiceTable extends StatelessWidget {
  const _CustomServiceTable({required this.list, required this.onDetail});
  final List<VendorServiceRequest> list;
  final ValueChanged<VendorServiceRequest> onDetail;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: EdgeInsets.zero,
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) => _CustomServiceCard(
        request: list[i],
        onView: () => onDetail(list[i]),
      ),
    );
  }
}

class _CustomServiceCard extends StatelessWidget {
  const _CustomServiceCard({required this.request, required this.onView});
  final VendorServiceRequest request;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final isPrimary = r.isPending || r.isNeedsCatalog || r.isPendingDeletion;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: isPrimary
              ? const Color(0xFFF59E0B).withValues(alpha: 0.5)
              : AppColors.border,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          r.vendorName,
                          style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _RequestTypeChip(label: r.requestTypeLabel),
                      const SizedBox(width: 6),
                      _StatusChip(status: r.status),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (r.vendorCategoryName != null) ...[
                        const Icon(Icons.folder_rounded,
                            size: 13, color: AppColors.textSecondary),
                        const SizedBox(width: 4),
                        Text(
                          r.vendorCategoryName!,
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.textSecondary),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(Icons.chevron_right_rounded,
                              size: 13, color: AppColors.textSecondary),
                        ),
                      ],
                      Flexible(
                        child: Text(
                          r.serviceName,
                          style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    r.formattedDate,
                    style: const TextStyle(
                        fontSize: 11, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            TextButton(
              onPressed: onView,
              style: TextButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                visualDensity: VisualDensity.compact,
              ),
              child: Text(
                'View',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: isPrimary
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

// ─────────────────────────────────────────────────────────────────────────────
// InstaHelp table
// ─────────────────────────────────────────────────────────────────────────────

class _InstaHelpTable extends StatelessWidget {
  const _InstaHelpTable({required this.list, required this.onDetail});
  final List<VendorServiceRequest> list;
  final ValueChanged<VendorServiceRequest> onDetail;

  @override
  Widget build(BuildContext context) {
    return _TableCard(
      child: LayoutBuilder(
        builder: (context, constraints) => SizedBox(
          width: constraints.maxWidth,
          child: DataTable(
            headingRowColor: WidgetStatePropertyAll(AppColors.background),
            dataRowMinHeight: 56,
            dataRowMaxHeight: 72,
            columnSpacing: 24,
            horizontalMargin: 20,
            columns: const [
              DataColumn(label: Text('Vendor')),
              DataColumn(label: Text('Mode')),
              DataColumn(label: Text('Request Type')),
              DataColumn(label: Text('Status')),
              DataColumn(label: Text('Submitted')),
              DataColumn(label: Text('Actions')),
            ],
            rows: list.map((r) {
              return DataRow(cells: [
                DataCell(Text(
                  r.vendorName,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w500),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                )),
                DataCell(Text(
                  r.serviceName,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w500),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                )),
                DataCell(_RequestTypeChip(label: r.requestTypeLabel)),
                DataCell(_StatusChip(status: r.status)),
                DataCell(Text(
                  r.formattedDate,
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textSecondary),
                )),
                DataCell(_ReviewButton(
                  isPrimary: r.isPending,
                  onTap: () => onDetail(r),
                )),
              ]);
            }).toList(),
          ),
        ),
      ),
    );
  }
}

class _TableCard extends StatelessWidget {
  const _TableCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SingleChildScrollView(child: child),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared widgets
// ─────────────────────────────────────────────────────────────────────────────

class _TabBadge extends StatelessWidget {
  const _TabBadge({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: const Color(0xFFF59E0B),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Text(
        '$count',
        style: const TextStyle(
            fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white),
      ),
    );
  }
}

class _ReviewButton extends StatelessWidget {
  const _ReviewButton({required this.isPrimary, required this.onTap});
  final bool isPrimary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        visualDensity: VisualDensity.compact,
      ),
      child: Text(
        'View',
        style: TextStyle(
          fontSize: 12,
          color: isPrimary ? AppColors.primary : AppColors.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({
    required this.filters,
    required this.selected,
    required this.counts,
    required this.onSelect,
  });

  final List<(String, String)> filters;
  final String selected;
  final Map<String, int>? counts;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: filters.map((entry) {
          final (key, label) = entry;
          final count = counts?[key];
          final isSelected = selected == key;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilterChip(
              label: Text(
                count != null ? '$label ($count)' : label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? Colors.white : AppColors.textSecondary,
                ),
              ),
              selected: isSelected,
              onSelected: (_) => onSelect(key),
              selectedColor: AppColors.primary,
              backgroundColor: AppColors.background,
              checkmarkColor: Colors.white,
              side: BorderSide(
                  color: isSelected ? AppColors.primary : AppColors.border),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'needs_catalog'   => ('Needs Catalog', AppColors.primary),
      'completed'       => ('Completed', AppColors.success),
      'rejected'        => ('Rejected', AppColors.error),
      'pending_deletion'=> ('Pending Deletion', const Color(0xFFF59E0B)),
      'deleted'         => ('Deleted', AppColors.error),
      _                 => ('Pending', const Color(0xFFF59E0B)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

class _RequestTypeChip extends StatelessWidget {
  const _RequestTypeChip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = switch (label) {
      'Price Change'                                   => AppColors.primary,
      'Deletion' || 'Deletion Request' ||
      'Delete Duration' || 'Delete Activity'           => AppColors.error,
      'Edit Proposal' || 'Edit Duration' ||
      'Edit Activity' || 'Slot Config' ||
      'Financial Config'                               => const Color(0xFFF59E0B),
      _                                                => AppColors.success,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
            fontSize: 10, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// DODO Clones tab
// ─────────────────────────────────────────────────────────────────────────────

class _DodoCloneTab extends ConsumerStatefulWidget {
  const _DodoCloneTab();

  @override
  ConsumerState<_DodoCloneTab> createState() => _DodoCloneTabState();
}

class _DodoCloneTabState extends ConsumerState<_DodoCloneTab>
    with AutomaticKeepAliveClientMixin {
  String _filter = 'all';

  @override
  bool get wantKeepAlive => true;

  void _openDetail(DodoCloneGroup group) {
    showDialog<void>(
      context: context,
      builder: (_) => _DodoCloneDetailDialog(group: group),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final groupsAsync = ref.watch(dodoCloneGroupsProvider);

    return groupsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (all) {
        final counts = {
          'all': all.length,
          'pending': all.where((g) => g.isActionable).length,
          'completed': all.where((g) => g.isCompleted).length,
          'rejected': all.where((g) => g.isRejected).length,
        };
        final groups = _filter == 'all'
            ? all
            : _filter == 'pending'
                ? all.where((g) => g.isActionable).toList()
                : all.where((g) => g.status == _filter).toList();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _FilterChips(
              filters: const [
                ('pending', 'Pending'),
                ('completed', 'Completed'),
                ('rejected', 'Rejected'),
                ('all', 'All'),
              ],
              selected: _filter,
              counts: counts,
              onSelect: (f) => setState(() => _filter = f),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: groups.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.check_circle_outline_rounded,
                              size: 56, color: AppColors.textSecondary),
                          const SizedBox(height: 12),
                          Text(_filter == 'all'
                              ? 'No DODO clone requests'
                              : 'No $_filter requests'),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: groups.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) => _DodoCloneCard(
                        group: groups[i],
                        onView: () => _openDetail(groups[i]),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _DodoCloneCard extends StatelessWidget {
  const _DodoCloneCard({required this.group, required this.onView});
  final DodoCloneGroup group;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context) {
    final requestTypeLabel =
        group.isDeletionRequest ? 'Removal Request' : 'Addition Request';
    final requestTypeColor =
        group.isDeletionRequest ? AppColors.error : AppColors.success;

    final (statusLabel, statusColor) = switch (group.status) {
      'completed' => (
          group.isDeletionRequest ? 'Removal Approved' : 'Addition Approved',
          AppColors.success,
        ),
      'rejected' => (
          group.isDeletionRequest ? 'Removal Rejected' : 'Addition Rejected',
          AppColors.error,
        ),
      'pending_deletion' => ('Pending Removal', const Color(0xFFF59E0B)),
      _ => (
          group.isDeletionRequest ? 'Pending Removal' : 'Pending Addition',
          const Color(0xFFF59E0B),
        ),
    };

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: group.isActionable
              ? const Color(0xFFF59E0B).withValues(alpha: 0.5)
              : AppColors.border,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          group.vendorName,
                          style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _Chip(
                        label: group.categoryName,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 6),
                      _Chip(
                        label: requestTypeLabel,
                        color: requestTypeColor,
                      ),
                      const SizedBox(width: 6),
                      _Chip(label: statusLabel, color: statusColor),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${group.serviceCount} service${group.serviceCount == 1 ? '' : 's'} · '
                    'Submitted ${DateFormat('dd MMM yyyy').format(group.submittedAt.toLocal())}',
                    style: const TextStyle(
                        fontSize: 11.5, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            TextButton(
              onPressed: onView,
              style: TextButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                visualDensity: VisualDensity.compact,
              ),
              child: Text(
                'View',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: group.isActionable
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

// ── Shared tiny chip ──────────────────────────────────────────────────────────

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

// ── DODO Clone detail dialog ──────────────────────────────────────────────────

class _DodoCloneDetailDialog extends ConsumerStatefulWidget {
  const _DodoCloneDetailDialog({required this.group});
  final DodoCloneGroup group;

  @override
  ConsumerState<_DodoCloneDetailDialog> createState() =>
      _DodoCloneDetailDialogState();
}

class _DodoCloneDetailDialogState
    extends ConsumerState<_DodoCloneDetailDialog> {
  bool _busy = false;
  bool _showRejectField = false;
  final _reasonCtrl = TextEditingController();

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _approve() async {
    setState(() => _busy = true);
    try {
      await ref.read(dodoCloneGroupsProvider.notifier).approve(
            widget.group.vendorId,
            widget.group.vendorCategoryId,
            requestType: widget.group.requestType,
          );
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

  Future<void> _reject() async {
    setState(() => _busy = true);
    try {
      await ref.read(dodoCloneGroupsProvider.notifier).reject(
            widget.group.vendorId,
            widget.group.vendorCategoryId,
            reason: _reasonCtrl.text.trim(),
            requestType: widget.group.requestType,
          );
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

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(g.vendorName,
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700)),
                            ),
                            const SizedBox(width: 8),
                            _Chip(
                              label: g.isDeletionRequest
                                  ? 'Removal Request'
                                  : 'Addition Request',
                              color: g.isDeletionRequest
                                  ? AppColors.error
                                  : AppColors.success,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(Icons.folder_rounded,
                                size: 14, color: AppColors.textSecondary),
                            const SizedBox(width: 4),
                            Text(g.categoryName,
                                style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.textSecondary)),
                            const SizedBox(width: 10),
                            Text(
                              '${g.serviceCount} service${g.serviceCount == 1 ? '' : 's'}',
                              style: const TextStyle(
                                  fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 12),

              // Service list
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: g.serviceNames
                        .map((name) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Padding(
                                    padding: EdgeInsets.only(top: 5, right: 8),
                                    child: CircleAvatar(
                                      radius: 3,
                                      backgroundColor: AppColors.textSecondary,
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(name,
                                        style: const TextStyle(
                                            fontSize: 13,
                                            color: AppColors.textPrimary)),
                                  ),
                                ],
                              ),
                            ))
                        .toList(),
                  ),
                ),
              ),

              if (_showRejectField) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Rejection reason (optional)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  maxLines: 2,
                ),
              ],

              const SizedBox(height: 20),

              // Actions
              if (g.isActionable)
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!_showRejectField)
                      OutlinedButton(
                        onPressed:
                            _busy ? null : () => setState(() => _showRejectField = true),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.error,
                          side: const BorderSide(color: AppColors.error),
                        ),
                        child: const Text('Reject'),
                      )
                    else ...[
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                  _showRejectField = false;
                                  _reasonCtrl.clear();
                                }),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _busy ? null : _reject,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.error,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 40),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: _busy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Text('Confirm Reject'),
                      ),
                    ],
                    if (!_showRejectField) ...[
                      const SizedBox(width: 10),
                      ElevatedButton(
                        onPressed: _busy ? null : _approve,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: g.isPendingDeletion
                              ? AppColors.error
                              : AppColors.success,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 40),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: _busy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : Text(g.isPendingDeletion
                                ? 'Approve Removal'
                                : 'Approve Addition'),
                      ),
                    ],
                  ],
                )
              else
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter, required this.query});
  final String filter;
  final String query;

  @override
  Widget build(BuildContext context) {
    final message = query.isNotEmpty
        ? 'No requests match "$query"'
        : filter == 'all'
            ? 'No requests yet'
            : 'No ${filter == 'needs_catalog' ? 'needs-catalog' : filter} requests';

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.inbox_outlined,
              size: 56, color: AppColors.textSecondary),
          const SizedBox(height: 12),
          Text(message, style: Theme.of(context).textTheme.titleMedium),
          if (filter == 'all' && query.isEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Vendor requests will appear here once submitted.',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}
