import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/landing_page_section.dart';
import '../../../core/config/supabase_config.dart';

/// Streams the published + enabled landing-page sections ordered by display_order.
/// Updates automatically when the admin publishes changes via the CMS — no manual
/// refresh needed. Falls back to [_kDefaultSections] when the table is empty.
final landingPageSectionsProvider =
    StreamProvider<List<LandingPageSection>>((ref) {
  if (SupabaseConfig.supabaseUrl.isEmpty) {
    return Stream.value(_kDefaultSections);
  }

  return Supabase.instance.client
      .from('landing_page_sections')
      .stream(primaryKey: ['id'])
      .order('display_order', ascending: true)
      .map((data) {
        final sections = data
            .where((e) => e['is_published'] == true && e['is_enabled'] == true)
            .map((e) => LandingPageSection.fromMap(e as Map<String, dynamic>))
            .toList();
        return sections.isEmpty ? _kDefaultSections : sections;
      });
});

// Mirrors the migration seed so the home screen works without Supabase.
final _kDefaultSections = const [
  LandingPageSection(
    id: 'default-hero',
    sectionType: 'hero',
    sectionName: 'Hero',
    displayOrder: 10,
    isEnabled: true,
    isPublished: true,
    config: {},
  ),
  LandingPageSection(
    id: 'default-service-grid',
    sectionType: 'service_grid',
    sectionName: 'Our Services',
    displayOrder: 20,
    isEnabled: true,
    isPublished: true,
    config: {'title': 'Our Services', 'show_see_all': true},
  ),
  LandingPageSection(
    id: 'default-mobile-promo-banner',
    sectionType: 'mobile_promo_banner',
    sectionName: 'Daily Offer',
    displayOrder: 25,
    isEnabled: true,
    isPublished: true,
    config: {},
  ),
  LandingPageSection(
    id: 'default-sub-services',
    sectionType: 'sub_services',
    sectionName: 'Sub Services',
    displayOrder: 30,
    isEnabled: true,
    isPublished: true,
    config: {'title': 'Sub Services'},
  ),
  LandingPageSection(
    id: 'default-why-dodo',
    sectionType: 'why_dodo',
    sectionName: 'Why Choose DODO',
    displayOrder: 40,
    isEnabled: true,
    isPublished: true,
    config: {},
  ),
  LandingPageSection(
    id: 'default-how-it-works',
    sectionType: 'how_it_works',
    sectionName: 'How DODO Booker Works',
    displayOrder: 50,
    isEnabled: true,
    isPublished: true,
    config: {},
  ),
  LandingPageSection(
    id: 'default-special-offers',
    sectionType: 'special_offers',
    sectionName: 'Special Offers',
    displayOrder: 60,
    isEnabled: true,
    isPublished: true,
    config: {},
  ),
  LandingPageSection(
    id: 'default-popular',
    sectionType: 'popular_near_you',
    sectionName: 'Popular Near You',
    displayOrder: 70,
    isEnabled: true,
    isPublished: true,
    config: {'title': 'Popular Near You', 'show_see_all': true},
  ),
  LandingPageSection(
    id: 'default-testimonials',
    sectionType: 'testimonials',
    sectionName: 'Customer Reviews',
    displayOrder: 80,
    isEnabled: true,
    isPublished: true,
    config: {},
  ),
  LandingPageSection(
    id: 'default-footer',
    sectionType: 'footer',
    sectionName: 'Footer',
    displayOrder: 90,
    isEnabled: true,
    isPublished: true,
    config: {},
  ),
];
