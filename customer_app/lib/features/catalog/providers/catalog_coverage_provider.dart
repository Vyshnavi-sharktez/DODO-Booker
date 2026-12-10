import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../home/services/home_providers.dart';
import '../services/catalog_service.dart';

/// Catalog node IDs (leaves + ancestors) that have vendor coverage at the
/// customer's selected location. Null when no location is set (no filter).
/// Empty set when location is set but no vendors cover any catalog node.
///
/// Lives in a separate file from catalog_providers.dart to avoid a circular
/// import: home_providers imports catalog_providers (for catalogActiveProvider)
/// and this provider needs selectedLocationProvider from home_providers.
final coveredCatalogNodeIdsProvider =
    FutureProvider<Set<String>?>((ref) async {
  final location = ref.watch(selectedLocationProvider);
  if (location == null) return null;
  return CatalogService().fetchCoveredNodeIds(
    location.lat,
    location.lng,
    location.radiusKm,
  );
});
