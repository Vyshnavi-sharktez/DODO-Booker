import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_colors.dart';
import 'branding_logo.dart';
import 'app_modal_dialog.dart';
import 'pwa_install_dialog.dart';
import '../../features/notifications/widgets/notifications_modal.dart';
import '../../features/notifications/services/notification_providers.dart';
import '../../features/profile/services/profile_providers.dart';
import '../../features/cart/providers/cart_provider.dart';
import '../../features/cart/utils/cart_launcher.dart';
import '../../features/auth/providers/auth_provider.dart';
import '../../features/auth/utils/auth_modal_gate.dart';
import '../../features/loyalty/providers/loyalty_providers.dart';
import '../../features/service_areas/providers/service_areas_providers.dart';
import '../../routes/app_router.dart';
import '../../features/wishlist/screens/wishlist_screen.dart';
import '../search/search_scope.dart';
import 'location_picker_sheet.dart' show PickedLocation;
import '../../models/address_model.dart';
import '../../features/booking/modals/address_modal.dart';
import 'nav_search.dart';
import 'page_sheet.dart';
import '../../features/home/services/home_providers.dart';
import '../../features/catalog/providers/catalog_providers.dart';

/// Persistent DODO BOOKER header. Implements [PreferredSizeWidget].
class AppHeader extends ConsumerWidget implements PreferredSizeWidget {
  final VoidCallback onLogoTap;
  final VoidCallback onProfileTap;
  final bool isScrolled;

  /// Optional search scope. Null (or omitted) means global search — existing
  /// behaviour on all pages except VendorListScreen and VendorDetailScreen.
  final SearchScope? searchScope;

  const AppHeader({
    super.key,
    required this.onLogoTap,
    required this.onProfileTap,
    this.isScrolled = false,
    this.searchScope,
  });

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 1024;
    final isWide = width >= 768;

    return Material(
      color: Colors.transparent,
      elevation: 0,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          boxShadow: isScrolled
              ? [
                  BoxShadow(
                    color: Colors.black.withAlpha(18),
                    blurRadius: 20,
                    offset: const Offset(0, 4),
                  )
                ]
              : const [],
        ),
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: SafeArea(
              bottom: false,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOut,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xFF111111),
                  border: Border(
                    bottom: BorderSide(
                      color: Colors.white.withAlpha(isScrolled ? 30 : 18),
                      width: 0.8,
                    ),
                  ),
                ),
                child: Align(
                  alignment: Alignment.center,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1440),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: isDesktop
                          ? _DesktopRow(
                              onLogoTap: onLogoTap,
                              onProfileTap: onProfileTap,
                              searchScope: searchScope)
                          : isWide
                              ? _WideRow(
                                  onLogoTap: onLogoTap,
                                  onProfileTap: onProfileTap,
                                  searchScope: searchScope)
                              : _MobileRow(
                                  onLogoTap: onLogoTap,
                                  onProfileTap: onProfileTap,
                                  searchScope: searchScope),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Row layouts
// ─────────────────────────────────────────────────────────────────────────────

// Desktop (>=1024px): Logo | Services▼ | Service Areas▼ | Search | GetApp | Utility

class _DesktopRow extends StatelessWidget {
  final VoidCallback onLogoTap;
  final VoidCallback onProfileTap;
  final SearchScope? searchScope;
  const _DesktopRow({required this.onLogoTap, required this.onProfileTap, this.searchScope});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: onLogoTap,
            behavior: HitTestBehavior.opaque,
            child: const _DodoBrand(),
          ),
        ),
        const SizedBox(width: 28),

        // Location chip
        const _LocationChip(),
        const SizedBox(width: 12),

        // Search
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: NavSearchBar(scope: searchScope),
            ),
          ),
        ),
        const SizedBox(width: 12),

        // Download App
        const _DownloadAppButton(),
        const SizedBox(width: 10),

        // Utility
        const _LoyaltyPill(),
        const SizedBox(width: 8),
        const _WishlistButton(),
        const SizedBox(width: 8),
        _NotifButton(onTap: () {
          debugPrint(
              '[DODO][Notif] tap fired — ${DateTime.now().millisecondsSinceEpoch}ms');
          AppModalDialog.show(
              context: context, child: const NotificationsModal());
        }),
        const SizedBox(width: 8),
        const _CartButton(),
        const SizedBox(width: 8),
        _ProfileAvatar(onTap: onProfileTap),
      ],
    );
  }
}

// Tablet (768–1023px): Logo | Search | Services▼ | ServiceAreas▼ | Utility

class _WideRow extends StatelessWidget {
  final VoidCallback onLogoTap;
  final VoidCallback onProfileTap;
  final SearchScope? searchScope;
  const _WideRow({required this.onLogoTap, required this.onProfileTap, this.searchScope});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: onLogoTap,
            behavior: HitTestBehavior.opaque,
            child: const _DodoBrand(),
          ),
        ),
        const SizedBox(width: 16),

        // Search
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: NavSearchBar(scope: searchScope),
            ),
          ),
        ),
        const SizedBox(width: 8),

        // Location chip
        const _LocationChip(),
        const SizedBox(width: 8),

        // Utility
        const _LoyaltyPill(),
        const SizedBox(width: 8),
        const _WishlistButton(),
        const SizedBox(width: 8),
        _NotifButton(onTap: () {
          debugPrint(
              '[DODO][Notif] tap fired — ${DateTime.now().millisecondsSinceEpoch}ms');
          AppModalDialog.show(
              context: context, child: const NotificationsModal());
        }),
        const SizedBox(width: 8),
        const _CartButton(),
        const SizedBox(width: 8),
        _ProfileAvatar(onTap: onProfileTap),
      ],
    );
  }
}

// Mobile (<768px): Logo | Spacer | Search | Cart | Wishlist | ☰ | UserLoyaltyChip

class _MobileRow extends StatelessWidget {
  final VoidCallback onLogoTap;
  final VoidCallback onProfileTap;
  final SearchScope? searchScope;
  const _MobileRow({required this.onLogoTap, required this.onProfileTap, this.searchScope});

  void _showMenu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => _MobileNavSheet(parentContext: context),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: onLogoTap,
            behavior: HitTestBehavior.opaque,
            child: const _DodoBrand(),
          ),
        ),
        const SizedBox(width: 6),
        const Flexible(child: _LocationChip(compact: true)),
        const SizedBox(width: 4),
        NavSearchButton(scope: searchScope),
        const SizedBox(width: 4),
        const _CartButton(),
        const SizedBox(width: 4),
        const _WishlistButton(),
        const SizedBox(width: 4),
        _HeaderIconBtn(
          icon: Icons.menu_rounded,
          onTap: () => _showMenu(context),
        ),
        const SizedBox(width: 6),
        const _MobileUserLoyaltyChip(),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Location chip — shows current location; tap to change
// ─────────────────────────────────────────────────────────────────────────────

class _LocationChip extends ConsumerStatefulWidget {
  /// [compact] — truncates label to 12 chars for the mobile row.
  final bool compact;
  const _LocationChip({this.compact = false});

  @override
  ConsumerState<_LocationChip> createState() => _LocationChipState();
}

class _LocationChipState extends ConsumerState<_LocationChip> {
  bool _hovered = false;

  Future<void> _pick() async {
    final addr = await AppModalDialog.show<AddressModel>(
      context: context,
      child: const AddressModal(),
    );
    if (addr != null && mounted) {
      ref.read(selectedLocationProvider.notifier).setLocation(
            PickedLocation(
              lat: addr.latitude ?? 0,
              lng: addr.longitude ?? 0,
              label: addr.label,
            ),
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = ref.watch(selectedLocationProvider);
    final label = loc?.label ?? 'Set location';

    // For compact mode (mobile nav): short area name only, single line
    if (widget.compact) {
      final area = loc != null ? _locationArea(label) : label;
      final displayLabel = area.length > 12 ? '${area.substring(0, 12)}…' : area;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: _pick,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: _hovered ? Colors.white.withAlpha(18) : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _hovered
                    ? Colors.white.withAlpha(60)
                    : Colors.white.withAlpha(28),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.location_on_rounded, size: 14,
                    color: loc != null ? AppColors.gold : Colors.white.withAlpha(160)),
                const SizedBox(width: 5),
                Text(
                  displayLabel,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: loc != null ? Colors.white : Colors.white.withAlpha(160),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(width: 3),
                Icon(Icons.keyboard_arrow_down_rounded, size: 14,
                    color: Colors.white.withAlpha(160)),
              ],
            ),
          ),
        ),
      );
    }

    // Desktop / wide: 2-line format
    final area = loc != null ? _locationArea(label) : 'Set location';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: _pick,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: _hovered ? Colors.white.withAlpha(18) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _hovered
                  ? Colors.white.withAlpha(60)
                  : Colors.white.withAlpha(28),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.location_on_rounded, size: 14,
                  color: loc != null ? AppColors.gold : Colors.white.withAlpha(160)),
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
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.keyboard_arrow_down_rounded, size: 14,
                            color: Colors.white.withAlpha(160)),
                      ],
                    ),
                    if (loc != null)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: Text(
                          label,
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            color: Colors.white.withAlpha(160),
                            fontWeight: FontWeight.w400,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _locationArea(String label) {
  final parts = label.split(',');
  final first = parts.first.trim();
  if (int.tryParse(first) != null && parts.length > 1) {
    return parts[1].trim();
  }
  return first;
}

// ─────────────────────────────────────────────────────────────────────────────
// Mobile nav sheet (hamburger menu)
// ─────────────────────────────────────────────────────────────────────────────

class _MobileNavSheet extends ConsumerWidget {
  final BuildContext parentContext;
  const _MobileNavSheet({required this.parentContext});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final areasAsync = ref.watch(serviceAreasProvider);

    final areas = areasAsync.asData?.value ?? [];
    final Map<String, List<ServiceAreaModel>> byCity = {};
    for (final a in areas) {
      byCity.putIfAbsent(a.city, () => []).add(a);
    }

    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (_, scrollController) => Column(
        children: [
          // Drag handle
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          Expanded(
            child: ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
              children: [
                // ── Service Areas ──────────────────────────────────────────
                _SheetSectionHeader(
                  icon: Icons.location_on_rounded,
                  label: 'Service Areas',
                ),
                if (areasAsync.isLoading)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (byCity.isEmpty)
                  const _SheetEmptyHint('Coming soon')
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: byCity.entries
                          .map((e) => _MobileCityGroup(
                                city: e.key,
                                areas: e.value,
                              ))
                          .toList(),
                    ),
                  ),

                const Divider(color: AppColors.border, height: 24),

                // ── Install App ───────────────────────────────────────────
                _SheetSectionHeader(
                  icon: Icons.download_rounded,
                  label: 'Install App',
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: _MobileInstallButton(parentContext: parentContext),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetSectionHeader extends StatelessWidget {
  final IconData icon;
  final String label;
  const _SheetSectionHeader({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.gold),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetEmptyHint extends StatelessWidget {
  final String text;
  const _SheetEmptyHint(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Text(
        text,
        style: const TextStyle(fontSize: 13, color: AppColors.textHint),
      ),
    );
  }
}



class _MobileCityGroup extends StatelessWidget {
  final String city;
  final List<ServiceAreaModel> areas;
  const _MobileCityGroup({required this.city, required this.areas});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.location_city_rounded,
                  size: 13, color: AppColors.gold),
              const SizedBox(width: 5),
              Text(
                city,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: areas
                .map((a) => Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceVariant,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: AppColors.border, width: 0.6),
                      ),
                      child: Text(
                        a.name,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ))
                .toList(),
          ),
        ],
      ),
    );
  }
}

class _MobileInstallButton extends StatelessWidget {
  final BuildContext parentContext;
  const _MobileInstallButton({required this.parentContext});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        Navigator.pop(context);
        PwaInstallDialog.show(parentContext);
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.textPrimary,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.download_rounded, color: Colors.white, size: 18),
            SizedBox(width: 10),
            Text(
              'Install DODO',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Download App button (desktop)
// ─────────────────────────────────────────────────────────────────────────────

class _DownloadAppButton extends StatefulWidget {
  const _DownloadAppButton();

  @override
  State<_DownloadAppButton> createState() => _DownloadAppButtonState();
}

class _DownloadAppButtonState extends State<_DownloadAppButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () => PwaInstallDialog.show(context),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: _hovered ? AppColors.goldDeep : AppColors.gold,
            borderRadius: BorderRadius.circular(100),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.download_rounded, size: 15, color: AppColors.primary),
              const SizedBox(width: 6),
              Text(
                'Get App',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                  letterSpacing: 0.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// DODO brand
// ─────────────────────────────────────────────────────────────────────────────

class _DodoBrand extends StatelessWidget {
  const _DodoBrand();

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final h = w >= 1024 ? 34.0 : w >= 768 ? 28.0 : 24.0;
    return BrandingLogo(height: h, fit: BoxFit.contain);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ─────────────────────────────────────────────────────────────────────────────
// Notification button
// ─────────────────────────────────────────────────────────────────────────────

class _NotifButton extends ConsumerStatefulWidget {
  final VoidCallback onTap;
  const _NotifButton({required this.onTap});

  @override
  ConsumerState<_NotifButton> createState() => _NotifButtonState();
}

class _NotifButtonState extends ConsumerState<_NotifButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(isAuthenticatedProvider)) return const SizedBox.shrink();
    final unread = ref.watch(unreadCountProvider);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: _hovered
                ? Colors.white.withAlpha(28)
                : Colors.white.withAlpha(14),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered
                  ? Colors.white.withAlpha(80)
                  : Colors.white.withAlpha(35),
              width: 0.8,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Icon(Icons.notifications_outlined,
                  size: 20,
                  color: _hovered ? AppColors.gold : Colors.white.withAlpha(220)),
              if (unread > 0)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                        color: AppColors.error, shape: BoxShape.circle),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Wishlist button
// ─────────────────────────────────────────────────────────────────────────────

class _WishlistButton extends ConsumerStatefulWidget {
  const _WishlistButton();

  @override
  ConsumerState<_WishlistButton> createState() => _WishlistButtonState();
}

class _WishlistButtonState extends ConsumerState<_WishlistButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(isAuthenticatedProvider)) return const SizedBox.shrink();
    final catalogActive = ref.watch(catalogActiveProvider).valueOrNull ?? true;
    if (!catalogActive) return const SizedBox.shrink();
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () {
          if (MediaQuery.sizeOf(context).width >= 768) {
            PageSheet.show(context,
                title: 'Wishlist',
                child: const WishlistScreen(inModal: true));
          } else {
            context.push('/wishlist');
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: _hovered
                ? Colors.white.withAlpha(28)
                : Colors.white.withAlpha(14),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered
                  ? Colors.white.withAlpha(80)
                  : Colors.white.withAlpha(35),
              width: 0.8,
            ),
          ),
          child: Icon(
            Icons.favorite_border_rounded,
            size: 20,
            color: _hovered ? AppColors.gold : Colors.white.withAlpha(220),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Cart button
// ─────────────────────────────────────────────────────────────────────────────

class _CartButton extends ConsumerStatefulWidget {
  const _CartButton();

  @override
  ConsumerState<_CartButton> createState() => _CartButtonState();
}

class _CartButtonState extends ConsumerState<_CartButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final count = ref.watch(cartItemCountProvider);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () {
          ScaffoldMessenger.of(context).clearSnackBars();
          openCart(context);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: _hovered
                ? Colors.white.withAlpha(28)
                : Colors.white.withAlpha(14),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered
                  ? Colors.white.withAlpha(80)
                  : Colors.white.withAlpha(35),
              width: 0.8,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Icon(Icons.shopping_cart_outlined,
                  size: 20,
                  color: _hovered ? AppColors.gold : Colors.white.withAlpha(220)),
              if (count > 0)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: const BoxDecoration(
                        color: AppColors.error, shape: BoxShape.circle),
                    child: Center(
                      child: Text(
                        count > 9 ? '9+' : '$count',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            height: 1),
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

// ─────────────────────────────────────────────────────────────────────────────
// Loyalty pill
// ─────────────────────────────────────────────────────────────────────────────

class _LoyaltyPill extends ConsumerWidget {
  const _LoyaltyPill();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(isAuthenticatedProvider)) return const SizedBox.shrink();
    final points =
        ref.watch(customerLoyaltyProvider).whenOrNull(data: (l) => l.availablePoints);
    if (points == null) return const SizedBox.shrink();
    return Container(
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
                height: 1),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Mobile user loyalty chip — first name + available points (replaces Notif/Profile)
// ─────────────────────────────────────────────────────────────────────────────

class _MobileUserLoyaltyChip extends ConsumerWidget {
  const _MobileUserLoyaltyChip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(isAuthenticatedProvider)) return const SizedBox.shrink();

    final firstName = ref.watch(profileProvider).whenOrNull(
          data: (p) => p.fullName.trim().split(' ').first,
        );
    final points = ref.watch(customerLoyaltyProvider).whenOrNull(
          data: (l) => l.availablePoints,
        );

    if (firstName == null && points == null) return const SizedBox.shrink();

    return Container(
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
          if (firstName != null) ...[
            Text(
              firstName,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                height: 1,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (points != null) const SizedBox(width: 5),
          ],
          if (points != null) ...[
            const Icon(Icons.stars_rounded,
                size: 13, color: Color(0xFFFFD700)),
            const SizedBox(width: 3),
            Text(
              '$points',
              style: const TextStyle(
                color: Color(0xFFFFD700),
                fontSize: 11,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Small icon button (mobile)
// ─────────────────────────────────────────────────────────────────────────────

class _HeaderIconBtn extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _HeaderIconBtn({required this.icon, required this.onTap});

  @override
  State<_HeaderIconBtn> createState() => _HeaderIconBtnState();
}

class _HeaderIconBtnState extends State<_HeaderIconBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: _hovered
                ? Colors.white.withAlpha(28)
                : Colors.white.withAlpha(14),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered
                  ? Colors.white.withAlpha(80)
                  : Colors.white.withAlpha(35),
              width: 0.8,
            ),
          ),
          child: Icon(
            widget.icon,
            size: 20,
            color: _hovered ? AppColors.gold : Colors.white.withAlpha(220),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Profile avatar
// ─────────────────────────────────────────────────────────────────────────────

class _ProfileAvatar extends ConsumerStatefulWidget {
  final VoidCallback onTap;
  const _ProfileAvatar({required this.onTap});

  @override
  ConsumerState<_ProfileAvatar> createState() => _ProfileAvatarState();
}

class _ProfileAvatarState extends ConsumerState<_ProfileAvatar> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isAuth = ref.watch(isAuthenticatedProvider);
    final initials = isAuth
        ? ref.watch(profileProvider).when(
            data: (p) => p.initials,
            loading: () => '',
            error: (e, _) => '')
        : '';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: isAuth ? widget.onTap : () => requireAuth(context, ref),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: AppColors.textPrimary,
            shape: BoxShape.circle,
            border: Border.all(
              color: _hovered
                  ? AppColors.gold
                  : AppColors.gold.withAlpha(80),
              width: _hovered ? 2.0 : 1.5,
            ),
            boxShadow: _hovered
                ? [
                    BoxShadow(
                        color: AppColors.gold.withAlpha(64),
                        blurRadius: 10)
                  ]
                : null,
          ),
          child: initials.isNotEmpty
              ? Center(
                  child: Text(initials,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700)))
              : const Icon(Icons.person_rounded,
                  color: Colors.white, size: 20),
        ),
      ),
    );
  }
}


