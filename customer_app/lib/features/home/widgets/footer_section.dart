import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/branding_logo.dart';
import '../../../core/widgets/page_sheet.dart';
import '../../../routes/app_router.dart';
import '../../info/screens/contact_screen.dart';
import '../../profile/screens/about_screen.dart';
import '../../profile/screens/privacy_policy_screen.dart';

/// Site-wide footer with brand, navigation links, download buttons, and social icons.
class FooterSection extends StatelessWidget {
  const FooterSection({super.key, this.config});

  final Map<String, dynamic>? config;

  static Future<void> openExternalUrl(
    BuildContext context,
    String url, {
    LaunchMode mode = LaunchMode.externalApplication,
  }) async {
    final uri = Uri.parse(url);
    if (!await launchUrl(uri, mode: mode)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open $url')),
        );
      }
    }
  }

  static Future<void> openEmail(BuildContext context, String email) {
    return openExternalUrl(
      context,
      'mailto:$email',
      mode: LaunchMode.externalApplication,
    );
  }

  static Future<void> openPhone(BuildContext context, String phone) {
    return openExternalUrl(
      context,
      'tel:${phone.replaceAll(' ', '')}',
      mode: LaunchMode.externalApplication,
    );
  }

  static void openInternalPage(
    BuildContext context, {
    required String title,
    required Widget modal,
    required Widget screen,
  }) {
    if (MediaQuery.sizeOf(context).width >= 768) {
      PageSheet.show(context, title: title, child: modal);
    } else {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => screen),
      );
    }
  }

  static void openRoute(BuildContext context, String route) {
    context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final urls = _FooterUrls.fromConfig(config);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 1024;
    final isTablet = width >= 768;
    final rawCopyright = (config?['copyright_text'] as String?)?.trim();
    final copyright = (rawCopyright != null && rawCopyright.isNotEmpty)
        ? rawCopyright
        : '© ${DateTime.now().year} DODO Booker. All rights reserved.';

    return ColoredBox(
      color: const Color(0xFF111111),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Top banner ────────────────────────────────────────────────
          _FooterTopBanner(
            isDesktop: isDesktop,
            onGooglePlay: () => openExternalUrl(context, urls.googlePlayUrl),
            onAppStore: () => openExternalUrl(context, urls.appStoreUrl),
          ),

          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isDesktop ? 32 : 16,
              vertical: isDesktop ? 52 : 36,
            ),
            child: isDesktop
                ? _DesktopLayout(urls: urls, onLink: (action) => action(context))
                : isTablet
                    ? _TabletLayout(urls: urls, onLink: (action) => action(context))
                    : _MobileLayout(urls: urls, onLink: (action) => action(context)),
          ),
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: isDesktop ? 32 : 16,
              vertical: 20,
            ),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: Colors.white.withAlpha(20)),
              ),
            ),
            child: Text(
              copyright,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: Colors.white.withAlpha(100),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Footer top banner ─────────────────────────────────────────────────────────

class _FooterTopBanner extends StatelessWidget {
  final bool isDesktop;
  final VoidCallback onGooglePlay;
  final VoidCallback onAppStore;

  const _FooterTopBanner({
    required this.isDesktop,
    required this.onGooglePlay,
    required this.onAppStore,
  });

  @override
  Widget build(BuildContext context) {
    final hPad = isDesktop ? 32.0 : 16.0;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1A1714),
        border: Border(
          bottom: BorderSide(color: Colors.white.withAlpha(18)),
        ),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: hPad,
        vertical: isDesktop ? 36 : 28,
      ),
      child: isDesktop
          ? _BannerRow(onGooglePlay: onGooglePlay, onAppStore: onAppStore)
          : _BannerColumn(onGooglePlay: onGooglePlay, onAppStore: onAppStore),
    );
  }
}

class _BannerRow extends StatelessWidget {
  final VoidCallback onGooglePlay;
  final VoidCallback onAppStore;

  const _BannerRow({required this.onGooglePlay, required this.onAppStore});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: _BannerTextAndButtons(
            onGooglePlay: onGooglePlay,
            onAppStore: onAppStore,
          ),
        ),
        const SizedBox(width: 32),
        // Mascot thumbnail: 70×90, cropped from top
        ClipRect(
          child: SizedBox(
            width: 70,
            height: 90,
            child: OverflowBox(
              alignment: Alignment.topCenter,
              maxWidth: 70,
              maxHeight: double.infinity,
              child: Image.asset(
                'assets/images/dodo-mascot.png',
                width: 70,
                fit: BoxFit.fitWidth,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _BannerColumn extends StatelessWidget {
  final VoidCallback onGooglePlay;
  final VoidCallback onAppStore;

  const _BannerColumn({required this.onGooglePlay, required this.onAppStore});

  @override
  Widget build(BuildContext context) {
    return _BannerTextAndButtons(
      onGooglePlay: onGooglePlay,
      onAppStore: onAppStore,
    );
  }
}

class _BannerTextAndButtons extends StatelessWidget {
  final VoidCallback onGooglePlay;
  final VoidCallback onAppStore;

  const _BannerTextAndButtons({
    required this.onGooglePlay,
    required this.onAppStore,
  });

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 1024;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Home services, whenever you need them.',
          style: GoogleFonts.inter(
            fontSize: isDesktop ? 22 : 18,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Download the DODO Booker App',
          style: GoogleFonts.inter(
            fontSize: 14,
            color: Colors.white.withAlpha(160),
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            _BannerStoreButton(
              label: 'Google Play',
              icon: Icons.android_rounded,
              onTap: onGooglePlay,
            ),
            _BannerStoreButton(
              label: 'App Store',
              icon: Icons.phone_iphone_rounded,
              onTap: onAppStore,
            ),
          ],
        ),
      ],
    );
  }
}

class _BannerStoreButton extends StatefulWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _BannerStoreButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  State<_BannerStoreButton> createState() => _BannerStoreButtonState();
}

class _BannerStoreButtonState extends State<_BannerStoreButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: _hovered ? AppColors.gold : Colors.transparent,
            borderRadius: BorderRadius.circular(100),
            border: Border.all(
              color: _hovered ? AppColors.gold : Colors.white.withAlpha(80),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 18,
                color: _hovered ? AppColors.primary : Colors.white,
              ),
              const SizedBox(width: 8),
              Text(
                widget.label,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _hovered ? AppColors.primary : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _FooterAction = void Function(BuildContext context);

class _DesktopLayout extends StatelessWidget {
  const _DesktopLayout({required this.urls, required this.onLink});

  final _FooterUrls urls;
  final void Function(_FooterAction action) onLink;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 3, child: _BrandColumn(urls: urls, onLink: onLink)),
        const SizedBox(width: 32),
        Expanded(
          flex: 2,
          child: _LinkColumn(
            title: 'About Us',
            links: [
              _FooterLinkData('About DODO Booker', (context) => FooterSection.openInternalPage(
                    context,
                    title: 'About DODO Booker',
                    modal: const AboutScreen(inModal: true),
                    screen: const AboutScreen(),
                  )),
            ],
            onLink: onLink,
          ),
        ),
        Expanded(
          flex: 2,
          child: _LinkColumn(
            title: 'Help & Legal',
            links: _helpLegalLinks,
            onLink: onLink,
          ),
        ),
        Expanded(
          flex: 2,
          child: _LinkColumn(
            title: 'Contact Us',
            links: [
              _FooterLinkData('Contact Page', (context) => FooterSection.openRoute(context, AppRoutes.contact)),
              _FooterLinkData(urls.supportEmail, (context) => FooterSection.openEmail(context, urls.supportEmail)),
              _FooterLinkData(urls.supportPhone, (context) => FooterSection.openPhone(context, urls.supportPhone)),
              _FooterLinkData('Visit Website', (context) => FooterSection.openExternalUrl(context, urls.websiteUrl)),
            ],
            onLink: onLink,
          ),
        ),
      ],
    );
  }
}

class _TabletLayout extends StatelessWidget {
  const _TabletLayout({required this.urls, required this.onLink});

  final _FooterUrls urls;
  final void Function(_FooterAction action) onLink;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _BrandColumn(urls: urls, onLink: onLink, centered: true),
        const SizedBox(height: 32),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _LinkColumn(
                title: 'About Us',
                links: [
                  _FooterLinkData('About DODO Booker', (context) => FooterSection.openInternalPage(
                        context,
                        title: 'About DODO Booker',
                        modal: const AboutScreen(inModal: true),
                        screen: const AboutScreen(),
                      )),
                ],
                onLink: onLink,
              ),
            ),
            Expanded(
              child: _LinkColumn(
                title: 'Help & Legal',
                links: _helpLegalLinks,
                onLink: onLink,
              ),
            ),
            Expanded(
              child: _LinkColumn(
                title: 'Contact Us',
                links: [
                  _FooterLinkData('Contact Page', (context) => FooterSection.openRoute(context, AppRoutes.contact)),
                  _FooterLinkData(urls.supportEmail, (context) => FooterSection.openEmail(context, urls.supportEmail)),
                  _FooterLinkData(urls.supportPhone, (context) => FooterSection.openPhone(context, urls.supportPhone)),
                  _FooterLinkData('Visit Website', (context) => FooterSection.openExternalUrl(context, urls.websiteUrl)),
                ],
                onLink: onLink,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MobileLayout extends StatelessWidget {
  const _MobileLayout({required this.urls, required this.onLink});

  final _FooterUrls urls;
  final void Function(_FooterAction action) onLink;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _BrandColumn(urls: urls, onLink: onLink, centered: true),
        const SizedBox(height: 28),
        _LinkColumn(
          title: 'About Us',
          links: [
            _FooterLinkData('About DODO Booker', (context) => FooterSection.openInternalPage(
                  context,
                  title: 'About DODO Booker',
                  modal: const AboutScreen(inModal: true),
                  screen: const AboutScreen(),
                )),
          ],
          onLink: onLink,
        ),
        const SizedBox(height: 20),
        _LinkColumn(
          title: 'Help & Legal',
          links: _helpLegalLinks,
          onLink: onLink,
        ),
        const SizedBox(height: 20),
        _LinkColumn(
          title: 'Contact Us',
          links: [
            _FooterLinkData('Contact Page', (context) => FooterSection.openRoute(context, AppRoutes.contact)),
            _FooterLinkData(urls.supportEmail, (context) => FooterSection.openEmail(context, urls.supportEmail)),
            _FooterLinkData(urls.supportPhone, (context) => FooterSection.openPhone(context, urls.supportPhone)),
            _FooterLinkData('Visit Website', (context) => FooterSection.openExternalUrl(context, urls.websiteUrl)),
          ],
          onLink: onLink,
        ),
      ],
    );
  }
}

const _helpLegalLinks = [
  _FooterLinkData('Help & Support', _openHelp),
  _FooterLinkData('Privacy Policy', _openPrivacy),
  _FooterLinkData('Terms & Conditions', _openTerms),
  _FooterLinkData('Refund Policy', _openRefund),
];

void _openHelp(BuildContext context) =>
    FooterSection.openRoute(context, AppRoutes.help);

void _openPrivacy(BuildContext context) => FooterSection.openInternalPage(
      context,
      title: 'Privacy Policy',
      modal: const PrivacyPolicyScreen(inModal: true),
      screen: const PrivacyPolicyScreen(),
    );

void _openTerms(BuildContext context) => FooterSection.openInternalPage(
      context,
      title: 'Terms & Conditions',
      modal: const TermsScreen(inModal: true),
      screen: const TermsScreen(),
    );

void _openRefund(BuildContext context) =>
    FooterSection.openRoute(context, AppRoutes.refundPolicy);

class _BrandColumn extends StatelessWidget {
  const _BrandColumn({
    required this.urls,
    required this.onLink,
    this.centered = false,
  });

  final _FooterUrls urls;
  final void Function(_FooterAction action) onLink;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final align = centered ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final textAlign = centered ? TextAlign.center : TextAlign.start;

    return Column(
      crossAxisAlignment: align,
      children: [
        BrandingLogo(height: 40, fit: BoxFit.contain),
        const SizedBox(height: 12),
        Text(
          'DODO Booker',
          textAlign: textAlign,
          style: GoogleFonts.inter(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: centered ? 320 : 280,
          child: Text(
            'Home services whenever you need them.',
            textAlign: textAlign,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: Colors.white.withAlpha(160),
              height: 1.55,
            ),
          ),
        ),
        const SizedBox(height: 24),
        Wrap(
          alignment: centered ? WrapAlignment.center : WrapAlignment.start,
          spacing: 12,
          runSpacing: 12,
          children: [
            _DownloadButton(
              label: 'Google Play',
              icon: Icons.android_rounded,
              onTap: () => onLink(
                (ctx) => FooterSection.openExternalUrl(ctx, urls.googlePlayUrl),
              ),
            ),
            _DownloadButton(
              label: 'App Store',
              icon: Icons.phone_iphone_rounded,
              onTap: () => onLink(
                (ctx) => FooterSection.openExternalUrl(ctx, urls.appStoreUrl),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        _SocialRow(urls: urls, onLink: onLink, centered: centered),
      ],
    );
  }
}

class _LinkColumn extends StatelessWidget {
  const _LinkColumn({
    required this.title,
    required this.links,
    required this.onLink,
  });

  final String title;
  final List<_FooterLinkData> links;
  final void Function(_FooterAction action) onLink;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.white,
            letterSpacing: 0.3,
          ),
        ),
        const SizedBox(height: 14),
        for (final link in links) ...[
          _FooterLink(
            label: link.label,
            onTap: () => onLink(link.action),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _FooterLink extends StatefulWidget {
  const _FooterLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_FooterLink> createState() => _FooterLinkState();
}

class _FooterLinkState extends State<_FooterLink> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: Text(
          widget.label,
          style: GoogleFonts.inter(
            fontSize: 13,
            color: _hovered ? AppColors.gold : Colors.white.withAlpha(140),
            fontWeight: _hovered ? FontWeight.w500 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

class _DownloadButton extends StatefulWidget {
  const _DownloadButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_DownloadButton> createState() => _DownloadButtonState();
}

class _DownloadButtonState extends State<_DownloadButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: _hovered
                ? AppColors.gold
                : Colors.white.withAlpha(16),
            borderRadius: BorderRadius.circular(100),
            border: Border.all(
              color: _hovered
                  ? AppColors.gold
                  : Colors.white.withAlpha(50),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 18,
                color: _hovered ? AppColors.primary : Colors.white.withAlpha(200),
              ),
              const SizedBox(width: 8),
              Text(
                widget.label,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _hovered ? AppColors.primary : Colors.white.withAlpha(200),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SocialRow extends StatelessWidget {
  const _SocialRow({
    required this.urls,
    required this.onLink,
    this.centered = false,
  });

  final _FooterUrls urls;
  final void Function(_FooterAction action) onLink;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final social in urls.socialLinks)
          _SocialIconButton(
            tooltip: social.label,
            icon: social.icon,
            onTap: () => onLink(
              (ctx) => FooterSection.openExternalUrl(ctx, social.url),
            ),
          ),
      ],
    );
  }
}

class _SocialIconButton extends StatefulWidget {
  const _SocialIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_SocialIconButton> createState() => _SocialIconButtonState();
}

class _SocialIconButtonState extends State<_SocialIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: _hovered ? AppColors.gold : Colors.white.withAlpha(16),
              shape: BoxShape.circle,
              border: Border.all(
                color: _hovered ? AppColors.gold : Colors.white.withAlpha(50),
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              widget.icon,
              size: 18,
              color: _hovered ? AppColors.primary : Colors.white.withAlpha(200),
            ),
          ),
        ),
      ),
    );
  }
}

class _FooterLinkData {
  final String label;
  final _FooterAction action;
  const _FooterLinkData(this.label, this.action);
}

class _SocialLink {
  final String label;
  final IconData icon;
  final String url;
  const _SocialLink(this.label, this.icon, this.url);
}

class _FooterUrls {
  final String supportEmail;
  final String supportPhone;
  final String websiteUrl;
  final String googlePlayUrl;
  final String appStoreUrl;
  final String facebookUrl;
  final String instagramUrl;
  final String twitterUrl;
  final String linkedinUrl;
  final String youtubeUrl;

  const _FooterUrls({
    required this.supportEmail,
    required this.supportPhone,
    required this.websiteUrl,
    required this.googlePlayUrl,
    required this.appStoreUrl,
    required this.facebookUrl,
    required this.instagramUrl,
    required this.twitterUrl,
    required this.linkedinUrl,
    required this.youtubeUrl,
  });

  factory _FooterUrls.fromConfig(Map<String, dynamic>? config) {
    String v(String key, String fallback) {
      final val = config?[key] as String?;
      return (val != null && val.trim().isNotEmpty) ? val.trim() : fallback;
    }
    return _FooterUrls(
      supportEmail: v('support_email', ContactScreen.supportEmail),
      supportPhone: v('support_phone', ContactScreen.supportPhone),
      websiteUrl: v('website_url', ContactScreen.websiteUrl),
      googlePlayUrl: v('google_play_url',
          'https://play.google.com/store/apps/details?id=com.example.customer_app'),
      appStoreUrl: v('app_store_url',
          'https://apps.apple.com/app/dodo-booker/id000000000'),
      facebookUrl: v('facebook_url', 'https://facebook.com/dodobooker'),
      instagramUrl: v('instagram_url', 'https://instagram.com/dodobooker'),
      twitterUrl: v('twitter_url', 'https://twitter.com/dodobooker'),
      linkedinUrl: v('linkedin_url', 'https://linkedin.com/company/dodobooker'),
      youtubeUrl: v('youtube_url', 'https://youtube.com/@dodobooker'),
    );
  }

  List<_SocialLink> get socialLinks => [
        _SocialLink('Facebook', Icons.public_rounded, facebookUrl),
        _SocialLink('Instagram', Icons.camera_alt_outlined, instagramUrl),
        _SocialLink('X (Twitter)', Icons.alternate_email_rounded, twitterUrl),
        _SocialLink('LinkedIn', Icons.work_outline_rounded, linkedinUrl),
        _SocialLink('YouTube', Icons.play_circle_outline_rounded, youtubeUrl),
      ];
}
