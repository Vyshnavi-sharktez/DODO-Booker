import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/constants/app_colors.dart';
import '../../data/datasources/services_remote_datasource.dart';
import '../../domain/models/vendor_catalog_node_model.dart';
import '../../domain/models/vendor_category_model.dart';

// ── VendorHierarchyPicker ─────────────────────────────────────────────────────
// Replaces the old flat VendorCategoryPicker.
// Allows vendors to:
//   - Build and navigate their own multi-level category tree (My Hierarchy)
//   - Browse the DODO catalog tree and place service there (DODO Catalog)
//
// Returns a VendorPlacement (sealed: VendorNodePlacement | DodoCatalogPlacement)
// ─────────────────────────────────────────────────────────────────────────────

class VendorHierarchyPicker extends StatelessWidget {
  const VendorHierarchyPicker({
    super.key,
    required this.vendorId,
    required this.datasource,
    this.selected,
    required this.onSelect,
  });

  final String vendorId;
  final ServicesRemoteDatasource datasource;
  final VendorPlacement? selected;
  final ValueChanged<VendorPlacement?> onSelect;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _openSheet(context),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppColors.background,
          border: Border.all(
            color: selected != null
                ? AppColors.primary.withAlpha(160)
                : AppColors.border,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              selected is DodoCatalogPlacement
                  ? Icons.account_tree_rounded
                  : Icons.folder_rounded,
              size: 18,
              color: selected != null
                  ? AppColors.primary
                  : AppColors.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                selected?.displayPath ??
                    'Select or create a category (optional)',
                style: TextStyle(
                  fontSize: 13,
                  color: selected != null
                      ? AppColors.textPrimary
                      : AppColors.textHint,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (selected != null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(null),
                child: const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Icon(Icons.close,
                      size: 16, color: AppColors.textSecondary),
                ),
              )
            else
              const Icon(Icons.keyboard_arrow_down_rounded,
                  size: 20, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }

  Future<void> _openSheet(BuildContext context) async {
    final result = await showModalBottomSheet<VendorPlacement>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _HierarchyPickerSheet(
        vendorId: vendorId,
        datasource: datasource,
        selected: selected,
      ),
    );
    if (result != null) onSelect(result);
  }
}

// ── Bottom sheet with two tabs ────────────────────────────────────────────────

class _HierarchyPickerSheet extends StatefulWidget {
  const _HierarchyPickerSheet({
    required this.vendorId,
    required this.datasource,
    this.selected,
  });

  final String vendorId;
  final ServicesRemoteDatasource datasource;
  final VendorPlacement? selected;

  @override
  State<_HierarchyPickerSheet> createState() => _HierarchyPickerSheetState();
}

class _HierarchyPickerSheetState extends State<_HierarchyPickerSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;

  @override
  void initState() {
    super.initState();
    final startTab = widget.selected is DodoCatalogPlacement ? 1 : 0;
    _tab = TabController(length: 2, vsync: this, initialIndex: startTab);
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (ctx, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            // Handle
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            // Header row
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Row(
                children: [
                  const Text(
                    'Place Service In',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            // Tab bar
            TabBar(
              controller: _tab,
              labelColor: AppColors.primary,
              unselectedLabelColor: AppColors.textSecondary,
              indicatorColor: AppColors.primary,
              indicatorSize: TabBarIndicatorSize.label,
              labelStyle: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600),
              tabs: const [
                Tab(text: 'My Hierarchy'),
                Tab(text: 'DODO Catalog'),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: TabBarView(
                controller: _tab,
                children: [
                  _MyHierarchyTab(
                    vendorId: widget.vendorId,
                    datasource: widget.datasource,
                    selected: widget.selected is VendorNodePlacement
                        ? widget.selected as VendorNodePlacement
                        : null,
                    onSelect: (p) => Navigator.pop(ctx, p),
                  ),
                  _DodoCatalogTab(
                    datasource: widget.datasource,
                    selected: widget.selected is DodoCatalogPlacement
                        ? widget.selected as DodoCatalogPlacement
                        : null,
                    onSelect: (p) => Navigator.pop(ctx, p),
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

// ── My Hierarchy tab ─────────────────────────────────────────────────────────

class _MyHierarchyTab extends StatefulWidget {
  const _MyHierarchyTab({
    required this.vendorId,
    required this.datasource,
    this.selected,
    required this.onSelect,
  });

  final String vendorId;
  final ServicesRemoteDatasource datasource;
  final VendorNodePlacement? selected;
  final ValueChanged<VendorPlacement> onSelect;

  @override
  State<_MyHierarchyTab> createState() => _MyHierarchyTabState();
}

class _MyHierarchyTabState extends State<_MyHierarchyTab> {
  List<VendorCatalogNodeModel> _roots = [];
  bool _loading = true;

  // Navigation stack: list of node ids drilled into
  final List<VendorCatalogNodeModel> _stack = [];

  VendorCatalogNodeModel? get _currentNode =>
      _stack.isEmpty ? null : _stack.last;

  List<VendorCatalogNodeModel> get _currentChildren =>
      _currentNode?.children ?? _roots;

  String get _currentPath {
    if (_stack.isEmpty) return 'My Hierarchy';
    return _stack.map((n) => n.name).join(' › ');
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final flat = await widget.datasource.fetchVendorCatalogTree(widget.vendorId);
      final models = flat.map((m) {
        // fetchVendorCatalogTree doesn't include vendor_id in result rows
        return VendorCatalogNodeModel(
          id: m['id'] as String,
          vendorId: widget.vendorId,
          name: m['name'] as String,
          parentId: m['parent_id'] as String?,
          sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
          serviceCount: (m['service_count'] as num?)?.toInt() ?? 0,
        );
      }).toList();
      if (mounted) {
        setState(() {
          _roots = VendorCatalogNodeModel.buildTree(models);
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createNode(BuildContext context) async {
    final name = await _promptName(context, hint: 'e.g. Inspection');
    if (name == null || name.isEmpty || !mounted) return;

    // For root-level nodes: check if a global category with this name exists.
    if (_currentNode == null) {
      try {
        final globalCat = await widget.datasource.checkVcsGlobalCategory(
          name,
          widget.vendorId,
        );
        if (globalCat != null &&
            !(globalCat['already_joined'] as bool? ?? false) &&
            mounted) {
          final globalName = globalCat['name'] as String;
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('Join "$globalName"?'),
              content: const Text(
                'A category with this name already exists. '
                'Your services will appear alongside other vendors offering similar services.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Use Different Name'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text('Join "$globalName"'),
                ),
              ],
            ),
          );
          if (!mounted || confirmed != true) return;
        }
      } catch (_) {
        // If the check fails, proceed — backend handles global linking automatically.
      }
    }

    try {
      await widget.datasource.upsertVendorCatalogNode(
        vendorId: widget.vendorId,
        name: name,
        parentId: _currentNode?.id,
      );
      await _load();
    } catch (_) {}
  }

  Future<void> _deleteNode(
      BuildContext context, VendorCatalogNodeModel node) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${node.name}"?'),
        content: const Text(
            'This will also delete all subcategories inside it. Services placed here will become uncategorised.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: TextButton.styleFrom(
                  foregroundColor: Colors.red),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.datasource.deleteVendorCatalogNode(
          vendorId: widget.vendorId, nodeId: node.id);
      // If we're inside the deleted node, pop out
      if (_stack.any((n) => n.id == node.id)) {
        setState(() => _stack.clear());
      }
      await _load();
    } catch (_) {}
  }

  Future<String?> _promptName(BuildContext context,
      {String hint = 'Category name'}) async {
    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Category'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            hintText: hint,
            isDense: true,
            border:
                OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Create')),
        ],
      ),
    );
    ctrl.dispose();
    return result;
  }

  void _selectCurrentLevel() {
    final path = _currentPath;
    final nodeId = _currentNode?.id;
    if (nodeId == null) return; // can't select root
    widget.onSelect(
        VendorNodePlacement(nodeId: nodeId, displayPath: path));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: [
        // Breadcrumb + back
        if (_stack.isNotEmpty)
          Container(
            color: const Color(0xFFF7F7F7),
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => setState(() => _stack.removeLast()),
                  child: const Icon(Icons.arrow_back_ios_rounded,
                      size: 16, color: AppColors.textSecondary),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _currentPath,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textSecondary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        // "Place service here" tile (shown when drilled in)
        if (_currentNode != null)
          _PlaceHereTile(
            path: _currentPath,
            isSelected:
                widget.selected?.nodeId == _currentNode!.id,
            onTap: _selectCurrentLevel,
          ),
        // Children list
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              // Create new subcategory
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withAlpha(20),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.add_rounded,
                      color: AppColors.primary, size: 22),
                ),
                title: Text(
                  _stack.isEmpty
                      ? 'Create New Category'
                      : 'Add Subcategory Here',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary,
                  ),
                ),
                onTap: () => _createNode(context),
              ),
              const Divider(height: 1),
              if (_currentChildren.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: 32, horizontal: 24),
                  child: Text(
                    _stack.isEmpty
                        ? 'No categories yet.\nTap "Create New Category" to get started.'
                        : 'No subcategories yet.\nTap "Add Subcategory Here" to add one.',
                    style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary),
                    textAlign: TextAlign.center,
                  ),
                )
              else
                ..._currentChildren.map(
                  (node) => _NodeRow(
                    node: node,
                    isSelected:
                        widget.selected?.nodeId == node.id,
                    onTap: () => widget.onSelect(VendorNodePlacement(
                      nodeId: node.id,
                      displayPath: [
                        ..._stack.map((n) => n.name),
                        node.name
                      ].join(' › '),
                    )),
                    onDrill: node.children.isNotEmpty
                        ? () => setState(() => _stack.add(node))
                        : null,
                    onAddChild: () async {
                      setState(() => _stack.add(node));
                      await _createNode(context);
                    },
                    onDelete: () => _deleteNode(context, node),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlaceHereTile extends StatelessWidget {
  const _PlaceHereTile({
    required this.path,
    required this.isSelected,
    required this.onTap,
  });

  final String path;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        color: isSelected
            ? AppColors.primary.withAlpha(15)
            : const Color(0xFFFFF8E7),
        child: Row(
          children: [
            Icon(
              isSelected
                  ? Icons.check_circle_rounded
                  : Icons.place_rounded,
              size: 18,
              color: isSelected
                  ? AppColors.primary
                  : const Color(0xFFF59E0B),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isSelected
                    ? 'Service placed here ✓'
                    : 'Place service at this level',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isSelected
                      ? AppColors.primary
                      : const Color(0xFFF59E0B),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NodeRow extends StatelessWidget {
  const _NodeRow({
    required this.node,
    required this.isSelected,
    required this.onTap,
    this.onDrill,
    required this.onAddChild,
    required this.onDelete,
  });

  final VendorCatalogNodeModel node;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onDrill;
  final VoidCallback onAddChild;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      selected: isSelected,
      selectedColor: AppColors.primary,
      selectedTileColor: AppColors.primary.withAlpha(12),
      leading: _NodeAvatar(name: node.name, size: 40),
      title: Text(
        node.name,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
      subtitle: node.serviceCount > 0 || node.children.isNotEmpty
          ? Text(
              [
                if (node.serviceCount > 0)
                  '${node.serviceCount} service${node.serviceCount == 1 ? '' : 's'}',
                if (node.children.isNotEmpty)
                  '${node.children.length} subcategor${node.children.length == 1 ? 'y' : 'ies'}',
              ].join(' · '),
              style: const TextStyle(fontSize: 11.5),
            )
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isSelected)
            const Icon(Icons.check_circle_rounded,
                color: AppColors.primary, size: 20),
          // Drill into children
          if (node.children.isNotEmpty)
            GestureDetector(
              onTap: onDrill,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.chevron_right_rounded,
                    size: 20, color: AppColors.textSecondary),
              ),
            ),
          // Options menu
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert,
                size: 18, color: AppColors.textSecondary),
            itemBuilder: (_) => [
              const PopupMenuItem(
                  value: 'add_child',
                  child: Row(children: [
                    Icon(Icons.add_rounded, size: 16),
                    SizedBox(width: 8),
                    Text('Add Subcategory'),
                  ])),
              const PopupMenuItem(
                  value: 'delete',
                  child: Row(children: [
                    Icon(Icons.delete_outline_rounded,
                        size: 16, color: Colors.red),
                    SizedBox(width: 8),
                    Text('Delete',
                        style: TextStyle(color: Colors.red)),
                  ])),
            ],
            onSelected: (v) {
              if (v == 'add_child') onAddChild();
              if (v == 'delete') onDelete();
            },
          ),
        ],
      ),
      onTap: onTap,
    );
  }
}

// ── DODO Catalog tab ──────────────────────────────────────────────────────────

class _DodoCatalogTab extends StatefulWidget {
  const _DodoCatalogTab({
    required this.datasource,
    this.selected,
    required this.onSelect,
  });

  final ServicesRemoteDatasource datasource;
  final DodoCatalogPlacement? selected;
  final ValueChanged<VendorPlacement> onSelect;

  @override
  State<_DodoCatalogTab> createState() => _DodoCatalogTabState();
}

// Lightweight node for DODO catalog browsing
class _DodoNode {
  _DodoNode(this.id, this.name, this.parentId, this.isBookable);
  final String id;
  final String name;
  final String? parentId;
  final bool isBookable;
  final List<_DodoNode> children = [];
}

class _DodoCatalogTabState extends State<_DodoCatalogTab> {
  Map<String, _DodoNode> _nodesById = {};
  List<_DodoNode> _roots = [];
  bool _loading = true;

  final List<_DodoNode> _stack = [];

  List<_DodoNode> get _currentChildren =>
      _stack.isEmpty ? _roots : _stack.last.children;

  String get _currentPath =>
      _stack.isEmpty ? 'DODO Catalog' : _stack.map((n) => n.name).join(' › ');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await widget.datasource.fetchCatalogTreeForVendor();
      final allNodes = raw.map((m) => _DodoNode(
            m['id'] as String,
            m['name'] as String,
            m['parent_id'] as String?,
            (m['is_bookable'] as bool?) ?? false,
          )).toList();
      _nodesById = {for (final n in allNodes) n.id: n};
      for (final n in allNodes) {
        if (n.parentId != null && _nodesById.containsKey(n.parentId)) {
          _nodesById[n.parentId]!.children.add(n);
        }
      }
      final roots = allNodes
          .where((n) => n.parentId == null || !_nodesById.containsKey(n.parentId))
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      if (mounted) {
        setState(() {
          _roots = roots;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: [
        if (_stack.isNotEmpty)
          Container(
            color: const Color(0xFFF7F7F7),
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => setState(() => _stack.removeLast()),
                  child: const Icon(Icons.arrow_back_ios_rounded,
                      size: 16, color: AppColors.textSecondary),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _currentPath,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textSecondary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        // "Place here" banner when drilled in
        if (_stack.isNotEmpty)
          _PlaceHereTile(
            path: _currentPath,
            isSelected:
                widget.selected?.catalogNodeId == _stack.last.id,
            onTap: () => widget.onSelect(DodoCatalogPlacement(
              catalogNodeId: _stack.last.id,
              displayPath: _currentPath,
            )),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              if (_currentChildren.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(
                      vertical: 32, horizontal: 24),
                  child: Text(
                    'No subcategories.',
                    style: TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary),
                    textAlign: TextAlign.center,
                  ),
                )
              else
                ..._currentChildren.map(
                  (node) => ListTile(
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEDF2FF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.account_tree_rounded,
                          size: 20, color: Color(0xFF4361EE)),
                    ),
                    title: Text(node.name,
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500)),
                    selected: widget.selected?.catalogNodeId == node.id,
                    selectedColor: AppColors.primary,
                    selectedTileColor: AppColors.primary.withAlpha(12),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.selected?.catalogNodeId == node.id)
                          const Icon(Icons.check_circle_rounded,
                              color: AppColors.primary, size: 20),
                        if (node.children.isNotEmpty)
                          const Icon(Icons.chevron_right_rounded,
                              size: 20,
                              color: AppColors.textSecondary),
                      ],
                    ),
                    onTap: node.children.isNotEmpty
                        ? () => setState(() => _stack.add(node))
                        : () => widget.onSelect(DodoCatalogPlacement(
                              catalogNodeId: node.id,
                              displayPath: [
                                ..._stack.map((n) => n.name),
                                node.name,
                              ].join(' › '),
                            )),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Node avatar ───────────────────────────────────────────────────────────────

class _NodeAvatar extends StatelessWidget {
  const _NodeAvatar({required this.name, required this.size});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final hue = name.hashCode.abs() % 360;
    final bg = HSLColor.fromAHSL(1, hue.toDouble(), 0.45, 0.90).toColor();
    final fg = HSLColor.fromAHSL(1, hue.toDouble(), 0.50, 0.35).toColor();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.22),
      ),
      alignment: Alignment.center,
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: TextStyle(
          fontSize: size * 0.42,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

// ── Legacy VendorCategoryPicker (kept for backward compat) ────────────────────

class VendorCategoryPicker extends StatelessWidget {
  const VendorCategoryPicker({
    super.key,
    required this.vendorId,
    required this.datasource,
    this.selected,
    required this.onSelect,
  });

  final String vendorId;
  final ServicesRemoteDatasource datasource;
  final VendorCategoryModel? selected;
  final ValueChanged<VendorCategoryModel?> onSelect;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _openSheet(context),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppColors.background,
          border: Border.all(
            color: selected != null
                ? AppColors.primary.withAlpha(160)
                : AppColors.border,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            if (selected != null) ...[
              _CategoryAvatar(name: selected!.name, size: 24),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                selected?.name ?? 'Select or create a category (optional)',
                style: TextStyle(
                  fontSize: 13,
                  color: selected != null
                      ? AppColors.textPrimary
                      : AppColors.textHint,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (selected != null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(null),
                child: const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Icon(Icons.close,
                      size: 16, color: AppColors.textSecondary),
                ),
              )
            else
              const Icon(Icons.keyboard_arrow_down_rounded,
                  size: 20, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }

  Future<void> _openSheet(BuildContext context) async {
    final result = await showModalBottomSheet<VendorCategoryModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CategoryPickerSheet(
        vendorId: vendorId,
        datasource: datasource,
        selected: selected,
      ),
    );
    if (result != null) onSelect(result);
  }
}

// ── Bottom sheet: global category list + create new ──────────────────────────

class _CategoryPickerSheet extends StatefulWidget {
  const _CategoryPickerSheet({
    required this.vendorId,
    required this.datasource,
    this.selected,
  });

  final String vendorId;
  final ServicesRemoteDatasource datasource;
  final VendorCategoryModel? selected;

  @override
  State<_CategoryPickerSheet> createState() => _CategoryPickerSheetState();
}

class _CategoryPickerSheetState extends State<_CategoryPickerSheet> {
  List<VendorCategoryModel> _categories = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await widget.datasource.fetchMyVendorCategories();
      if (mounted) {
        setState(() {
          _categories = data.map(VendorCategoryModel.fromMap).toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.88,
      expand: false,
      builder: (ctx, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Row(
                children: [
                  const Text('Categories',
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      controller: scrollCtrl,
                      padding: const EdgeInsets.only(bottom: 24),
                      children: [
                        _CreateCategoryTile(
                            onTap: () => _showCreateForm(ctx)),
                        const Divider(
                            height: 1, indent: 16, endIndent: 16),
                        if (_categories.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(
                                vertical: 32, horizontal: 24),
                            child: Text(
                              'No categories yet.\nCreate the first one to organise your services.',
                              style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.textSecondary),
                              textAlign: TextAlign.center,
                            ),
                          )
                        else
                          ..._categories.map(
                            (cat) => _CategoryRow(
                              category: cat,
                              isSelected:
                                  widget.selected?.id == cat.id,
                              onTap: () => Navigator.pop(ctx, cat),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateForm(BuildContext sheetCtx) async {
    final result = await showDialog<VendorCategoryModel>(
      context: sheetCtx,
      builder: (_) => _CategoryFormDialog(
        vendorId: widget.vendorId,
        datasource: widget.datasource,
        existingCategories: _categories,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _categories.add(result));
    if (mounted) Navigator.pop(sheetCtx, result);
  }
}

class _CreateCategoryTile extends StatelessWidget {
  const _CreateCategoryTile({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: AppColors.primary.withAlpha(20),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(Icons.add_rounded, color: AppColors.primary, size: 22),
      ),
      title: Text(
        'Create New Category',
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppColors.primary,
        ),
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.category,
    required this.isSelected,
    required this.onTap,
  });

  final VendorCategoryModel category;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      selected: isSelected,
      selectedColor: AppColors.primary,
      selectedTileColor: AppColors.primary.withAlpha(12),
      leading:
          _CategoryAvatar(name: category.name, iconUrl: category.iconUrl, size: 40),
      title: Text(category.name,
          style:
              const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
      subtitle: category.serviceCount > 0
          ? Text(
              '${category.serviceCount} service${category.serviceCount == 1 ? '' : 's'} by you',
              style: const TextStyle(fontSize: 11.5),
            )
          : null,
      trailing: isSelected
          ? Icon(Icons.check_circle_rounded,
              color: AppColors.primary, size: 20)
          : null,
    );
  }
}

class _CategoryFormDialog extends StatefulWidget {
  const _CategoryFormDialog({
    required this.vendorId,
    required this.datasource,
    required this.existingCategories,
  });

  final String vendorId;
  final ServicesRemoteDatasource datasource;
  final List<VendorCategoryModel> existingCategories;

  @override
  State<_CategoryFormDialog> createState() => _CategoryFormDialogState();
}

class _CategoryFormDialogState extends State<_CategoryFormDialog> {
  late final TextEditingController _nameCtrl;
  final _picker = ImagePicker();
  Uint8List? _pickedBytes;
  String? _iconUrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickIcon() async {
    final file = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 70,
        maxWidth: 512,
        maxHeight: 512);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.length > 300 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Image too large. Maximum size is 300 KB.'),
        ));
      }
      return;
    }
    if (mounted) setState(() => _pickedBytes = bytes);
  }

  static String _normalize(String name) =>
      name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Category name is required');
      return;
    }
    final normalized = _normalize(name);
    final hasDuplicate = widget.existingCategories
        .any((c) => _normalize(c.name) == normalized);
    if (hasDuplicate) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('"$name" already exists'),
          content: const Text('Select it from the list instead.'),
          contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('OK'))
          ],
        ),
      );
      if (mounted) Navigator.of(context).pop();
      return;
    }
    // Check if a global category with this name already exists for a different vendor.
    try {
      final globalCat = await widget.datasource.checkVcsGlobalCategory(
        name,
        widget.vendorId,
      );
      if (globalCat != null &&
          !(globalCat['already_joined'] as bool? ?? false) &&
          mounted) {
        final globalName = globalCat['name'] as String;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Join "$globalName"?'),
            content: const Text(
              'A category with this name already exists. '
              'Your services will appear alongside other vendors offering similar services.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Use Different Name'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('Join "$globalName"'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
      }
    } catch (_) {
      // If the check fails, proceed normally — the backend handles global linking.
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      String? iconUrl = _iconUrl;
      if (_pickedBytes != null) {
        iconUrl = await widget.datasource.uploadCategoryIcon(
          vendorId: widget.vendorId,
          bytes: _pickedBytes!,
          mimeType: 'image/jpeg',
        );
      }
      final id = await widget.datasource.createVendorCategory(
        vendorId: widget.vendorId,
        name: name,
        iconUrl: iconUrl,
      );
      if (mounted) {
        Navigator.pop(context,
            VendorCategoryModel(id: id, name: name, iconUrl: iconUrl));
      }
    } catch (e) {
      if (!mounted) return;
      final isDuplicate = e.toString().contains('unique') ||
          e.toString().contains('duplicate') ||
          e.toString().contains('23505');
      if (isDuplicate) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('"$name" already exists'),
            content: const Text('Select it from the list instead.'),
            contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('OK'))
            ],
          ),
        );
        if (mounted) Navigator.of(context).pop();
      } else {
        setState(() {
          _saving = false;
          _error = 'Failed to save. Please try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final iconWidget = _pickedBytes != null
        ? ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: Image.memory(_pickedBytes!,
                width: 72, height: 72, fit: BoxFit.cover))
        : _iconUrl != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: Image.network(_iconUrl!,
                    width: 72,
                    height: 72,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Icon(
                        Icons.add_photo_alternate_outlined,
                        color: AppColors.primary,
                        size: 28)))
            : Icon(Icons.add_photo_alternate_outlined,
                color: AppColors.primary, size: 28);

    return AlertDialog(
      title: const Text('New Category'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: _pickIcon,
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: AppColors.primary.withAlpha(15),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: iconWidget,
            ),
          ),
          const SizedBox(height: 6),
          const Text('Tap to set icon (optional)',
              style: TextStyle(
                  fontSize: 11, color: AppColors.textSecondary)),
          const SizedBox(height: 16),
          TextField(
            controller: _nameCtrl,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'Category Name',
              hintText: 'e.g. Home Cleaning',
              isDense: true,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!,
                style:
                    const TextStyle(fontSize: 12, color: Colors.red)),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel')),
        TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Create')),
      ],
    );
  }
}

class _CategoryAvatar extends StatelessWidget {
  const _CategoryAvatar(
      {required this.name, this.iconUrl, required this.size});
  final String name;
  final String? iconUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (iconUrl != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.22),
        child: Image.network(iconUrl!,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _initial()),
      );
    }
    return _initial();
  }

  Widget _initial() {
    final hue = name.hashCode.abs() % 360;
    final bg =
        HSLColor.fromAHSL(1, hue.toDouble(), 0.45, 0.90).toColor();
    final fg =
        HSLColor.fromAHSL(1, hue.toDouble(), 0.50, 0.35).toColor();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.22),
      ),
      alignment: Alignment.center,
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: TextStyle(
          fontSize: size * 0.42,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

// ── InlineHierarchyBuilder ────────────────────────────────────────────────────
// Inline category path builder for the "Create Service" form.
// Flow:
//   1. Enter root category name → Confirm
//   2. "Add Sub Category" (another level) or "Place Service Here" (done)
//   3. Repeat step 2 for sub-categories until "Place Service Here" is tapped.
// Existing nodes at each level are shown as tappable chips for quick re-use.
// ─────────────────────────────────────────────────────────────────────────────

typedef HbPlacement = ({
  List<String> pathNames,
  List<String?> pathIds,
  bool confirmed,
});

class _HbNode {
  final String id;
  final String name;
  final String? parentId;
  _HbNode({required this.id, required this.name, this.parentId});
}

class InlineHierarchyBuilder extends StatefulWidget {
  const InlineHierarchyBuilder({
    super.key,
    required this.vendorId,
    required this.datasource,
    required this.onChanged,
    this.initialPathNames = const [],
    this.initialPathIds = const [],
    this.initiallyConfirmed = false,
  });

  final String vendorId;
  final ServicesRemoteDatasource datasource;
  final void Function(HbPlacement) onChanged;
  final List<String> initialPathNames;
  final List<String?> initialPathIds;
  final bool initiallyConfirmed;

  @override
  State<InlineHierarchyBuilder> createState() => _InlineHierarchyBuilderState();
}

class _InlineHierarchyBuilderState extends State<InlineHierarchyBuilder> {
  final Map<String?, List<_HbNode>> _byParent = {};
  bool _loading = true;

  // Confirmed path: list of (nodeId?, name) — id null means node not in DB yet
  final List<({String? id, String name})> _path = [];
  bool _confirmed = false;
  bool _showSubInput = false;
  final _inputCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Pre-populate path from initial values (e.g. when opened from tree tile)
    for (int i = 0; i < widget.initialPathNames.length; i++) {
      _path.add((
        id: i < widget.initialPathIds.length ? widget.initialPathIds[i] : null,
        name: widget.initialPathNames[i],
      ));
    }
    _confirmed = widget.initiallyConfirmed && _path.isNotEmpty;
    _loadNodes();
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadNodes() async {
    try {
      final data =
          await widget.datasource.fetchVendorCatalogTree(widget.vendorId);
      final m = <String?, List<_HbNode>>{};
      for (final row in data) {
        final parentId = row['parent_id'] as String?;
        m.putIfAbsent(parentId, () => []).add(_HbNode(
          id: row['id'] as String,
          name: row['name'] as String,
          parentId: parentId,
        ));
      }
      if (mounted) {
        setState(() {
          _byParent.addAll(m);
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<_HbNode> get _currentLevelChildren {
    if (_path.isEmpty) return _byParent[null] ?? [];
    final lastId = _path.last.id;
    if (lastId == null) return [];
    return _byParent[lastId] ?? [];
  }

  void _selectNode(_HbNode node) {
    setState(() {
      _path.add((id: node.id, name: node.name));
      _showSubInput = false;
      _inputCtrl.clear();
      _confirmed = false;
    });
    _notify();
  }

  void _confirmInput() {
    final name = _inputCtrl.text.trim();
    if (name.isEmpty) return;
    final existing = _currentLevelChildren
        .where((n) => n.name.toLowerCase() == name.toLowerCase())
        .firstOrNull;
    setState(() {
      _path.add((id: existing?.id, name: existing?.name ?? name));
      _showSubInput = false;
      _inputCtrl.clear();
      _confirmed = false;
    });
    _notify();
  }

  void _placeServiceHere() {
    setState(() => _confirmed = true);
    _notify();
  }

  void _reset() {
    setState(() {
      _path.clear();
      _confirmed = false;
      _showSubInput = false;
      _inputCtrl.clear();
    });
    _notify();
  }

  void _notify() {
    widget.onChanged((
      pathNames: _path.map((p) => p.name).toList(),
      pathIds: _path.map((p) => p.id).toList(),
      confirmed: _confirmed,
    ));
  }

  String get _breadcrumb => _path.map((p) => p.name).join(' › ');

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child:
              SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_path.isNotEmpty) _buildBreadcrumb(),
        if (_confirmed)
          _buildConfirmedBanner()
        else if (_path.isEmpty)
          _buildRootInput()
        else if (_showSubInput)
          _buildSubInput()
        else
          _buildLevelOptions(),
      ],
    );
  }

  Widget _buildBreadcrumb() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          const Icon(Icons.folder_open_rounded,
              size: 15, color: AppColors.textSecondary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _breadcrumb,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          if (!_confirmed)
            GestureDetector(
              onTap: _reset,
              child: const Icon(Icons.close_rounded,
                  size: 16, color: AppColors.textHint),
            ),
        ],
      ),
    );
  }

  Widget _buildRootInput() {
    final existingRoots = _byParent[null] ?? [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
                child: _buildTextField('e.g. Carpenter Services',
                    autofocus: false)),
            const SizedBox(width: 8),
            _confirmButton(),
          ],
        ),
        if (existingRoots.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Text('Or pick existing:',
              style: TextStyle(fontSize: 11, color: AppColors.textHint)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: existingRoots
                .map((n) => _HbChip(name: n.name, onTap: () => _selectNode(n)))
                .toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildSubInput() {
    return Row(
      children: [
        Expanded(
            child: _buildTextField('Sub-category name', autofocus: true)),
        const SizedBox(width: 8),
        _confirmButton(),
        const SizedBox(width: 4),
        GestureDetector(
          onTap: () => setState(() {
            _showSubInput = false;
            _inputCtrl.clear();
          }),
          child: const Icon(Icons.close_rounded,
              size: 20, color: AppColors.textHint),
        ),
      ],
    );
  }

  Widget _buildLevelOptions() {
    final children = _currentLevelChildren;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.add_rounded, size: 15),
                label: const Text('Add Sub Category',
                    style: TextStyle(fontSize: 13)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                  side: const BorderSide(color: AppColors.border),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () => setState(() {
                  _showSubInput = true;
                  _inputCtrl.clear();
                }),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.check_circle_outline_rounded, size: 15),
                label: const Text('Place Service Here',
                    style: TextStyle(fontSize: 13)),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: _placeServiceHere,
              ),
            ),
          ],
        ),
        if (children.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Text('Or navigate existing:',
              style: TextStyle(fontSize: 11, color: AppColors.textHint)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: children
                .map((n) => _HbChip(name: n.name, onTap: () => _selectNode(n)))
                .toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildConfirmedBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEBF8F0),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF9AE6B4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle_rounded,
              size: 16, color: Color(0xFF276749)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Service will be placed under "$_breadcrumb"',
              style: const TextStyle(fontSize: 12, color: Color(0xFF276749)),
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _confirmed = false),
            child: const Text(
              'Change',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTextField(String hint, {required bool autofocus}) {
    return TextField(
      controller: _inputCtrl,
      autofocus: autofocus,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _confirmInput(),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle:
            const TextStyle(fontSize: 13, color: AppColors.textHint),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.primary),
        ),
        isDense: true,
      ),
      style:
          const TextStyle(fontSize: 14, color: AppColors.textPrimary),
    );
  }

  Widget _confirmButton() {
    return FilledButton(
      onPressed: _confirmInput,
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        minimumSize: const Size(80, 40),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: const Text('Confirm', style: TextStyle(fontSize: 13)),
    );
  }
}

class _HbChip extends StatelessWidget {
  const _HbChip({required this.name, required this.onTap});
  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFFF7FAFC),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border),
        ),
        child: Text(
          name,
          style: const TextStyle(
              fontSize: 12, color: AppColors.textPrimary),
        ),
      ),
    );
  }
}
