import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/nominatim_service.dart';
import '../../../models/address_model.dart';

class LocationPickerScreen extends ConsumerStatefulWidget {
  const LocationPickerScreen({super.key});

  static Future<AddressModel?> push(BuildContext context) =>
      Navigator.of(context).push<AddressModel>(
        MaterialPageRoute(builder: (_) => const LocationPickerScreen()),
      );

  @override
  ConsumerState<LocationPickerScreen> createState() =>
      _LocationPickerScreenState();
}

class _LocationPickerScreenState extends ConsumerState<LocationPickerScreen> {
  final _searchCtrl = TextEditingController();
  final _focus = FocusNode();
  List<NominatimSearchResult> _results = [];
  bool _searching = false;
  bool _fetchingGps = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onSearchChanged(String query) {
    _debounce?.cancel();
    if (query.trim().isEmpty) {
      setState(() {
        _results = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      final results = await NominatimService().search(query);
      if (mounted) {
        setState(() {
          _results = results;
          _searching = false;
        });
      }
    });
  }

  Future<void> _useCurrentLocation() async {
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

      NominatimAddress? addr;
      try {
        addr = await NominatimService()
            .reverseGeocode(pos.latitude, pos.longitude);
      } catch (_) {}

      if (mounted) {
        Navigator.of(context).pop(AddressModel(
          id: 'temp_${DateTime.now().millisecondsSinceEpoch}',
          label: addr?.formattedLabel ?? 'My Location',
          line1: addr?.line1 ?? 'Current Location',
          city: addr?.city ?? '',
          state: addr?.state ?? '',
          pincode: addr?.pincode ?? '',
          latitude: pos.latitude,
          longitude: pos.longitude,
        ));
      }
    } catch (_) {
      if (mounted) setState(() => _fetchingGps = false);
    }
  }

  void _selectResult(NominatimSearchResult result) {
    final parts = result.displayName.split(',');
    final line1 =
        parts.isNotEmpty ? parts[0].trim() : result.displayName;
    Navigator.of(context).pop(AddressModel(
      id: 'temp_${DateTime.now().millisecondsSinceEpoch}',
      label: result.shortLabel,
      line1: line1,
      city: result.city ?? (parts.length > 1 ? parts[1].trim() : ''),
      state: parts.length > 2 ? parts[2].trim() : '',
      pincode: '',
      latitude: result.lat,
      longitude: result.lon,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: const Color(0xFFFBF8F3),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFBF8F3),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded,
              color: Color(0xFF1A1714)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Select Location',
          style: GoogleFonts.inter(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF1A1714),
          ),
        ),
      ),
      body: Column(
        children: [
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _searchCtrl,
              focusNode: _focus,
              onChanged: _onSearchChanged,
              style: GoogleFonts.inter(fontSize: 14),
              decoration: InputDecoration(
                hintText:
                    'Search for your location/society/apartment',
                hintStyle: GoogleFonts.inter(
                    fontSize: 13, color: AppColors.textHint),
                prefixIcon: const Icon(Icons.search_rounded,
                    size: 20, color: AppColors.textSecondary),
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 1.5),
                        ),
                      )
                    : null,
                filled: true,
                fillColor:
                    cs.surfaceContainerHighest.withAlpha(80),
                contentPadding: const EdgeInsets.symmetric(
                    vertical: 12, horizontal: 16),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        BorderSide(color: cs.primary, width: 1.5)),
              ),
            ),
          ),
          const SizedBox(height: 4),
          InkWell(
            onTap: _fetchingGps ? null : _useCurrentLocation,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: 20, vertical: 14),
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
          Expanded(
            child: _results.isNotEmpty
                ? ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: _results.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, indent: 56),
                    itemBuilder: (_, i) {
                      final r = _results[i];
                      return ListTile(
                        leading: const Icon(
                            Icons.location_on_outlined,
                            size: 20,
                            color: AppColors.textSecondary),
                        title: Text(
                          r.shortLabel,
                          style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          r.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.textSecondary),
                        ),
                        onTap: () => _selectResult(r),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 2),
                      );
                    },
                  )
                : !_searching &&
                        _searchCtrl.text.trim().isNotEmpty
                    ? Center(
                        child: Text(
                          'No results found',
                          style: GoogleFonts.inter(
                              fontSize: 13,
                              color: AppColors.textSecondary),
                        ),
                      )
                    : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
