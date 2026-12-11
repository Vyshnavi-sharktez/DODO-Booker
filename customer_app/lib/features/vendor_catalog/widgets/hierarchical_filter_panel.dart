import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../providers/vcs_hierarchical_filter.dart';

class HierarchicalFilterPanel extends StatefulWidget {
  const HierarchicalFilterPanel({
    super.key,
    required this.roots,
    required this.selectedNames,
    required this.onToggle,
    this.showCounts = true,
    this.initiallyExpandedRoots,
    this.lockedNames = const {},
  });

  final Map<String, VcsHierarchyNode> roots;
  final Set<String> selectedNames;
  final void Function(String name) onToggle;
  final bool showCounts;
  final Set<String>? initiallyExpandedRoots;
  final Set<String> lockedNames;

  @override
  State<HierarchicalFilterPanel> createState() =>
      _HierarchicalFilterPanelState();
}

class _HierarchicalFilterPanelState extends State<HierarchicalFilterPanel> {
  late final Set<String> _expandedRoots;

  static String _norm(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static bool _containsNorm(Iterable<String> names, String target) {
    final n = _norm(target);
    return names.any((s) => _norm(s) == n);
  }

  bool _isLocked(String name) =>
      _containsNorm(widget.lockedNames, name);

  @override
  void initState() {
    super.initState();
    _expandedRoots = Set<String>.from(
        widget.initiallyExpandedRoots ?? const <String>{});
  }

  @override
  void didUpdateWidget(covariant HierarchicalFilterPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initiallyExpandedRoots != null) {
      for (final root in widget.initiallyExpandedRoots!) {
        if (oldWidget.initiallyExpandedRoots == null ||
            !_containsNorm(oldWidget.initiallyExpandedRoots!, root)) {
          _expandedRoots.add(root);
        }
      }
    }
  }

  bool _isRootFullySelected(String rootName, VcsHierarchyNode node) {
    if (_containsNorm(widget.selectedNames, rootName)) return true;
    if (node.children.isEmpty) return false;
    return node.children.keys
        .every((sub) => _containsNorm(widget.selectedNames, sub));
  }

  bool _isRootPartiallySelected(String rootName, VcsHierarchyNode node) {
    if (_containsNorm(widget.selectedNames, rootName)) return false;
    if (node.children.isEmpty) return false;
    return node.children.keys
        .any((sub) => _containsNorm(widget.selectedNames, sub));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.roots.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widget.roots.entries
          .map((e) => _buildRootTile(e.key, e.value))
          .toList(),
    );
  }

  Widget _buildRootTile(String rootName, VcsHierarchyNode node) {
    final hasChildren = node.children.isNotEmpty;
    final isPartial = _isRootPartiallySelected(rootName, node);
    final isExpanded = _containsNorm(_expandedRoots, rootName) || isPartial;
    final isSelected = _isRootFullySelected(rootName, node);
    final count = node.allVendorIds.length;
    final locked = _isLocked(rootName);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MouseRegion(
          cursor: locked ? SystemMouseCursors.basic : SystemMouseCursors.click,
          child: GestureDetector(
            onTap: locked ? null : () => widget.onToggle(rootName),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: Checkbox(
                      value: isPartial ? null : isSelected,
                      tristate: true,
                      onChanged: locked ? null : (_) => widget.onToggle(rootName),
                      activeColor: AppColors.primary,
                      side: const BorderSide(
                          color: AppColors.border, width: 1.5),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(3)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      rootName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: (isSelected || isPartial)
                            ? AppColors.textPrimary
                            : AppColors.textSecondary,
                        fontWeight: (isSelected || isPartial)
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (widget.showCounts && count > 0)
                    Text(
                      '$count',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppColors.textHint,
                      ),
                    ),
                  if (hasChildren) ...[
                    const SizedBox(width: 4),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() {
                        if (isExpanded) {
                          _expandedRoots
                              .removeWhere((r) => _norm(r) == _norm(rootName));
                        } else {
                          _expandedRoots.add(rootName);
                        }
                      }),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          isExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 16,
                          color: AppColors.textHint,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (hasChildren && isExpanded)
          ...node.children.entries
              .map((e) => _buildSubcatTile(e.key, e.value)),
      ],
    );
  }

  Widget _buildSubcatTile(String subcatName, VcsHierarchyNode node) {
    final isSelected = _containsNorm(widget.selectedNames, subcatName);
    final count = node.directVendorIds.length;
    final locked = _isLocked(subcatName);

    return MouseRegion(
      cursor: locked ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: locked ? null : () => widget.onToggle(subcatName),
        child: Padding(
          padding: const EdgeInsets.only(left: 28, top: 4, bottom: 4),
          child: Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: Checkbox(
                  value: isSelected,
                  onChanged: locked ? null : (_) => widget.onToggle(subcatName),
                  activeColor: AppColors.primary,
                  side: const BorderSide(
                      color: AppColors.border, width: 1.5),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(3)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  subcatName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: isSelected
                        ? AppColors.textPrimary
                        : AppColors.textSecondary,
                    fontWeight:
                        isSelected ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
              ),
              if (widget.showCounts && count > 0)
                Text(
                  '$count',
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    color: AppColors.textHint,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
