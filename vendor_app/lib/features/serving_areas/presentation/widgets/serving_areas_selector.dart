import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../providers/serving_areas_provider.dart';
import '../../domain/models/serving_area.dart';

/// Displays the list of active serving areas with checkboxes.
///
/// [scrollable] = true → bottom-sheet mode: search is pinned, list scrolls independently.
/// [scrollable] = false (default) → inline mode: shrink-wraps inside a parent scroll view.
class ServingAreasSelector extends ConsumerStatefulWidget {
  const ServingAreasSelector({
    super.key,
    required this.selected,
    required this.onToggle,
    this.scrollable = false,
  });

  final Set<String> selected;
  final void Function(String id) onToggle;
  final bool scrollable;

  @override
  ConsumerState<ServingAreasSelector> createState() =>
      _ServingAreasSelectorState();
}

class _ServingAreasSelectorState extends ConsumerState<ServingAreasSelector> {
  String _search = '';
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<ServingArea> _filtered(List<ServingArea> areas) {
    if (_search.isEmpty) return areas;
    final q = _search.toLowerCase();
    return areas
        .where((a) =>
            a.name.toLowerCase().contains(q) ||
            a.city.toLowerCase().contains(q))
        .toList();
  }

  Widget _searchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: TextFormField(
        controller: _searchController,
        onChanged: (v) => setState(() => _search = v),
        decoration: InputDecoration(
          hintText: 'Search areas…',
          prefixIcon: const Icon(Icons.search_rounded, size: 18),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          isDense: true,
          filled: true,
          fillColor: AppColors.background,
        ),
      ),
    );
  }

  // ── Bottom-sheet mode: search pinned, list scrolls ──────────────────────────

  @override
  Widget build(BuildContext context) {
    final areasAsync = ref.watch(activeServingAreasProvider);

    if (widget.scrollable) {
      return _buildScrollable(areasAsync);
    }
    return _buildInline(areasAsync);
  }

  Widget _buildScrollable(AsyncValue<List<ServingArea>> areasAsync) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Pinned search
        _searchField(),
        const Divider(height: 1, color: AppColors.border),
        // Scrollable list
        Expanded(
          child: areasAsync.when(
            loading: () => const Center(
                child: CircularProgressIndicator(strokeWidth: 2)),
            error: (e, _) => Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Could not load serving areas: $e',
                style: const TextStyle(
                    color: AppColors.error, fontSize: 13),
              ),
            ),
            data: (areas) {
              if (areas.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'No serving areas available yet. Please contact the admin.',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.textSecondary),
                  ),
                );
              }
              final filtered = _filtered(areas);
              if (filtered.isEmpty) {
                return const Center(
                  child: Text(
                    'No areas match your search.',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.textSecondary),
                  ),
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: filtered.length,
                itemBuilder: (_, i) {
                  final area = filtered[i];
                  return _AreaTile(
                    area: area,
                    checked: widget.selected.contains(area.id),
                    onToggle: () => widget.onToggle(area.id),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  // ── Inline mode: shrink-wraps inside a parent scroll view ──────────────────

  Widget _buildInline(AsyncValue<List<ServingArea>> areasAsync) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                Icon(Icons.location_on_rounded,
                    size: 18, color: AppColors.primary),
                SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Serving Areas',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        'Select the zones where you provide services',
                        style: TextStyle(
                            fontSize: 11, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const Divider(height: 0, color: AppColors.border),

          areasAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                  child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (e, _) => Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Could not load serving areas: $e',
                style:
                    const TextStyle(color: AppColors.error, fontSize: 13),
              ),
            ),
            data: (areas) {
              if (areas.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'No serving areas available yet. Please contact the admin.',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.textSecondary),
                  ),
                );
              }

              final filtered = _filtered(areas);

              return Column(
                children: [
                  _searchField(),
                  ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: filtered.length,
                    itemBuilder: (_, i) {
                      final area = filtered[i];
                      return _AreaTile(
                        area: area,
                        checked: widget.selected.contains(area.id),
                        onToggle: () => widget.onToggle(area.id),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AreaTile extends StatelessWidget {
  const _AreaTile({
    required this.area,
    required this.checked,
    required this.onToggle,
  });
  final ServingArea area;
  final bool checked;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        child: Row(
          children: [
            Checkbox(
              value: checked,
              activeColor: AppColors.primary,
              onChanged: (_) => onToggle(),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    area.name,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    '${area.city}  •  ${area.radiusKm.toStringAsFixed(1)} km',
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            if (checked)
              const Icon(Icons.check_circle_rounded,
                  size: 16, color: AppColors.primary),
          ],
        ),
      ),
    );
  }
}
