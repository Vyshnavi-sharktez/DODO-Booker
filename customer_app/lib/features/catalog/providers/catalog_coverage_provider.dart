import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../home/services/home_providers.dart';
import '../services/catalog_service.dart';

/// Catalog node IDs (leaves + ancestors) that have vendor coverage at the
/// customer's selected location. Null when no location is set (no filter).
/// Empty set when location is set but no vendors cover any catalog node.
///
/// Lives in a separate file from catalog_providers.dart to avoid a circular
/// import: home_providers imports catalog_providers (for catalogActiveProvider)
/// and this provider needs selectedLocationProvider from home_providers.
///
/// Re-fetches in real time when vendor_serving_area_assignments or vendor
/// online/active status changes.
final coveredCatalogNodeIdsProvider =
    StreamProvider.autoDispose<Set<String>?>((ref) {
  final location = ref.watch(selectedLocationProvider);

  if (location == null) {
    return Stream.value(null);
  }

  final client = Supabase.instance.client;
  final controller = StreamController<Set<String>?>();

  Future<void> fetch() async {
    final ids = await CatalogService().fetchCoveredNodeIds(
      location.lat,
      location.lng,
      location.radiusKm,
    );
    if (!controller.isClosed) controller.add(ids);
  }

  fetch();

  final channel = client
      .channel('catalog-coverage-watch')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'vendor_serving_area_assignments',
        callback: (_) => fetch(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'vendors',
        callback: (_) => fetch(),
      )
      .subscribe();

  ref.onDispose(() {
    controller.close();
    client.removeChannel(channel);
  });

  return controller.stream;
});
