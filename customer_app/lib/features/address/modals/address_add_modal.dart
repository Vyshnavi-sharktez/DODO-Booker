import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/nominatim_service.dart';
import '../../../core/widgets/location_picker_sheet.dart' show PickedLocation;
import '../../../features/home/services/home_providers.dart';
import '../../../models/address_model.dart';
import '../services/address_providers.dart';

enum _AddStep { search, map }

class AddressAddModal extends ConsumerStatefulWidget {
  const AddressAddModal({super.key, this.fullScreen = false});

  final bool fullScreen;

  static Future<AddressModel?> show(BuildContext context) {
    final isMobile = MediaQuery.sizeOf(context).width < 600;
    if (isMobile) {
      return Navigator.of(context).push<AddressModel>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => const AddressAddModal(fullScreen: true),
        ),
      );
    }
    return showDialog<AddressModel>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black54,
      builder: (_) => const AddressAddModal(),
    );
  }

  @override
  ConsumerState<AddressAddModal> createState() => _AddressAddModalState();
}

class _AddressAddModalState extends ConsumerState<AddressAddModal> {
  _AddStep _step = _AddStep.search;

  // ── Step 1 ────────────────────────────────────────────────────────────────
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  List<NominatimSearchResult> _results = [];
  bool _searching = false;
  bool _fetchingGps = false;
  Timer? _debounce;

  // ── Step 2 ────────────────────────────────────────────────────────────────
  final MapController _mapCtrl = MapController();
  LatLng _mapCenter = const LatLng(17.3850, 78.4867);
  double _mapZoom = 15.0;
  NominatimAddress? _geocoded;
  bool _reverseLoading = false;
  Timer? _reverseDebounce;

  final _houseCtrl = TextEditingController();
  final _landmarkCtrl = TextEditingController();
  String _label = 'Home';
  bool _saving = false;
  String? _saveError;

  static const _types = ['Home', 'Office', 'Other'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _reverseDebounce?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _houseCtrl.dispose();
    _landmarkCtrl.dispose();
    super.dispose();
  }

  // ── Step 1 actions ────────────────────────────────────────────────────────

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    if (q.trim().isEmpty) {
      setState(() {
        _results = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      final r = await NominatimService().search(q);
      if (mounted) {
        setState(() {
          _results = r;
          _searching = false;
        });
      }
    });
  }

  Future<void> _useGps() async {
    if (_fetchingGps) return;
    setState(() => _fetchingGps = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) setState(() => _fetchingGps = false);
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 10));
      if (mounted) _goToMap(pos.latitude, pos.longitude);
    } catch (_) {
      if (mounted) setState(() => _fetchingGps = false);
    }
  }

  void _selectResult(NominatimSearchResult r) => _goToMap(r.lat, r.lon);

  void _selectRecent(PickedLocation loc) => _goToMap(loc.lat, loc.lng);

  void _goToMap(double lat, double lng) {
    setState(() => _fetchingGps = false);
    final isMobile = MediaQuery.sizeOf(context).width < 600;
    if (isMobile) {
      Navigator.of(context)
          .push<AddressModel>(MaterialPageRoute(
            builder: (_) => _MapConfirmPage(initialCenter: LatLng(lat, lng)),
          ))
          .then((result) {
        if (result != null && mounted) Navigator.of(context).pop(result);
      });
    } else {
      setState(() {
        _step = _AddStep.map;
        _mapCenter = LatLng(lat, lng);
      });
      _doReverseGeocode(lat, lng);
    }
  }

  // ── Step 2 actions ────────────────────────────────────────────────────────

  Future<void> _doReverseGeocode(double lat, double lng) async {
    setState(() {
      _reverseLoading = true;
      _geocoded = null;
    });
    try {
      final addr = await NominatimService().reverseGeocode(lat, lng);
      if (mounted) {
        setState(() {
          _geocoded = addr;
          _reverseLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _reverseLoading = false);
    }
  }

  void _onMapPositionChanged(MapCamera cam, bool hasGesture) {
    if (!hasGesture) return;
    setState(() {
      _mapCenter = cam.center;
      _mapZoom = cam.zoom;
    });
    _reverseDebounce?.cancel();
    _reverseDebounce = Timer(const Duration(milliseconds: 800), () {
      _doReverseGeocode(cam.center.latitude, cam.center.longitude);
    });
  }

  Future<void> _save() async {
    final house = _houseCtrl.text.trim();
    if (house.isEmpty) {
      setState(() => _saveError = 'Enter your house / flat number.');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final landmark = _landmarkCtrl.text.trim();
      final saved = await ref.read(addressNotifierProvider.notifier).create(
            addressType: _label,
            addressLine1: house,
            addressLine2: landmark.isEmpty ? null : landmark,
            city: _geocoded?.city ?? '',
            province: _geocoded?.state ?? '',
            pincode: _geocoded?.pincode ?? '',
            latitude: _mapCenter.latitude,
            longitude: _mapCenter.longitude,
          );
      if (mounted) { Navigator.of(context).pop(saved); }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (widget.fullScreen) {
      return PopScope(
        canPop: _step == _AddStep.search,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _step == _AddStep.map) {
            setState(() => _step = _AddStep.search);
          }
        },
        child: Scaffold(
          body: SafeArea(
            child: _step == _AddStep.search
                ? _buildSearch(context)
                : _buildMap(context),
          ),
        ),
      );
    }

    return PopScope(
      canPop: _step == _AddStep.search,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step == _AddStep.map) {
          setState(() => _step = _AddStep.search);
        }
      },
      child: Dialog(
        insetPadding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 32,
          bottom: MediaQuery.viewInsetsOf(context).bottom > 0
              ? MediaQuery.viewInsetsOf(context).bottom + 8
              : 32,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 480,
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeInOut,
            child: _step == _AddStep.search
                ? _buildSearch(context)
                : _buildMap(context),
          ),
        ),
      ),
    );
  }

  // ── Step 1: Search ────────────────────────────────────────────────────────

  Widget _buildSearch(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final recent = ref.watch(selectedLocationProvider);
    final showRecents = recent != null && _results.isEmpty;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: Row(
            children: [
              const Icon(Icons.add_location_alt_rounded,
                  size: 20, color: AppColors.textPrimary),
              const SizedBox(width: 10),
              Text(
                'Add Address',
                style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        // Search field
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextField(
            controller: _searchCtrl,
            focusNode: _searchFocus,
            onChanged: _onSearchChanged,
            style: GoogleFonts.inter(fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Search for location, society, apartment…',
              hintStyle:
                  GoogleFonts.inter(fontSize: 13, color: AppColors.textHint),
              prefixIcon: const Icon(Icons.search_rounded,
                  size: 20, color: AppColors.textSecondary),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 1.5)),
                    )
                  : null,
              filled: true,
              fillColor: cs.surfaceContainerHighest.withAlpha(80),
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: cs.primary, width: 1.5)),
            ),
          ),
        ),

        const SizedBox(height: 2),

        // Use current location row
        InkWell(
          onTap: _fetchingGps ? null : _useGps,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: [
                _fetchingGps
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: AppColors.textPrimary),
                      )
                    : const Icon(Icons.my_location_rounded,
                        size: 20, color: AppColors.textPrimary),
                const SizedBox(width: 12),
                Text(
                  'Use current location',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),

        const Divider(height: 1),

        // Recents
        if (showRecents) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
            child: Text(
              'Recent',
              style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary),
            ),
          ),
          InkWell(
            onTap: () => _selectRecent(recent),
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.history_rounded,
                      size: 18, color: AppColors.textSecondary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      recent.label,
                      style: GoogleFonts.inter(
                          fontSize: 13, color: AppColors.textPrimary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded,
                      size: 16, color: AppColors.textHint),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],

        // Search results
        if (_results.isNotEmpty)
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: _results.length,
            separatorBuilder: (_, _) =>
                const Divider(height: 1, indent: 56),
            itemBuilder: (_, i) {
              final r = _results[i];
              return ListTile(
                leading: const Icon(Icons.location_on_outlined,
                    size: 20, color: AppColors.textSecondary),
                title: Text(r.shortLabel,
                    style: GoogleFonts.inter(
                        fontSize: 13, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  r.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      fontSize: 12, color: AppColors.textSecondary),
                ),
                onTap: () => _selectResult(r),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              );
            },
          )
        else if (!_searching && _searchCtrl.text.trim().isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text('No results found',
                  style: GoogleFonts.inter(
                      fontSize: 13, color: AppColors.textSecondary)),
            ),
          ),
        ] else
          const SizedBox(height: 8),
      ],
      ),
    );
  }

  // ── Step 2: Map + details ─────────────────────────────────────────────────

  Widget _buildMap(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final geocodedLabel = _reverseLoading
        ? 'Detecting location…'
        : (_geocoded?.formattedLabel ?? 'Unknown location');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header with back
        Container(
          padding: const EdgeInsets.fromLTRB(4, 10, 8, 10),
          child: Row(
            children: [
              IconButton(
                onPressed: () => setState(() => _step = _AddStep.search),
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
                visualDensity: VisualDensity.compact,
              ),
              Text(
                'Confirm Location',
                style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        // Map
        SizedBox(
          height: 250,
          child: Stack(
            children: [
              FlutterMap(
                mapController: _mapCtrl,
                options: MapOptions(
                  initialCenter: _mapCenter,
                  initialZoom: _mapZoom,
                  onPositionChanged: _onMapPositionChanged,
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.dodo.customer_app',
                  ),
                ],
              ),
              // Crosshair pin
              IgnorePointer(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(Icons.location_pin,
                          size: 44, color: AppColors.primary),
                      SizedBox(height: 22),
                    ],
                  ),
                ),
              ),
              // Detected area label
              Positioned(
                bottom: 8,
                left: 8,
                right: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: cs.surface.withAlpha(230),
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: const [
                      BoxShadow(
                          color: Color(0x1A000000),
                          blurRadius: 4,
                          offset: Offset(0, 2))
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_reverseLoading)
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        )
                      else
                        const Icon(Icons.place_rounded,
                            size: 14, color: AppColors.primary),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          geocodedLabel,
                          style: GoogleFonts.inter(
                              fontSize: 12, fontWeight: FontWeight.w500),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        // Form
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Address type chips
              Row(
                children: _types.map((type) {
                  final selected = _label == type;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(type),
                      selected: selected,
                      onSelected: (_) => setState(() => _label = type),
                      selectedColor: cs.primary.withAlpha(25),
                      labelStyle: TextStyle(
                        color:
                            selected ? cs.primary : cs.onSurfaceVariant,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        fontSize: 13,
                      ),
                      side: BorderSide(
                        color: selected
                            ? cs.primary
                            : cs.outline.withAlpha(80),
                        width: selected ? 1.5 : 1,
                      ),
                      backgroundColor: cs.surface,
                      showCheckmark: false,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),

              // House / Flat Number
              TextField(
                controller: _houseCtrl,
                onChanged: (_) {
                  if (_saveError != null) setState(() => _saveError = null);
                },
                style: GoogleFonts.inter(fontSize: 14),
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'House / Flat No., Floor',
                  hintText: 'e.g. 204, Sunrise Apartments',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide:
                          BorderSide(color: cs.outline.withAlpha(80))),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide:
                          BorderSide(color: cs.primary, width: 1.5)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 12),
                  isDense: true,
                ),
              ),

              const SizedBox(height: 10),

              // Landmark
              TextField(
                controller: _landmarkCtrl,
                style: GoogleFonts.inter(fontSize: 14),
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Landmark (Optional)',
                  hintText: 'e.g. Near City Mall',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide:
                          BorderSide(color: cs.outline.withAlpha(80))),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide:
                          BorderSide(color: cs.primary, width: 1.5)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 12),
                  isDense: true,
                ),
              ),

              if (_saveError != null) ...[
                const SizedBox(height: 6),
                Text(_saveError!,
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.error)),
              ],

              const SizedBox(height: 14),

              // Save button
              FilledButton(
                onPressed: _saving ? null : _save,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48)),
                child: _saving
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Colors.white))
                    : Text('Save Address',
                        style: GoogleFonts.inter(
                            fontSize: 15, fontWeight: FontWeight.w700)),
              ),

              SizedBox(
                  height: MediaQuery.of(context).padding.bottom + 16),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Full-page map confirm (mobile only) ───────────────────────────────────────

class _MapConfirmPage extends ConsumerStatefulWidget {
  final LatLng initialCenter;
  const _MapConfirmPage({required this.initialCenter});

  @override
  ConsumerState<_MapConfirmPage> createState() => _MapConfirmPageState();
}

class _MapConfirmPageState extends ConsumerState<_MapConfirmPage> {
  final MapController _mapCtrl = MapController();
  late LatLng _mapCenter;
  double _mapZoom = 15.0;
  NominatimAddress? _geocoded;
  bool _reverseLoading = false;
  Timer? _reverseDebounce;

  final _houseCtrl = TextEditingController();
  final _landmarkCtrl = TextEditingController();
  String _label = 'Home';
  bool _saving = false;
  String? _saveError;

  static const _types = ['Home', 'Office', 'Other'];

  @override
  void initState() {
    super.initState();
    _mapCenter = widget.initialCenter;
    _doReverseGeocode(_mapCenter.latitude, _mapCenter.longitude);
  }

  @override
  void dispose() {
    _reverseDebounce?.cancel();
    _houseCtrl.dispose();
    _landmarkCtrl.dispose();
    super.dispose();
  }

  Future<void> _doReverseGeocode(double lat, double lng) async {
    setState(() {
      _reverseLoading = true;
      _geocoded = null;
    });
    try {
      final addr = await NominatimService().reverseGeocode(lat, lng);
      if (mounted) setState(() { _geocoded = addr; _reverseLoading = false; });
    } catch (_) {
      if (mounted) setState(() => _reverseLoading = false);
    }
  }

  void _onMapPositionChanged(MapCamera cam, bool hasGesture) {
    if (!hasGesture) return;
    setState(() { _mapCenter = cam.center; _mapZoom = cam.zoom; });
    _reverseDebounce?.cancel();
    _reverseDebounce = Timer(const Duration(milliseconds: 800), () {
      _doReverseGeocode(cam.center.latitude, cam.center.longitude);
    });
  }

  Future<void> _save() async {
    final house = _houseCtrl.text.trim();
    if (house.isEmpty) {
      setState(() => _saveError = 'Enter your house / flat number.');
      return;
    }
    setState(() { _saving = true; _saveError = null; });
    try {
      final landmark = _landmarkCtrl.text.trim();
      final saved = await ref.read(addressNotifierProvider.notifier).create(
        addressType: _label,
        addressLine1: house,
        addressLine2: landmark.isEmpty ? null : landmark,
        city: _geocoded?.city ?? '',
        province: _geocoded?.state ?? '',
        pincode: _geocoded?.pincode ?? '',
        latitude: _mapCenter.latitude,
        longitude: _mapCenter.longitude,
      );
      if (mounted) Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) setState(() { _saving = false; _saveError = e.toString().replaceFirst('Exception: ', ''); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final geocodedLabel = _reverseLoading
        ? 'Detecting location…'
        : (_geocoded?.formattedLabel ?? 'Unknown location');

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(),
        title: Text('Confirm Location',
            style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w700)),
        elevation: 0,
      ),
      resizeToAvoidBottomInset: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Map stays fixed — never squished by keyboard
          SizedBox(
            height: 240,
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapCtrl,
                    options: MapOptions(
                      initialCenter: _mapCenter,
                      initialZoom: _mapZoom,
                      onPositionChanged: _onMapPositionChanged,
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.dodo.customer_app',
                      ),
                    ],
                  ),
                  IgnorePointer(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(Icons.location_pin, size: 44, color: AppColors.primary),
                          SizedBox(height: 22),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 8, left: 8, right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: cs.surface.withAlpha(230),
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 4, offset: Offset(0, 2))],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_reverseLoading)
                            const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5))
                          else
                            const Icon(Icons.place_rounded, size: 14, color: AppColors.primary),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(geocodedLabel,
                              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w500),
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Form — scrollable, shifts up with keyboard via inset padding
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: _types.map((type) {
                      final selected = _label == type;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(type),
                          selected: selected,
                          onSelected: (_) => setState(() => _label = type),
                          selectedColor: cs.primary.withAlpha(25),
                          labelStyle: TextStyle(
                            color: selected ? cs.primary : cs.onSurfaceVariant,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            fontSize: 13,
                          ),
                          side: BorderSide(
                            color: selected ? cs.primary : cs.outline.withAlpha(80),
                            width: selected ? 1.5 : 1,
                          ),
                          backgroundColor: cs.surface,
                          showCheckmark: false,
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _houseCtrl,
                    onChanged: (_) { if (_saveError != null) setState(() => _saveError = null); },
                    style: GoogleFonts.inter(fontSize: 14),
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: 'House / Flat No., Floor',
                      hintText: 'e.g. 204, Sunrise Apartments',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cs.outline.withAlpha(80))),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cs.primary, width: 1.5)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _landmarkCtrl,
                    style: GoogleFonts.inter(fontSize: 14),
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: 'Landmark (Optional)',
                      hintText: 'e.g. Near City Mall',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cs.outline.withAlpha(80))),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: cs.primary, width: 1.5)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      isDense: true,
                    ),
                  ),
                  if (_saveError != null) ...[
                    const SizedBox(height: 6),
                    Text(_saveError!, style: const TextStyle(fontSize: 12, color: AppColors.error)),
                  ],
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    child: _saving
                        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                        : Text('Save Address', style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                  SizedBox(height: MediaQuery.of(context).padding.bottom + 24),
                ],
              ),
            ),
              ),
            ),
          ],
        ),
    );
  }
}
