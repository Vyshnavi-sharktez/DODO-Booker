import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/supabase_config.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/utils/icon_registry.dart';
import '../../../features/catalog/models/catalog_node_model.dart';
import 'package:go_router/go_router.dart';

import '../../../features/catalog/providers/catalog_providers.dart';
import '../../../features/catalog/utils/catalog_launcher.dart';
import '../../../features/home/services/home_providers.dart';
import '../../../features/vendor_custom_service/models/vendor_custom_service_model.dart';
import '../../../routes/app_router.dart';

class SearchScreen extends ConsumerStatefulWidget {
  final String initialQuery;

  const SearchScreen({super.key, this.initialQuery = ''});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  Timer? _debounce;

  bool _loading = false;
  List<CatalogNodeModel> _results = [];
  List<VendorCustomServiceModel> _customResults = [];
  List<Map<String, dynamic>> _vcsCategoryResults = [];
  String _lastQuery = '';

  static bool get _ready =>
      SupabaseConfig.supabaseUrl.isNotEmpty &&
      SupabaseConfig.supabaseAnonKey.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.isNotEmpty) {
      _controller.text = widget.initialQuery;
      _lastQuery = widget.initialQuery;
    }
    _controller.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
      if (widget.initialQuery.isNotEmpty) {
        setState(() => _loading = true);
        _search(widget.initialQuery);
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged() {
    final query = _controller.text.trim();
    if (query == _lastQuery) return;
    _lastQuery = query;

    _debounce?.cancel();
    if (query.length < 2) {
      setState(() {
        _results = [];
        _customResults = [];
        _vcsCategoryResults = [];
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    _debounce =
        Timer(const Duration(milliseconds: 300), () => _search(query));
  }

  Future<void> _search(String query) async {
    if (!mounted) return;
    if (!_ready) {
      setState(() => _loading = false);
      return;
    }
    try {
      final db = Supabase.instance.client;
      final catalogActive = ref.read(catalogActiveProvider).valueOrNull ?? true;
      final location = ref.read(selectedLocationProvider);

      final results = await Future.wait<dynamic>([
        if (catalogActive)
          db
              .from('catalog_nodes_view')
              .select()
              .eq('is_active', true)
              .ilike('name', '%$query%')
              .order('sort_order', ascending: true)
              .limit(25)
        else
          Future.value(<dynamic>[]),
        VendorCustomServiceModel.search(
          query,
          lat: location?.lat,
          lng: location?.lng,
          radiusKm: location?.radiusKm,
        ),
        db
            .from('vcs_global_categories')
            .select('id, name, icon_url')
            .ilike('name', '%$query%')
            .order('name')
            .limit(10),
      ]);
      if (!mounted) return;
      setState(() {
        _results = (results[0] as List)
            .map((e) => CatalogNodeModel.fromMap(e as Map<String, dynamic>))
            .toList();
        _customResults = results[1] as List<VendorCustomServiceModel>;
        _vcsCategoryResults =
            List<Map<String, dynamic>>.from(results[2] as List);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final query = _controller.text.trim();
    final hasQuery = query.length >= 2;
    final hasResults = _results.isNotEmpty ||
        _customResults.isNotEmpty ||
        _vcsCategoryResults.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        elevation: 0,
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          focusNode: _focusNode,
          textInputAction: TextInputAction.search,
          style: tt.bodyMedium,
          decoration: InputDecoration(
            hintText: 'Search for services...',
            hintStyle:
                tt.bodyMedium?.copyWith(color: AppColors.textHint),
            border: InputBorder.none,
            suffixIcon: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (_, val, child) => val.text.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: _controller.clear,
                    ),
            ),
          ),
        ),
      ),
      body: _buildBody(hasQuery, hasResults, tt),
    );
  }

  Widget _buildBody(bool hasQuery, bool hasResults, TextTheme tt) {
    if (!hasQuery) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_rounded, size: 56, color: AppColors.textHint),
            SizedBox(height: 12),
            Text(
              'Search for cleaning, plumbing, AC service...',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
            ),
          ],
        ),
      );
    }
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    if (!hasResults) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search_off_rounded,
                size: 56, color: AppColors.textHint),
            const SizedBox(height: 12),
            Text(
              'No results for "${_controller.text.trim()}"',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 14),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // ── DODO catalog results (always first) ─────────────────────────────
        if (_results.isNotEmpty) ...[
          Text(
            'Results',
            style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          ..._results.map(
            (node) => _NodeResult(
              node: node,
              onTap: () {
                if (node.isLeafBookable) {
                  openCatalogNode(context, node);
                } else {
                  context.push(AppRoutes.categoryExplorer, extra: {'node': node});
                }
              },
            ),
          ),
        ],

        // ── VCS global category results ──────────────────────────────────────
        if (_vcsCategoryResults.isNotEmpty) ...[
          if (_results.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Divider(height: 1, color: Color(0xFFECE7DE)),
            const SizedBox(height: 14),
          ],
          Text(
            'Vendor Services Categories',
            style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          ..._vcsCategoryResults.map(
            (cat) => _VcsCategoryResult(
              name: cat['name'] as String,
              iconUrl: cat['icon_url'] as String?,
              onTap: () => context.push(
                AppRoutes.vcVendorList
                    .replaceFirst(':categoryId', cat['id'] as String),
                extra: cat['name'] as String,
              ),
            ),
          ),
        ],

        // ── Vendor Specific Catalog results (always after DODO) ─────────────
        if (_customResults.isNotEmpty) ...[
          if (_results.isNotEmpty || _vcsCategoryResults.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Divider(height: 1, color: Color(0xFFECE7DE)),
            const SizedBox(height: 14),
          ],
          Text(
            'From Vendor Catalog',
            style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          ..._customResults.map(
            (svc) => _CustomServiceResult(
              service: svc,
              onTap: () => context.push(
                AppRoutes.vcVendorDirect.replaceFirst(':vendorId', svc.vendorId),
                extra: {
                  'vendorName': svc.vendorName,
                  'selectedService': svc,
                },
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ── Vendor custom service result row ─────────────────────────────────────────

class _CustomServiceResult extends StatelessWidget {
  final VendorCustomServiceModel service;
  final VoidCallback onTap;

  const _CustomServiceResult({required this.service, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: AppColors.surfaceVariant,
        ),
        child: service.imageUrl != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  service.imageUrl!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.home_repair_service_outlined,
                    size: 20,
                    color: AppColors.textHint,
                  ),
                ),
              )
            : const Icon(
                Icons.home_repair_service_outlined,
                size: 20,
                color: AppColors.textHint,
              ),
      ),
      title: Text(
        service.serviceName,
        style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        service.vendorName,
        style: const TextStyle(fontSize: 12),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        service.formattedPrice,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
          fontSize: 13,
        ),
      ),
      onTap: onTap,
    );
  }
}

// ── VCS global category result row ───────────────────────────────────────────

class _VcsCategoryResult extends StatelessWidget {
  final String name;
  final String? iconUrl;
  final VoidCallback onTap;

  const _VcsCategoryResult({
    required this.name,
    required this.iconUrl,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: AppColors.primaryLight,
          borderRadius: BorderRadius.circular(10),
        ),
        child: iconUrl != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  iconUrl!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.category_rounded,
                    size: 20,
                    color: AppColors.primary,
                  ),
                ),
              )
            : const Icon(
                Icons.category_rounded,
                size: 20,
                color: AppColors.primary,
              ),
      ),
      title: Text(
        name,
        style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: const Text(
        'Browse vendors',
        style: TextStyle(fontSize: 12),
      ),
      trailing:
          const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textHint),
      onTap: onTap,
    );
  }
}

// ── Catalog node result row ───────────────────────────────────────────────────

class _NodeResult extends StatelessWidget {
  final CatalogNodeModel node;
  final VoidCallback onTap;

  const _NodeResult({required this.node, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: node.isBookable
              ? AppColors.surfaceVariant
              : AppColors.primaryLight,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          node.isBookable
              ? IconRegistry.resolve(node.iconKey, node.name)
              : Icons.folder_rounded,
          size: 20,
          color: node.isBookable
              ? AppColors.textSecondary
              : AppColors.primary,
        ),
      ),
      title: Text(
        node.name,
        style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: node.parentName != null
          ? Text(
              node.parentName!,
              style: const TextStyle(fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      trailing: node.isLeafBookable && node.basePrice != null
          ? Text(
              '₹${(node.finalPrice ?? node.basePrice)!.toInt()}',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
                fontSize: 13,
              ),
            )
          : const Icon(Icons.chevron_right_rounded,
              size: 18, color: AppColors.textHint),
      onTap: onTap,
    );
  }
}
