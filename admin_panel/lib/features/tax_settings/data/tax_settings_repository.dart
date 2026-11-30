import 'package:supabase_flutter/supabase_flutter.dart';

// ── VCS tax settings ──────────────────────────────────────────────────────────

class VcsTaxConfig {
  final String? id;
  final bool isEnabled;
  final String taxName;
  final String taxType;
  final double taxValue;
  final bool displaySeparately;

  const VcsTaxConfig({
    this.id,
    required this.isEnabled,
    required this.taxName,
    required this.taxType,
    required this.taxValue,
    required this.displaySeparately,
  });

  factory VcsTaxConfig.empty() => const VcsTaxConfig(
        isEnabled: false,
        taxName: 'GST',
        taxType: 'percentage',
        taxValue: 0,
        displaySeparately: true,
      );

  factory VcsTaxConfig.fromMap(Map<String, dynamic> m) => VcsTaxConfig(
        id: m['id'] as String?,
        isEnabled: (m['is_enabled'] as bool?) ?? false,
        taxName: (m['tax_name'] as String?) ?? 'GST',
        taxType: (m['tax_type'] as String?) ?? 'percentage',
        taxValue: (m['tax_value'] as num?)?.toDouble() ?? 0,
        displaySeparately: (m['display_separately'] as bool?) ?? true,
      );

  Map<String, dynamic> toMap() => {
        'is_enabled': isEnabled,
        'tax_name': taxName,
        'tax_type': taxType,
        'tax_value': taxValue,
        'display_separately': displaySeparately,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
}

class VcsTaxRepository {
  final SupabaseClient _client;
  const VcsTaxRepository(this._client);

  Future<VcsTaxConfig?> fetch() async {
    final rows =
        await _client.from('vcs_tax_settings').select().limit(1);
    if (rows.isEmpty) return null;
    return VcsTaxConfig.fromMap((rows as List).first);
  }

  Future<VcsTaxConfig> save(VcsTaxConfig config) async {
    final payload = config.toMap();
    if (config.id != null) {
      await _client
          .from('vcs_tax_settings')
          .update(payload)
          .eq('id', config.id!);
      return config;
    } else {
      final row = await _client
          .from('vcs_tax_settings')
          .insert(payload)
          .select()
          .single();
      return VcsTaxConfig.fromMap(row);
    }
  }
}

// ── DODO Catalog tax settings ─────────────────────────────────────────────────

class TaxSettingsConfig {
  final String? id;
  final bool isEnabled;
  final String taxName;
  final String taxType; // 'percentage' | 'fixed'
  final double taxValue;
  final bool applyOnServices;
  final bool applyOnAddons;
  final bool applyOnPackages;
  final bool displaySeparately;

  const TaxSettingsConfig({
    this.id,
    required this.isEnabled,
    required this.taxName,
    required this.taxType,
    required this.taxValue,
    required this.applyOnServices,
    required this.applyOnAddons,
    required this.applyOnPackages,
    required this.displaySeparately,
  });

  factory TaxSettingsConfig.defaults() => const TaxSettingsConfig(
        isEnabled: true,
        taxName: 'GST',
        taxType: 'percentage',
        taxValue: 18.0,
        applyOnServices: true,
        applyOnAddons: true,
        applyOnPackages: false,
        displaySeparately: true,
      );

  factory TaxSettingsConfig.fromMap(Map<String, dynamic> m) => TaxSettingsConfig(
        id: m['id'] as String?,
        isEnabled: (m['is_enabled'] as bool?) ?? true,
        taxName: (m['tax_name'] as String?) ?? 'GST',
        taxType: (m['tax_type'] as String?) ?? 'percentage',
        taxValue: (m['tax_value'] as num?)?.toDouble() ?? 18.0,
        applyOnServices: (m['apply_on_services'] as bool?) ?? true,
        applyOnAddons: (m['apply_on_addons'] as bool?) ?? true,
        applyOnPackages: (m['apply_on_packages'] as bool?) ?? false,
        displaySeparately: (m['display_separately'] as bool?) ?? true,
      );

  Map<String, dynamic> toMap() => {
        'is_enabled': isEnabled,
        'tax_name': taxName,
        'tax_type': taxType,
        'tax_value': taxValue,
        'apply_on_services': applyOnServices,
        'apply_on_addons': applyOnAddons,
        'apply_on_packages': applyOnPackages,
        'display_separately': displaySeparately,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
}

class TaxSettingsRepository {
  final SupabaseClient _client;
  const TaxSettingsRepository(this._client);

  Future<TaxSettingsConfig> fetch() async {
    final rows = await _client.from('tax_settings').select().limit(1);
    if (rows.isEmpty) return TaxSettingsConfig.defaults();
    return TaxSettingsConfig.fromMap(rows.first);
  }

  Future<TaxSettingsConfig> save(TaxSettingsConfig config) async {
    final payload = config.toMap();
    if (config.id != null) {
      await _client
          .from('tax_settings')
          .update(payload)
          .eq('id', config.id!);
      return config;
    } else {
      final row = await _client
          .from('tax_settings')
          .insert(payload)
          .select()
          .single();
      return TaxSettingsConfig.fromMap(row);
    }
  }
}

// ── Tax overrides ─────────────────────────────────────────────────────────────

class TaxOverrideRow {
  final String id;
  final String? nodeId;
  final String? nodeName;
  final String? relationshipId;
  final String? customServiceId;
  final String? customServiceName;
  final bool isEnabled;
  final String taxName;
  final String taxType;
  final double taxValue;

  const TaxOverrideRow({
    required this.id,
    this.nodeId,
    this.nodeName,
    this.relationshipId,
    this.customServiceId,
    this.customServiceName,
    required this.isEnabled,
    required this.taxName,
    required this.taxType,
    required this.taxValue,
  });

  bool get isPathScoped => relationshipId != null;
  bool get isCustomService => customServiceId != null;

  String get displayName {
    if (customServiceName != null) return customServiceName!;
    if (nodeName != null) return nodeName!;
    return nodeId ?? customServiceId ?? id;
  }
}

class TaxOverridesRepository {
  final SupabaseClient _client;
  const TaxOverridesRepository(this._client);

  Future<List<TaxOverrideRow>> fetchAll() async {
    final rows = await _client
        .from('catalog_node_configs')
        .select(
          'id, node_id, relationship_id, custom_service_id, is_enabled, config, '
          'catalog_nodes(name)',
        )
        .eq('module', 'tax');

    final result = <TaxOverrideRow>[];
    for (final r in rows as List) {
      final m = Map<String, dynamic>.from(r as Map);
      final config = (m['config'] as Map?)?.cast<String, dynamic>() ?? {};
      final nodeMap = m['catalog_nodes'] as Map?;
      String? nodeName = nodeMap?['name'] as String?;

      // Path-specific configs have relationship_id but node_id may be null —
      // resolve the child node name via the relationship table.
      final relationshipId = m['relationship_id'] as String?;
      if (nodeName == null && relationshipId != null) {
        try {
          final rel = await _client
              .from('catalog_node_relationships')
              .select('child_id')
              .eq('id', relationshipId)
              .maybeSingle();
          final childId = rel?['child_id'] as String?;
          if (childId != null) {
            final node = await _client
                .from('catalog_nodes')
                .select('name')
                .eq('id', childId)
                .maybeSingle();
            nodeName = node?['name'] as String?;
          }
        } catch (_) {}
      }

      // Vendor custom service: look up the service title.
      String? customServiceName;
      final csId = m['custom_service_id'] as String?;
      if (csId != null) {
        try {
          final cs = await _client
              .from('vendor_service_requests')
              .select('service_name')
              .eq('id', csId)
              .maybeSingle();
          customServiceName = cs?['service_name'] as String?;
        } catch (_) {}
      }

      result.add(TaxOverrideRow(
        id: m['id'] as String,
        nodeId: m['node_id'] as String?,
        nodeName: nodeName,
        relationshipId: relationshipId,
        customServiceId: csId,
        customServiceName: customServiceName,
        isEnabled: (m['is_enabled'] as bool?) ?? true,
        taxName: (config['tax_name'] as String?) ?? 'GST',
        taxType: (config['tax_type'] as String?) ?? 'percentage',
        taxValue: (config['tax_value'] as num?)?.toDouble() ?? 18.0,
      ));
    }
    return result;
  }
}
