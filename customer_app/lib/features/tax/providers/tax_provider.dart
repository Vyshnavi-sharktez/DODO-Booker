import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/tax_settings_model.dart';
import '../services/tax_service.dart';

const _vcsDisabled = TaxSettingsModel(
  isEnabled: false,
  taxName: 'Tax',
  taxType: 'percentage',
  taxValue: 0,
  applyOnServices: true,
  applyOnAddons: false,
  applyOnPackages: false,
  displaySeparately: true,
);

/// DODO Catalog global tax — streams tax_settings in real time.
final taxSettingsProvider = StreamProvider<TaxSettingsModel>((ref) {
  return Supabase.instance.client
      .from('tax_settings')
      .stream(primaryKey: ['id'])
      .map((rows) =>
          rows.isEmpty ? TaxSettingsModel.defaults : TaxSettingsModel.fromJson(rows.first))
      .handleError((_) => TaxSettingsModel.defaults);
});

/// VCS global tax — streams vcs_tax_settings in real time.
/// Emits disabled model when no row exists (empty table = no VCS tax).
final vcsTaxSettingsProvider = StreamProvider<TaxSettingsModel>((ref) {
  return Supabase.instance.client
      .from('vcs_tax_settings')
      .stream(primaryKey: ['id'])
      .map((rows) {
        if (rows.isEmpty) return _vcsDisabled;
        final r = rows.first;
        return TaxSettingsModel(
          id: r['id'] as String?,
          isEnabled: (r['is_enabled'] as bool?) ?? false,
          taxName: (r['tax_name'] as String?) ?? 'GST',
          taxType: (r['tax_type'] as String?) ?? 'percentage',
          taxValue: (r['tax_value'] as num?)?.toDouble() ?? 0,
          applyOnServices: true,
          applyOnAddons: false,
          applyOnPackages: false,
          displaySeparately: (r['display_separately'] as bool?) ?? true,
        );
      })
      .handleError((_) => _vcsDisabled);
});

/// Scoped tax resolution per service item.
///
/// • DODO Catalog items (parentNodeId != null): watches the DODO global stream;
///   exits early when DODO tax is disabled.
/// • VCS items (parentNodeId == null): watches the VCS global stream for
///   reactive invalidation; resolves via TaxService (never reads tax_settings).
final resolvedTaxProvider = FutureProvider.family<TaxSettingsModel,
    ({String serviceId, String? parentNodeId})>(
  (ref, key) async {
    if (key.parentNodeId != null) {
      final global = await ref.watch(taxSettingsProvider.future);
      if (!global.isEnabled) return global;
    } else {
      // Establish reactive dependency on VCS global so this re-runs on change.
      await ref.watch(vcsTaxSettingsProvider.future);
    }
    return TaxService().getResolvedTaxForService(key.serviceId, key.parentNodeId);
  },
);
