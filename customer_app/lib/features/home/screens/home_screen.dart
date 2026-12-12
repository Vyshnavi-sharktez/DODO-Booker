import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/nominatim_service.dart';
import '../../../core/widgets/app_modal_dialog.dart';
import '../../../core/widgets/location_picker_sheet.dart' show PickedLocation;
import '../../../models/address_model.dart';
import '../../booking/modals/address_modal.dart';
import '../../../core/widgets/nav_search.dart';
import '../../auth/providers/auth_provider.dart';
import '../../notifications/services/notification_providers.dart';
import '../../notifications/widgets/notifications_modal.dart';
import '../../booking/services/coupon_providers.dart';
import '../../loyalty/providers/loyalty_providers.dart';
import '../models/landing_page_section.dart';
import '../services/home_providers.dart';
import '../services/landing_page_sections_provider.dart';
import '../widgets/mobile_home_sections.dart';
import '../widgets/section_renderer.dart';
import '../../vendor_catalog/providers/vcs_providers.dart' show vcsCategoriesProvider;

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key, this.showMobileHeader = false});
  final bool showMobileHeader;

  Future<void> _onRefresh(WidgetRef ref) async {
    ref.invalidate(landingPageSectionsProvider);
    ref.invalidate(activeCouponsProvider);
    ref.invalidate(featuredCatalogNodesProvider);
    ref.invalidate(featuredServicesProvider);
    ref.invalidate(trendingServicesProvider);
    ref.invalidate(popularServicesProvider);
    ref.invalidate(newServicesProvider);
    ref.invalidate(homeReviewsProvider);
    ref.invalidate(vcsCategoriesProvider);
    try {
      await ref.read(landingPageSectionsProvider.future);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sectionsAsync = ref.watch(landingPageSectionsProvider);

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.gold,
          onRefresh: () => _onRefresh(ref),
          child: ScrollConfiguration(
            behavior:
                ScrollConfiguration.of(context).copyWith(scrollbars: false),
            child: sectionsAsync.when(
              loading: () => _buildBody(context, ref, null),
              error: (error, _) => _buildBody(context, ref, []),
              data: (sections) => _buildBody(context, ref, sections),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    List<LandingPageSection>? sections,
  ) {
    final effectiveSections = sections ?? const <LandingPageSection>[];
    final isMobile = MediaQuery.sizeOf(context).width < 768;

    // ── Mobile: custom mobile layout, no footer ───────────────────────────────
    if (showMobileHeader && isMobile) {
      final mobileSections = _reorderMobileSections(
        effectiveSections
            .where((s) =>
                s.sectionType != 'hero' &&
                s.sectionType != 'footer' &&
                s.sectionType != 'mobile_promo_banner')
            .toList(),
      );

      return CustomScrollView(
        key: const PageStorageKey<String>('home_mobile'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          const SliverToBoxAdapter(child: _MobileHomeGreeting()),
          const SliverToBoxAdapter(child: _MobileSearchPill()),
          if (sections == null)
            const SliverToBoxAdapter(child: SizedBox(height: 200)),
          for (final section in mobileSections)
            SliverToBoxAdapter(
              child: MobileHomeSectionRenderer(section: section),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      );
    }

    // ── Web / tablet: original CMS layout with footer ─────────────────────────
    LandingPageSection? footerSection;
    final bodySections = <LandingPageSection>[];
    for (final s in effectiveSections) {
      if (s.sectionType == 'footer') {
        footerSection ??= s;
      } else {
        bodySections.add(s);
      }
    }

    return CustomScrollView(
      key: const PageStorageKey<String>('home_web'),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        const SliverToBoxAdapter(child: _AutoLocationDetector()),
        if (sections == null)
          const SliverToBoxAdapter(child: SizedBox(height: 200)),

        for (final section in bodySections)
          ..._sectionSlivers(section),

        const SliverToBoxAdapter(child: SizedBox(height: _kSectionGap)),

        SliverFillRemaining(
          hasScrollBody: false,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (footerSection != null)
                SectionRenderer(section: footerSection),
            ],
          ),
        ),
      ],
    );
  }

  // Ensures special_offers always appears right after service_grid on mobile.
  static List<LandingPageSection> _reorderMobileSections(
      List<LandingPageSection> sections) {
    final offersIdx = sections.indexWhere((s) => s.sectionType == 'special_offers');
    final gridIdx = sections.indexWhere((s) => s.sectionType == 'service_grid');
    if (offersIdx == -1 || gridIdx == -1 || offersIdx == gridIdx + 1) {
      return sections;
    }
    final result = List<LandingPageSection>.from(sections);
    final offers = result.removeAt(offersIdx);
    final insertAfter = gridIdx > offersIdx ? gridIdx - 1 : gridIdx;
    result.insert(insertAfter + 1, offers);
    return result;
  }

  // Shared spacing applied above every section (including future CMS types).
  // Hero is exempt — it sits flush at the top of the page.
  static const double _kSectionGap = 48.0;

  List<Widget> _sectionSlivers(LandingPageSection section) {
    // Hero: no top gap — flush at top, full-width dark background.
    if (section.sectionType == 'hero') {
      return [
        SliverToBoxAdapter(
          child: ColoredBox(
            color: const Color(0xFF111111),
            child: SectionRenderer(section: section),
          ),
        ),
      ];
    }

    // Full-width sections (e.g. why_dodo): gap + full-width render.
    if (SectionRenderer.isFullWidth(section.sectionType)) {
      return [
        const SliverToBoxAdapter(child: SizedBox(height: _kSectionGap)),
        SliverToBoxAdapter(child: SectionRenderer(section: section)),
      ];
    }

    // All other sections (current + any future CMS type): gap + constrained box.
    return [
      const SliverToBoxAdapter(child: SizedBox(height: _kSectionGap)),
      SliverToBoxAdapter(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1280),
            child: SectionRenderer(section: section),
          ),
        ),
      ),
    ];
  }
}

// ── Mobile home greeting ──────────────────────────────────────────────────────

String _areaLabel(String label) {
  final parts = label.split(',');
  final first = parts.first.trim();
  // Skip leading house number
  if (int.tryParse(first) != null && parts.length > 1) {
    return parts[1].trim();
  }
  return first;
}

class _MobileHomeGreeting extends ConsumerStatefulWidget {
  const _MobileHomeGreeting();

  @override
  ConsumerState<_MobileHomeGreeting> createState() =>
      _MobileHomeGreetingState();
}

class _MobileHomeGreetingState extends ConsumerState<_MobileHomeGreeting> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(selectedLocationProvider) == null) {
        _hydrateLocationSilently();
      }
    });
  }

  /// For already-logged-in sessions that skipped onboarding before location
  /// persistence existed, silently populate the header if GPS permission is
  /// already granted.
  Future<void> _hydrateLocationSilently() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return;
      }
      // Use last known position instantly so the catalog loads without waiting
      // for a fresh GPS fix. Then fetch a fresh position in the background and
      // update the label once it arrives.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && mounted && ref.read(selectedLocationProvider) == null) {
        ref.read(selectedLocationProvider.notifier).setLocation(
              PickedLocation(lat: last.latitude, lng: last.longitude, label: 'My Location'),
            );
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.medium),
      ).timeout(const Duration(seconds: 8));
      String label = 'My Location';
      try {
        final addr = await NominatimService()
            .reverseGeocode(pos.latitude, pos.longitude);
        label = addr.formattedLabel ?? 'My Location';
      } catch (_) {}
      if (!mounted) return;
      ref.read(selectedLocationProvider.notifier).setLocation(
            PickedLocation(lat: pos.latitude, lng: pos.longitude, label: label),
          );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isAuth = ref.watch(isAuthenticatedProvider);
    final points = ref.watch(customerLoyaltyProvider).whenOrNull(
          data: (l) => l.availablePoints,
        );
    final unread = ref.watch(unreadCountProvider);
    final loc = ref.watch(selectedLocationProvider);
    final area = loc != null ? _areaLabel(loc.label) : 'Set location';

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
      child: Row(
        children: [
          // ── Location widget ──────────────────────────────────────────────
          Expanded(
            child: GestureDetector(
              onTap: () async {
                final addr = await AppModalDialog.show<AddressModel>(
                  context: context,
                  child: const AddressModal(),
                );
                if (addr != null && mounted) {
                  ref.read(selectedLocationProvider.notifier).setLocation(
                        PickedLocation(
                          lat: addr.latitude ?? 0,
                          lng: addr.longitude ?? 0,
                          label: addr.fullAddress,
                        ),
                      );
                }
              },
              behavior: HitTestBehavior.opaque,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.location_on_rounded,
                    size: 18,
                    color: loc != null
                        ? const Color(0xFFE53935)
                        : const Color(0xFF999999),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                area,
                                style: GoogleFonts.inter(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF1A1714),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 2),
                            const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: Color(0xFF555555),
                            ),
                          ],
                        ),
                        if (loc != null && loc.label != area)
                          Text(
                            loc.label,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: const Color(0xFF888888),
                              fontWeight: FontWeight.w400,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (isAuth) ...[
            GestureDetector(
              onTap: () => AppModalDialog.show(
                context: context,
                child: const NotificationsModal(),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1A1A2E),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: const Color(0xFFFFD700).withAlpha(100),
                        width: 0.8,
                      ),
                    ),
                    child: const Icon(
                      Icons.notifications_outlined,
                      size: 14,
                      color: Color(0xFFFFD700),
                    ),
                  ),
                  if (unread > 0)
                    Positioned(
                      top: -2,
                      right: -2,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: const BoxDecoration(
                          color: Color(0xFFE53935),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          unread > 9 ? '9+' : '$unread',
                          style: const TextStyle(
                            fontSize: 7,
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () => context.push('/wishlist'),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1A2E),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0xFFFFD700).withAlpha(100),
                    width: 0.8,
                  ),
                ),
                child: const Icon(
                  Icons.favorite_border_rounded,
                  size: 14,
                  color: Color(0xFFFFD700),
                ),
              ),
            ),
            if (points != null) const SizedBox(width: 6),
          ],
          if (isAuth && points != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1A2E),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: const Color(0xFFFFD700).withAlpha(100), width: 0.8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.stars_rounded,
                      size: 14, color: Color(0xFFFFD700)),
                  const SizedBox(width: 4),
                  Text(
                    '$points',
                    style: const TextStyle(
                      color: Color(0xFFFFD700),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      height: 1,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ── Web auto location detector (zero-size, runs once on home load) ────────────

class _AutoLocationDetector extends ConsumerStatefulWidget {
  const _AutoLocationDetector();

  @override
  ConsumerState<_AutoLocationDetector> createState() =>
      _AutoLocationDetectorState();
}

class _AutoLocationDetectorState extends ConsumerState<_AutoLocationDetector> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(selectedLocationProvider) == null) {
        _detect();
      }
    });
  }

  Future<void> _detect() async {
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) return;
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && mounted && ref.read(selectedLocationProvider) == null) {
        ref.read(selectedLocationProvider.notifier).setLocation(
              PickedLocation(lat: last.latitude, lng: last.longitude, label: 'My Location'),
            );
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.medium),
      ).timeout(const Duration(seconds: 10));
      String label = 'My Location';
      try {
        final addr =
            await NominatimService().reverseGeocode(pos.latitude, pos.longitude);
        label = addr.formattedLabel ?? 'My Location';
      } catch (_) {}
      if (mounted) {
        ref.read(selectedLocationProvider.notifier).setLocation(
              PickedLocation(lat: pos.latitude, lng: pos.longitude, label: label),
            );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

// ── Mobile search pill ────────────────────────────────────────────────────────

class _MobileSearchPill extends StatelessWidget {
  const _MobileSearchPill();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: GestureDetector(
        onTap: () => showMobileSearch(context),
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(100),
            border: Border.all(color: const Color(0xFFECE7DE)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            children: [
              const Icon(Icons.search_rounded,
                  size: 20, color: Color(0xFF9A948C)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Search for a service...',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: const Color(0xFF9A948C),
                  ),
                ),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F2EE),
                  borderRadius: BorderRadius.circular(100),
                ),
                child: const Icon(Icons.tune_rounded,
                    size: 16, color: Color(0xFF6E6A64)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}



