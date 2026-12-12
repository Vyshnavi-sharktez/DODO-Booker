import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/constants/app_colors.dart';
import '../services/wishlist_providers.dart';
import '../models/wishlist_item_model.dart';
import '../widgets/wishlist_item_card.dart';
import '../../catalog/models/catalog_node_model.dart';
import '../../catalog/utils/catalog_launcher.dart';
import '../../vendor_custom_service/widgets/vendor_custom_service_sheet.dart';

class WishlistScreen extends ConsumerWidget {
  final bool inModal;
  const WishlistScreen({super.key, this.inModal = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wishlistAsync = ref.watch(wishlistItemsProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: inModal ? null : AppBar(title: const Text('Wishlist')),
      body: wishlistAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  size: 48, color: AppColors.error),
              const SizedBox(height: 12),
              Text('Failed to load wishlist',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => ref.invalidate(wishlistItemsProvider),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
        data: (items) => items.isEmpty
            ? _EmptyWishlist()
            : RefreshIndicator(
                color: AppColors.primary,
                onRefresh: () async {
                  ref.invalidate(wishlistItemsProvider);
                  try {
                    await ref.read(wishlistItemsProvider.future);
                  } catch (_) {}
                },
                child: ListView.builder(
                  key: const PageStorageKey<String>('wishlist_list'),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: items.length,
                  itemBuilder: (_, i) => WishlistItemCard(
                    item: items[i],
                    onTap: () => _open(context, items[i]),
                    onRemove: () => _remove(context, ref, items[i]),
                  ),
                ),
              ),
      ),
    );
  }

  void _open(BuildContext context, WishlistItemModel item) {
    if (item.isVcs && item.vcsService != null) {
      VendorCustomServiceSheet.show(context, item.vcsService!);
    } else if (!item.isVcs && item.catalogService != null) {
      openCatalogNode(context, CatalogNodeModel.fromServiceModel(item.catalogService!));
    }
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    WishlistItemModel item,
  ) async {
    try {
      await ref.read(wishlistServiceProvider).removeFromWishlist(item.serviceId);
      ref.invalidate(wishlistItemsProvider);
      ref.invalidate(wishlistedIdsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Removed from wishlist')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    }
  }
}

class _EmptyWishlist extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.favorite_border_rounded,
              size: 64, color: AppColors.textHint),
          const SizedBox(height: 16),
          Text(
            'No services saved yet',
            style: tt.titleMedium?.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 8),
          Text(
            'Tap the heart icon on any service to save it here',
            style: tt.bodySmall?.copyWith(color: AppColors.textHint),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
