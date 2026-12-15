import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'app_header.dart';
import '../../core/services/nominatim_service.dart';
import '../../features/auth/providers/auth_provider.dart';
import '../../features/auth/utils/auth_modal_gate.dart';
import '../../features/home/screens/home_screen.dart';
import '../../features/home/screens/location_picker_screen.dart';
import '../../features/home/services/home_providers.dart';
import '../../features/home/widgets/hero_section.dart';
import '../../features/cart/providers/cart_provider.dart';
import '../../features/profile/utils/profile_launcher.dart';
import '../../features/service_availability/services/serviceability_service.dart';
import '../../models/address_model.dart';
import '../../routes/app_router.dart';
import 'location_picker_sheet.dart' show PickedLocation;
import 'mobile_cart_bar.dart';

class AppNavigation extends ConsumerStatefulWidget {
  const AppNavigation({super.key});

  @override
  ConsumerState<AppNavigation> createState() => _AppNavigationState();
}

class _AppNavigationState extends ConsumerState<AppNavigation> {
  bool _scrolled = false;

  bool _onScroll(ScrollNotification notification) {
    final scrolled = notification.metrics.pixels > 8;
    if (scrolled != _scrolled) setState(() => _scrolled = scrolled);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.sizeOf(context).width < 768;

    if (isMobile) {
      final servicesUnlocked = ref.watch(mobileServicesUnlockedProvider);

      // ── Pre-unlock: first-time user serviceability flow ──────────────────────
      if (!servicesUnlocked) {
        // Logged-in returning users: auto-fetch GPS and check serviceability.
        if (ref.watch(isAuthenticatedProvider)) {
          return _AuthLocationGate(
            onDone: (loc) {
              ref.read(selectedLocationProvider.notifier).setLocation(loc);
              ref.read(mobileServicesUnlockedProvider.notifier).state = true;
            },
          );
        }
        return SelectionArea(
          child: Scaffold(
            backgroundColor: const Color(0xFF111111),
            body: SafeArea(
              child: HeroSection(
                onBookNow: () => context.push('/search'),
                onExplore: () => context.push('/search'),
              ),
            ),
          ),
        );
      }

      // ── Post-unlock: full home with bottom nav ───────────────────────────────
      return SelectionArea(
        child: Scaffold(
          backgroundColor: const Color(0xFFFBF8F3),
          body: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: const HomeScreen(showMobileHeader: true),
          ),
          bottomNavigationBar: const _MobileBottomNavWithCartBar(),
        ),
      );
    }

    // ── Desktop / tablet ───────────────────────────────────────────────────────
    return SelectionArea(
      child: Scaffold(
        appBar: AppHeader(
          onLogoTap: () {},
          onProfileTap: () => openProfile(context),
          isScrolled: _scrolled,
        ),
        body: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: const HomeScreen(),
          ),
        ),
      ),
    );
  }
}

// ── Mobile bottom navigation ──────────────────────────────────────────────────

class _MobileBottomNav extends ConsumerWidget {
  const _MobileBottomNav();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cartCount = ref.watch(cartItemCountProvider);

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(color: Color(0xFFECE7DE), width: 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: Row(
            children: [
              _BottomNavItem(
                icon: Icons.home_rounded,
                label: 'Home',
                active: true,
                badge: 0,
                onTap: () => context.go(AppRoutes.home),
              ),
              _BottomNavItem(
                icon: Icons.calendar_today_rounded,
                label: 'Bookings',
                active: false,
                badge: 0,
                onTap: () async {
                  if (!ref.read(isAuthenticatedProvider)) {
                    final authed = await requireAuth(context, ref);
                    if (!context.mounted || !authed) return;
                  }
                  if (context.mounted) context.push(AppRoutes.myBookings);
                },
              ),
              _BottomNavItem(
                icon: Icons.shopping_cart_outlined,
                label: 'Cart',
                active: false,
                badge: cartCount,
                onTap: () => context.push(AppRoutes.cart),
              ),
              _BottomNavItem(
                icon: Icons.person_outline_rounded,
                label: 'Profile',
                active: false,
                badge: 0,
                onTap: () => openProfile(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Mobile bottom nav + floating cart bar (stacked) ──────────────────────────

class _MobileBottomNavWithCartBar extends ConsumerWidget {
  const _MobileBottomNavWithCartBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cartCount = ref.watch(cartItemCountProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (cartCount > 0) const MobileCartBar(),
        const _MobileBottomNav(),
      ],
    );
  }
}

class _BottomNavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final int badge;
  final VoidCallback onTap;

  const _BottomNavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? Colors.black : const Color(0xFF9A948C);
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon, color: color, size: 22),
                if (badge > 0)
                  Positioned(
                    top: -4,
                    right: -6,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: const BoxDecoration(
                        color: Color(0xFFE53935),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        badge > 9 ? '9+' : '$badge',
                        style: const TextStyle(
                          fontSize: 8,
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Auto GPS location gate shown to returning authenticated users on cold start ─

enum _GateState { fetching, served, notServed, permissionDenied, locationError }

class _AuthLocationGate extends StatefulWidget {
  final void Function(PickedLocation) onDone;
  const _AuthLocationGate({required this.onDone});

  @override
  State<_AuthLocationGate> createState() => _AuthLocationGateState();
}

class _AuthLocationGateState extends State<_AuthLocationGate>
    with SingleTickerProviderStateMixin {
  _GateState _state = _GateState.fetching;
  double? _lat;
  double? _lng;
  String? _label;

  late final AnimationController _pulseCtrl;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _pulse = Tween<double>(begin: 1.0, end: 1.18).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoFetch());
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _autoFetch() async {
    if (!mounted) return;

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (!mounted) return;
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      setState(() => _state = _GateState.permissionDenied);
      return;
    }

    double lat, lng;
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 10));
      lat = pos.latitude;
      lng = pos.longitude;
    } on TimeoutException {
      if (mounted) setState(() => _state = _GateState.locationError);
      return;
    } catch (_) {
      if (mounted) setState(() => _state = _GateState.locationError);
      return;
    }

    String label = 'My Location';
    try {
      final addr = await NominatimService().reverseGeocode(lat, lng);
      label = addr.formattedLabel ?? 'My Location';
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _lat = lat;
      _lng = lng;
      _label = label;
    });

    await _checkServiceability(lat, lng);
  }

  Future<void> _checkServiceability(double lat, double lng) async {
    if (!mounted) return;
    final result = await ServiceabilityService().check(lat, lng);
    if (!mounted) return;
    setState(() {
      _state = result == ServiceabilityResult.serviceable
          ? _GateState.served
          : _GateState.notServed;
    });
  }

  void _onContinueToHome() {
    widget.onDone(PickedLocation(
      lat: _lat ?? 0.0,
      lng: _lng ?? 0.0,
      label: _label ?? 'My Location',
    ));
  }

  Future<void> _onTryAnother() async {
    final addr = await LocationPickerScreen.push(context);
    if (addr == null || !mounted) return;
    final lat = addr.latitude ?? 0.0;
    final lng = addr.longitude ?? 0.0;
    setState(() {
      _lat = lat;
      _lng = lng;
      _label = addr.label;
      _state = _GateState.fetching;
    });
    await _checkServiceability(lat, lng);
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return switch (_state) {
      _GateState.served => _buildServed(h),
      _GateState.fetching => _buildFetching(h),
      _ => _buildNotServed(h),
    };
  }

  Widget _buildFetching(double h) {
    return Scaffold(
      backgroundColor: const Color(0xFFFBF8F3),
      body: SizedBox(
        width: double.infinity,
        height: h,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ScaleTransition(
                scale: _pulse,
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE8E3DA),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.location_on_outlined,
                    size: 40,
                    color: Color(0xFF5A554E),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              Text(
                'Getting your location...',
                style: GoogleFonts.inter(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF1A1714),
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                "We're checking if DODO Booker is available in your area.",
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: const Color(0xFF6E6A64),
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildServed(double h) {
    return Scaffold(
      backgroundColor: const Color(0xFFFBF8F3),
      body: SizedBox(
        width: double.infinity,
        height: h,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: const BoxDecoration(
                  color: Color(0xFF1A1714),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check_rounded,
                    size: 44, color: Colors.white),
              ),
              const SizedBox(height: 28),
              Text(
                'Great!',
                style: GoogleFonts.inter(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF1A1714),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'We serve your location 🎉',
                style: GoogleFonts.inter(
                    fontSize: 15, color: const Color(0xFF2E2A26)),
              ),
              if (_label != null) ...[
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(100),
                    border: Border.all(color: const Color(0xFFECE7DE)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.location_on_rounded,
                          size: 16, color: Color(0xFFE53935)),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _label!,
                          style: GoogleFonts.inter(
                              fontSize: 14, color: const Color(0xFF2E2A26)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 32),
              GestureDetector(
                onTap: _onContinueToHome,
                child: Container(
                  width: double.infinity,
                  height: 56,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1714),
                    borderRadius: BorderRadius.circular(100),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'Continue to Home →',
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNotServed(double h) {
    final String title;
    final String subtitle;
    final String buttonLabel;

    if (_state == _GateState.permissionDenied) {
      title = "Couldn't access\nyour location.";
      subtitle =
          'Location permission is needed. Enter your location manually.';
      buttonLabel = 'Enter Location Manually →';
    } else if (_state == _GateState.locationError) {
      title = "Couldn't get\nyour location.";
      subtitle = 'Please enter your location manually to continue.';
      buttonLabel = 'Enter Location Manually →';
    } else {
      title = "Sorry, we're not serving\nyour location yet.";
      subtitle =
          'We are expanding our service areas. Please check back soon!';
      buttonLabel = 'Try Another Location →';
    }

    return Scaffold(
      backgroundColor: const Color(0xFFFBF8F3),
      body: SizedBox(
        width: double.infinity,
        height: h,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: const BoxDecoration(
                  color: Color(0xFFE8E3DA),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.do_not_disturb_alt_rounded,
                  size: 40,
                  color: Color(0xFF9A948C),
                ),
              ),
              const SizedBox(height: 28),
              Text(
                title,
                style: GoogleFonts.inter(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF1A1714),
                  height: 1.3,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                subtitle,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: const Color(0xFF6E6A64),
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
              if (_label != null) ...[
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(100),
                    border: Border.all(color: const Color(0xFFECE7DE)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.location_on_rounded,
                          size: 16, color: Color(0xFFE53935)),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _label!,
                          style: GoogleFonts.inter(
                              fontSize: 14, color: const Color(0xFF2E2A26)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 32),
              GestureDetector(
                onTap: _onTryAnother,
                child: Container(
                  width: double.infinity,
                  height: 56,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1714),
                    borderRadius: BorderRadius.circular(100),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    buttonLabel,
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
