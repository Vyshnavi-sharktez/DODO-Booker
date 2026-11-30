import 'package:flutter/foundation.dart';

/// A node in the DODO catalog tree.
/// Used for hierarchical navigation in the vendor app — includes parent_id so
/// the UI can build a drill-down tree matching the admin hierarchy exactly.
@immutable
class CatalogNode {
  const CatalogNode({
    required this.id,
    required this.name,
    this.parentId,
    this.isBookable = false,
    this.basePrice = 0.0,
    this.description,
    this.imageUrl,
    this.sortOrder = 0,
    this.includedItems = const <Map<String, dynamic>>[],
    this.excludedItems = const <Map<String, dynamic>>[],
    this.beforeAfterPairs = const [],
    this.warrantyEnabled = false,
    this.warrantyDays,
    this.warrantyCovers,
    this.warrantyExclusions,
  });

  final String id;
  final String name;
  final String? parentId; // null = root node
  final bool isBookable;
  final double basePrice;
  final String? description;
  final String? imageUrl;
  final int sortOrder;
  final List<Map<String, dynamic>> includedItems;
  final List<Map<String, dynamic>> excludedItems;
  final List<Map<String, String>> beforeAfterPairs;
  final bool warrantyEnabled;
  final int? warrantyDays;
  final String? warrantyCovers;
  final String? warrantyExclusions;

  factory CatalogNode.fromMap(Map<String, dynamic> m) => CatalogNode(
        id: (m['id'] as String?) ?? '',
        name: (m['name'] as String?) ?? '',
        parentId: m['parent_id'] as String?,
        isBookable: (m['is_bookable'] as bool?) ?? false,
        basePrice: ((m['base_price'] as num?)?.toDouble()) ?? 0.0,
        description: m['description'] as String?,
        imageUrl: m['image_url'] as String?,
        sortOrder: (m['sort_order'] as int?) ?? 0,
        includedItems: ((m['included_items'] as List?) ?? [])
            .map<Map<String, dynamic>>((e) => e is Map
                ? {'name': (e['name'] ?? '').toString(), 'image_url': e['image_url'] as String?}
                : {'name': e.toString(), 'image_url': null})
            .where((x) => (x['name'] as String).isNotEmpty)
            .toList(),
        excludedItems: ((m['excluded_items'] as List?) ?? [])
            .map<Map<String, dynamic>>((e) => e is Map
                ? {'name': (e['name'] ?? '').toString(), 'image_url': e['image_url'] as String?}
                : {'name': e.toString(), 'image_url': null})
            .where((x) => (x['name'] as String).isNotEmpty)
            .toList(),
        beforeAfterPairs: (m['before_after_pairs'] as List<dynamic>?)
                ?.map((e) => Map<String, String>.from(
                    (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
                .toList() ??
            [],
        warrantyEnabled: (m['warranty_enabled'] as bool?) ?? false,
        warrantyDays: m['warranty_days'] as int?,
        warrantyCovers: m['warranty_covers'] as String?,
        warrantyExclusions: m['warranty_exclusions'] as String?,
      );
}
