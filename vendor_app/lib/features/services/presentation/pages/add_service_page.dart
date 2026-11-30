import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../auth/presentation/providers/auth_controller.dart';
import '../../domain/models/catalog_node.dart';
import '../providers/services_provider.dart';

// ── Colour palette mirrors services_page.dart ─────────────────────────────────
const _kAddCatColors = [
  Color(0xFF4A90D9), Color(0xFFE67E22), Color(0xFF27AE60),
  Color(0xFF8E44AD), Color(0xFFE74C3C), Color(0xFF16A085),
  Color(0xFFF39C12), Color(0xFF2980B9), Color(0xFFC0392B), Color(0xFF1ABC9C),
];

IconData _iconForAdd(String name) {
  final n = name.toLowerCase();
  if (n.contains('clean')) return Icons.cleaning_services_rounded;
  if (n.contains('ac') || n.contains('appliance')) return Icons.ac_unit_rounded;
  if (n.contains('plumb')) return Icons.plumbing_rounded;
  if (n.contains('pest')) return Icons.bug_report_rounded;
  if (n.contains('electric')) return Icons.electrical_services_rounded;
  if (n.contains('carpen')) return Icons.carpenter_rounded;
  if (n.contains('paint')) return Icons.format_paint_rounded;
  if (n.contains('garden') || n.contains('lawn')) return Icons.yard_rounded;
  if (n.contains('security') || n.contains('cctv')) return Icons.security_rounded;
  if (n.contains('repair') || n.contains('fix')) return Icons.build_rounded;
  return Icons.home_repair_service_rounded;
}

class AddServicePage extends ConsumerStatefulWidget {
  const AddServicePage({super.key});

  @override
  ConsumerState<AddServicePage> createState() => _AddServicePageState();
}

class _AddServicePageState extends ConsumerState<AddServicePage> {
  final Set<String> _selected = {};
  final _navStack = <({String id, String name})>[];

  String? get _currentParentId =>
      _navStack.isEmpty ? null : _navStack.last.id;

  void _pushNode(String id, String name) =>
      setState(() => _navStack.add((id: id, name: name)));

  void _popToRoot() => setState(() => _navStack.clear());

  void _popToIndex(int index) =>
      setState(() => _navStack.removeRange(index + 1, _navStack.length));

  @override
  Widget build(BuildContext context) {
    final treeAsync = ref.watch(catalogTreeForVendorProvider);
    final vendorServicesAsync = ref.watch(vendorServicesProvider);
    final assignState = ref.watch(assignServicesProvider);
    final isSaving = assignState.isLoading;

    ref.listen<AsyncValue<void>>(assignServicesProvider, (prev, next) {
      if (next is AsyncData && prev?.isLoading == true) {
        if (context.mounted) context.pop();
      } else if (next is AsyncError) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to add services: ${next.error}'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    });

    final alreadyAssignedIds =
        vendorServicesAsync.valueOrNull?.map((s) => s.serviceId).toSet() ??
            {};

    return Scaffold(
      appBar: AppBar(
        title: const Text('Add Services'),
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
      ),
      body: treeAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (nodes) {
          if (nodes.isEmpty) {
            return const Center(
              child: Text('No services available in the catalog.'),
            );
          }

          final childrenMap = <String?, List<CatalogNode>>{};
          for (final n in nodes) {
            childrenMap.putIfAbsent(n.parentId, () => []).add(n);
          }

          return AbsorbPointer(
            absorbing: isSaving,
            child: _buildTree(childrenMap, alreadyAssignedIds),
          );
        },
      ),
      bottomNavigationBar: _selected.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: FilledButton.icon(
                  onPressed: isSaving ? null : _assign,
                  icon: isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.add_rounded),
                  label: Text(
                    isSaving
                        ? 'Adding…'
                        : 'Add ${_selected.length} '
                            'Service${_selected.length > 1 ? 's' : ''}',
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildTree(
    Map<String?, List<CatalogNode>> childrenMap,
    Set<String> alreadyAssignedIds,
  ) {
    final children = childrenMap[_currentParentId] ?? [];
    if (children.isEmpty) {
      return const Center(
        child: Text('No services here',
            style: TextStyle(color: AppColors.textSecondary)),
      );
    }

    final categories = <CatalogNode>[];
    final leafServices = <CatalogNode>[];
    for (final child in children) {
      final hasChildren = childrenMap.containsKey(child.id);
      if (hasChildren) {
        categories.add(child);
      } else if (child.isBookable) {
        leafServices.add(child);
      }
    }

    final showServicesHeader = leafServices.isNotEmpty;
    final totalItems = categories.length +
        (showServicesHeader ? 1 + leafServices.length : 0);

    return Column(
      children: [
        if (_navStack.isNotEmpty) _buildBreadcrumb(),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 100),
            itemCount: totalItems,
            itemBuilder: (_, i) {
              // Category tiles
              if (i < categories.length) {
                final cat = categories[i];
                final catColor =
                    _kAddCatColors[i % _kAddCatColors.length];
                final childCount =
                    (childrenMap[cat.id] ?? []).length;
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 4),
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: catColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(_iconForAdd(cat.name),
                        size: 20, color: catColor),
                  ),
                  title: Text(
                    cat.name,
                    style: const TextStyle(
                        fontSize: 14.5, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '$childCount item${childCount == 1 ? '' : 's'}',
                    style: const TextStyle(
                        fontSize: 12.5, color: AppColors.textSecondary),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded,
                      size: 20, color: AppColors.textHint),
                  onTap: () => _pushNode(cat.id, cat.name),
                );
              }

              // Services section header
              if (showServicesHeader && i == categories.length) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                  child: Text(
                    categories.isEmpty ? 'Services' : 'Services at this level',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textHint,
                      letterSpacing: 0.5,
                    ),
                  ),
                );
              }

              // Service tiles
              final svcIdx =
                  i - categories.length - (showServicesHeader ? 1 : 0);
              final svc = leafServices[svcIdx];
              final isAssigned = alreadyAssignedIds.contains(svc.id);
              final isSelected = _selected.contains(svc.id);

              return CheckboxListTile(
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20, vertical: 2),
                value: isAssigned || isSelected,
                onChanged: isAssigned
                    ? null
                    : (_) => setState(() {
                          if (_selected.contains(svc.id)) {
                            _selected.remove(svc.id);
                          } else {
                            _selected.add(svc.id);
                          }
                        }),
                title: Text(
                  svc.name,
                  style: TextStyle(
                    fontSize: 14,
                    color: isAssigned
                        ? AppColors.textSecondary
                        : AppColors.textPrimary,
                  ),
                ),
                subtitle: svc.basePrice > 0
                    ? Text(
                        '₹${svc.basePrice.toStringAsFixed(0)}',
                        style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary),
                      )
                    : null,
                secondary: isAssigned
                    ? const Chip(
                        label: Text('Added',
                            style: TextStyle(fontSize: 11)),
                        padding: EdgeInsets.zero,
                        labelPadding:
                            EdgeInsets.symmetric(horizontal: 6),
                      )
                    : null,
                activeColor: AppColors.primary,
                checkboxShape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4)),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildBreadcrumb() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding:
            const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            GestureDetector(
              onTap: _popToRoot,
              child: const Text(
                'All',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.primary),
              ),
            ),
            for (int i = 0; i < _navStack.length; i++) ...[
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.chevron_right_rounded,
                    size: 16, color: AppColors.textHint),
              ),
              GestureDetector(
                onTap: i < _navStack.length - 1
                    ? () => _popToIndex(i)
                    : null,
                child: Text(
                  _navStack[i].name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: i == _navStack.length - 1
                        ? AppColors.textPrimary
                        : AppColors.primary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _assign() {
    final user = ref.read(currentVendorUserProvider);
    if (user == null) return;
    ref
        .read(assignServicesProvider.notifier)
        .assign(user.id, _selected.toList());
  }
}
