import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/confirmation_dialog.dart';
import '../../domain/models/assigned_service.dart';
import '../providers/services_provider.dart';

// ── Internal tree node ────────────────────────────────────────────────────────

class _DNode {
  _DNode(this.name, this.pathKey);
  final String name;
  final String pathKey;
  final Map<String, _DNode> children = {};
  final List<AssignedService> leafServices = [];

  int get totalCount =>
      leafServices.length +
      children.values.fold(0, (s, n) => s + n.totalCount);
}

List<String> _buildPath(String? parentName, Map<String, String?> parentOf) {
  if (parentName == null) return const [];
  final path = <String>[];
  String? cur = parentName;
  for (int i = 0; i < 20 && cur != null; i++) {
    path.insert(0, cur);
    cur = parentOf[cur];
  }
  return path;
}

_DNode _buildDodoTree(
    List<AssignedService> services, Map<String, String?> parentOf) {
  final root = _DNode('__root__', '__root__');
  for (final svc in services) {
    final path = _buildPath(svc.catalog.parentName, parentOf);
    var node = root;
    for (final segment in path) {
      final childKey = '${node.pathKey}|$segment';
      node =
          node.children.putIfAbsent(segment, () => _DNode(segment, childKey));
    }
    node.leafServices.add(svc);
  }
  return root;
}

// ── Main widget ───────────────────────────────────────────────────────────────

class DodoServicesTree extends ConsumerStatefulWidget {
  const DodoServicesTree({
    super.key,
    required this.services,
    required this.parentOf,
  });

  final List<AssignedService> services;
  final Map<String, String?> parentOf;

  @override
  ConsumerState<DodoServicesTree> createState() => _DodoServicesTreeState();
}

class _DodoServicesTreeState extends ConsumerState<DodoServicesTree> {
  final Set<String> _expandedKeys = {};

  void _toggle(String key) => setState(() {
        if (_expandedKeys.contains(key)) {
          _expandedKeys.remove(key);
        } else {
          _expandedKeys.add(key);
        }
      });

  Future<void> _removeService(AssignedService svc) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Remove Service',
        message: 'Remove "${svc.serviceName}" from your services?',
        confirmLabel: 'Remove',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(removeVendorServiceUseCaseProvider).call(svc.id);
    if (mounted) ref.invalidate(vendorServicesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final tree = _buildDodoTree(widget.services, widget.parentOf);
    final rootEntries = tree.children.entries.toList()
      ..sort((a, b) {
        if (a.key == 'Other') return 1;
        if (b.key == 'Other') return -1;
        return a.key.compareTo(b.key);
      });

    if (rootEntries.isEmpty) return const SizedBox.shrink();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
      children: [
        for (final entry in rootEntries)
          _DodoNodeTile(
            node: entry.value,
            depth: 0,
            expandedKeys: _expandedKeys,
            onToggle: _toggle,
            onRemove: _removeService,
          ),
      ],
    );
  }
}

// ── Category node tile (recursive) ───────────────────────────────────────────

class _DodoNodeTile extends StatelessWidget {
  const _DodoNodeTile({
    required this.node,
    required this.depth,
    required this.expandedKeys,
    required this.onToggle,
    required this.onRemove,
  });

  final _DNode node;
  final int depth;
  final Set<String> expandedKeys;
  final void Function(String) onToggle;
  final Future<void> Function(AssignedService) onRemove;

  bool get _isExpanded => expandedKeys.contains(node.pathKey);

  @override
  Widget build(BuildContext context) {
    final childNodes = node.children.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final services = node.leafServices;
    final hasContent = childNodes.isNotEmpty || services.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildRow(hasContent),
        if (_isExpanded) ...[
          for (final child in childNodes)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: _DodoNodeTile(
                node: child,
                depth: depth + 1,
                expandedKeys: expandedKeys,
                onToggle: onToggle,
                onRemove: onRemove,
              ),
            ),
          for (final svc in services)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: _DodoServiceTile(
                service: svc,
                depth: depth + 1,
                onRemove: () => onRemove(svc),
              ),
            ),
        ],
        const SizedBox(height: 2),
      ],
    );
  }

  Widget _buildRow(bool hasContent) {
    final indent = depth * 24.0;
    return Padding(
      padding: EdgeInsets.only(left: indent),
      child: Container(
        decoration: BoxDecoration(
          color: _rowColor(depth),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        child: InkWell(
          onTap: hasContent ? () => onToggle(node.pathKey) : null,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  child: hasContent
                      ? AnimatedRotation(
                          turns: _isExpanded ? 0.25 : 0,
                          duration: const Duration(milliseconds: 150),
                          child: const Icon(Icons.chevron_right,
                              size: 17, color: AppColors.textSecondary),
                        )
                      : null,
                ),
                const SizedBox(width: 6),
                Icon(
                  depth == 0
                      ? Icons.folder_rounded
                      : Icons.folder_open_rounded,
                  size: 15,
                  color: depth == 0 ? AppColors.primary : AppColors.primaryLight,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    node.name,
                    style: TextStyle(
                      fontSize: depth == 0 ? 14 : 13,
                      fontWeight:
                          depth == 0 ? FontWeight.w600 : FontWeight.w500,
                      color: AppColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                if (node.children.isNotEmpty)
                  _DChip(
                    '${node.children.length}',
                    AppColors.primary.withAlpha(20),
                    AppColors.primary,
                  ),
                if (node.totalCount > 0) ...[
                  const SizedBox(width: 4),
                  _DChip(
                    '${node.totalCount} svc',
                    AppColors.success.withAlpha(25),
                    AppColors.success,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _rowColor(int depth) {
    if (depth == 0) return AppColors.surface;
    if (depth == 1) return const Color(0xFFF0F4FF);
    return const Color(0xFFF5F7FA);
  }
}

// ── Service leaf tile ─────────────────────────────────────────────────────────

class _DodoServiceTile extends StatelessWidget {
  const _DodoServiceTile({
    required this.service,
    required this.depth,
    required this.onRemove,
  });

  final AssignedService service;
  final int depth;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final indent = depth * 24.0;
    final s = service;

    return Padding(
      padding: EdgeInsets.only(left: indent),
      child: Container(
        decoration: BoxDecoration(
          color: s.isActive
              ? const Color(0xFFF5F7FA)
              : AppColors.error.withAlpha(10),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: s.isActive
                ? AppColors.border
                : AppColors.error.withAlpha(60),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              const SizedBox(width: 24),
              Icon(
                Icons.home_repair_service_rounded,
                size: 14,
                color:
                    s.isActive ? AppColors.textSecondary : AppColors.error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  s.serviceName,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              _DChip(
                '₹${s.basePrice.toStringAsFixed(0)}',
                const Color(0xFFEBF8F0),
                AppColors.success,
              ),
              if (!s.isActive) ...[
                const SizedBox(width: 4),
                _DChip(
                    'Inactive', AppColors.error.withAlpha(20), AppColors.error),
              ],
              const SizedBox(width: 4),
              IconButton(
                icon: const Icon(Icons.delete_outline,
                    size: 16, color: AppColors.error),
                tooltip: 'Remove',
                visualDensity: VisualDensity.compact,
                onPressed: onRemove,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Badge chip ────────────────────────────────────────────────────────────────

class _DChip extends StatelessWidget {
  const _DChip(this.label, this.bg, this.fg);
  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(label,
          style: TextStyle(
              fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}
