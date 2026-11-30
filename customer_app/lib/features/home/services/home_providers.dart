import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'home_service.dart';
import '../../../core/widgets/location_picker_sheet.dart';
import '../../../features/catalog/models/catalog_node_model.dart';
import '../../../features/catalog/providers/catalog_providers.dart';
import '../../../models/banner_model.dart';

final homeServiceProvider = Provider<HomeService>((ref) => HomeService());

final homeBannersProvider = FutureProvider<List<BannerModel>>((ref) {
  return ref.read(homeServiceProvider).fetchBanners();
});

/// Root catalog nodes shown in the home categories carousel.
/// Returns empty when the global catalog toggle is OFF.
final featuredCatalogNodesProvider =
    StreamProvider.autoDispose<List<CatalogNodeModel>>((ref) async* {
  final active = ref.watch(catalogActiveProvider).valueOrNull ?? true;
  if (!active) {
    yield const [];
    return;
  }
  yield* ref.read(homeServiceProvider).watchFeaturedCatalogNodes();
});

/// Returns empty when the global catalog toggle is OFF.
final featuredServicesProvider = StreamProvider<List<CatalogNodeModel>>((ref) async* {
  final active = ref.watch(catalogActiveProvider).valueOrNull ?? true;
  if (!active) {
    yield const [];
    return;
  }
  yield* ref.read(homeServiceProvider).watchFeaturedServices();
});

/// Returns empty when the global catalog toggle is OFF.
final popularServicesProvider = FutureProvider<List<CatalogNodeModel>>((ref) async {
  final active = ref.watch(catalogActiveProvider).valueOrNull ?? true;
  if (!active) return [];
  return ref.read(homeServiceProvider).fetchPopularServices();
});

/// Returns empty when the global catalog toggle is OFF.
final trendingServicesProvider = FutureProvider<List<CatalogNodeModel>>((ref) async {
  final active = ref.watch(catalogActiveProvider).valueOrNull ?? true;
  if (!active) return [];
  return ref.read(homeServiceProvider).fetchTrendingServices();
});

/// Returns empty when the global catalog toggle is OFF.
final newServicesProvider = StreamProvider<List<CatalogNodeModel>>((ref) async* {
  final active = ref.watch(catalogActiveProvider).valueOrNull ?? true;
  if (!active) {
    yield const [];
    return;
  }
  yield* ref.read(homeServiceProvider).watchNewServices();
});

final homeReviewsProvider = FutureProvider<List<PublicReview>>((ref) {
  return ref.read(homeServiceProvider).fetchPublicReviews();
});

/// Set to true once the user completes the mobile location flow and taps
/// "Continue to Home". Gates whether the service content is visible.
final mobileServicesUnlockedProvider = StateProvider<bool>((ref) => false);

/// The location the user has explicitly selected (from hero flow or nav chip).
/// Null means no location chosen yet.
final selectedLocationProvider = StateProvider<PickedLocation?>((ref) => null);

/// Top searched terms from search_analytics, used in the search bar idle state.
/// Returns empty list when catalog is inactive or on any error.
final trendingSearchTermsProvider = FutureProvider<List<String>>((ref) async {
  final active = ref.watch(catalogActiveProvider).valueOrNull ?? true;
  if (!active) return [];
  try {
    final data = await Supabase.instance.client
        .rpc('get_trending_searches', params: {'p_limit': 8, 'p_days': 30});
    return (data as List).map((r) => r['query'] as String).toList();
  } catch (_) {
    return [];
  }
});
