import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/tax_settings_model.dart';

class TaxService {
  final _client = Supabase.instance.client;

  /// Global DODO Catalog tax settings.
  Future<TaxSettingsModel> getSettings() async {
    try {
      final row = await _client
          .from('tax_settings')
          .select()
          .limit(1)
          .maybeSingle();
      if (row == null) return TaxSettingsModel.defaults;
      return TaxSettingsModel.fromJson(row);
    } catch (_) {
      return TaxSettingsModel.defaults;
    }
  }

  /// Global VCS tax settings. Returns a disabled model when no row exists
  /// (empty table = no VCS tax by default).
  Future<TaxSettingsModel> getVcsSettings() async {
    try {
      final row = await _client
          .from('vcs_tax_settings')
          .select()
          .limit(1)
          .maybeSingle();
      if (row == null) {
        return const TaxSettingsModel(
          isEnabled: false,
          taxName: 'Tax',
          taxType: 'percentage',
          taxValue: 0,
          applyOnServices: true,
          applyOnAddons: false,
          applyOnPackages: false,
          displaySeparately: true,
        );
      }
      return TaxSettingsModel(
        id: row['id'] as String?,
        isEnabled: (row['is_enabled'] as bool?) ?? false,
        taxName: (row['tax_name'] as String?) ?? 'GST',
        taxType: (row['tax_type'] as String?) ?? 'percentage',
        taxValue: (row['tax_value'] as num?)?.toDouble() ?? 0,
        applyOnServices: true,
        applyOnAddons: false,
        applyOnPackages: false,
        displaySeparately: (row['display_separately'] as bool?) ?? true,
      );
    } catch (_) {
      return const TaxSettingsModel(
        isEnabled: false,
        taxName: 'Tax',
        taxType: 'percentage',
        taxValue: 0,
        applyOnServices: true,
        applyOnAddons: false,
        applyOnPackages: false,
        displaySeparately: true,
      );
    }
  }

  /// Returns the most-specific tax config for [serviceId].
  ///
  /// • [parentNodeId] != null → DODO Catalog item: uses catalog RPC +
  ///   falls back to global `tax_settings`.
  /// • [parentNodeId] == null → VCS item: checks per-service override in
  ///   `catalog_node_configs`, then falls back to `vcs_tax_settings`.
  ///   Never reads `tax_settings` for VCS items.
  Future<TaxSettingsModel> getResolvedTaxForService(
    String serviceId,
    String? parentNodeId,
  ) async {
    debugPrint('[DODO][Tax] getResolvedTaxForService: '
        'serviceId=$serviceId  parentNodeId=$parentNodeId');

    if (parentNodeId != null) {
      // ── DODO Catalog ────────────────────────────────────────────────────────
      final globalModel = await getSettings();
      if (!globalModel.isEnabled) {
        debugPrint('[DODO][Tax] DODO global tax is OFF');
        return globalModel;
      }
      try {
        final result = await _client.rpc(
          'resolve_catalog_module_config',
          params: {
            'p_module': 'tax',
            'p_service_id': serviceId,
            'p_parent_id': parentNodeId,
          },
        );
        debugPrint('[DODO][Tax] RPC raw result: $result');
        if (result != null && result is Map) {
          final cfg = Map<String, dynamic>.from(result);
          final model = TaxSettingsModel(
            isEnabled: (cfg['is_enabled'] as bool?) ?? true,
            taxName: (cfg['tax_name'] as String?) ?? 'GST',
            taxType: (cfg['tax_type'] as String?) ?? 'percentage',
            taxValue: (cfg['tax_value'] as num?)?.toDouble() ?? 18.0,
            applyOnServices: true,
            applyOnAddons: true,
            applyOnPackages: false,
            displaySeparately: true,
          );
          debugPrint('[DODO][Tax] → catalog scoped: ${model.taxValue}% (${model.taxName})');
          return model;
        }
        debugPrint('[DODO][Tax] RPC returned null — using DODO global');
      } catch (e) {
        debugPrint('[DODO][Tax] RPC exception: $e — using DODO global');
      }
      debugPrint('[DODO][Tax] → DODO global: ${globalModel.taxValue}% (${globalModel.taxName})');
      return globalModel;
    } else {
      // ── VCS item — never touches tax_settings ───────────────────────────────
      final vcsGlobal = await getVcsSettings();

      // 1. Check per-service override in catalog_node_configs
      try {
        final row = await _client
            .from('catalog_node_configs')
            .select('config')
            .eq('module', 'tax')
            .eq('custom_service_id', serviceId)
            .maybeSingle();
        if (row != null) {
          final cfg = Map<String, dynamic>.from(row['config'] as Map);
          if (cfg['is_enabled'] == true) {
            final model = TaxSettingsModel(
              isEnabled: true,
              taxName: (cfg['tax_name'] as String?) ?? vcsGlobal.taxName,
              taxType: (cfg['tax_type'] as String?) ?? vcsGlobal.taxType,
              taxValue: (cfg['tax_value'] as num?)?.toDouble() ?? vcsGlobal.taxValue,
              applyOnServices: true,
              applyOnAddons: true,
              applyOnPackages: false,
              displaySeparately: true,
            );
            debugPrint('[DODO][Tax] → VCS per-service override: ${model.taxValue}% (${model.taxName})');
            return model;
          }
        }
        debugPrint('[DODO][Tax] no VCS per-service config — using VCS global');
      } catch (e) {
        debugPrint('[DODO][Tax] VCS per-service lookup exception: $e');
      }

      // 2. Fall back to VCS global (never tax_settings)
      debugPrint('[DODO][Tax] → VCS global: ${vcsGlobal.taxValue}% enabled=${vcsGlobal.isEnabled}');
      return vcsGlobal;
    }
  }
}
