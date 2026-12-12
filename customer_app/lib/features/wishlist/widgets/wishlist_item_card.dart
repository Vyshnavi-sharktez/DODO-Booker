import 'package:flutter/material.dart';
import '../../../core/constants/app_colors.dart';
import '../models/wishlist_item_model.dart';

class WishlistItemCard extends StatelessWidget {
  final WishlistItemModel item;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const WishlistItemCard({
    super.key,
    required this.item,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final color = _colorForId(item.serviceId);
    final vendorLine = item.isVcs
        ? item.vendorName
        : null;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              // Icon / image
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: color.withAlpha(30),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: item.displayImageUrl != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.network(
                          item.displayImageUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              Icon(Icons.home_repair_service_rounded, color: color, size: 28),
                        ),
                      )
                    : Icon(_iconForLabel(item.displayName, item.displayCategory), color: color, size: 28),
              ),
              const SizedBox(width: 12),
              // Service info
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.displayName,
                      style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (vendorLine != null) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          const Icon(Icons.store_rounded, size: 11, color: AppColors.textHint),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              vendorLine,
                              style: tt.labelSmall?.copyWith(color: AppColors.textSecondary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ] else if (item.displayCategory != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.displayCategory!,
                        style: tt.labelSmall?.copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text(
                          '₹${item.displayPrice.toInt()}',
                          style: tt.bodySmall?.copyWith(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (!item.isVcs)
                          Text(
                            ' onwards',
                            style: tt.labelSmall?.copyWith(
                              color: AppColors.textHint,
                              fontSize: 10,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              // Remove
              IconButton(
                icon: const Icon(
                  Icons.close_rounded,
                  color: AppColors.textHint,
                  size: 20,
                ),
                onPressed: onRemove,
                tooltip: 'Remove from wishlist',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _palette = [
  AppColors.primary,
  AppColors.secondary,
  Color(0xFF34A853),
  Color(0xFF9C27B0),
  Color(0xFFFF5722),
  Color(0xFF00ACC1),
  Color(0xFFF4511E),
  Color(0xFF0F9D58),
];

Color _colorForId(String id) {
  final hash = id.codeUnits.fold(0, (a, b) => a + b);
  return _palette[hash % _palette.length];
}

IconData _iconForLabel(String name, String? category) {
  final n = name.toLowerCase();
  final cat = (category ?? '').toLowerCase();
  if (n.contains('clean') || cat.contains('clean')) return Icons.cleaning_services_rounded;
  if (n.contains('ac')) return Icons.ac_unit_rounded;
  if (n.contains('plumb') || n.contains('tap') || n.contains('pipe')) return Icons.plumbing_rounded;
  if (n.contains('electric') || n.contains('fan') || n.contains('wiring')) return Icons.electrical_services_rounded;
  if (n.contains('paint')) return Icons.format_paint_rounded;
  if (n.contains('pest') || n.contains('cockroach') || n.contains('termite')) return Icons.bug_report_rounded;
  if (n.contains('shift') || cat.contains('shift')) return Icons.local_shipping_rounded;
  if (n.contains('carpen') || n.contains('furniture')) return Icons.chair_rounded;
  return Icons.home_repair_service_rounded;
}
