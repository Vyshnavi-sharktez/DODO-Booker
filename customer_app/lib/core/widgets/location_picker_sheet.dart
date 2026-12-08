import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_colors.dart';
import '../services/nominatim_service.dart';
import '../../features/address/screens/map_picker_screen.dart';

class PickedLocation {
  final double lat;
  final double lng;
  final String label;
  const PickedLocation({required this.lat, required this.lng, required this.label});
}

/// Bottom sheet that lets the user search, GPS-pick, or map-pick a location.
/// Returns [PickedLocation] via [Navigator.pop].
class LocationPickerSheet extends StatefulWidget {
  const LocationPickerSheet({super.key});

  static Future<PickedLocation?> show(BuildContext context) {
    return showModalBottomSheet<PickedLocation>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const LocationPickerSheet(),
    );
  }

  @override
  State<LocationPickerSheet> createState() => _LocationPickerSheetState();
}

class _LocationPickerSheetState extends State<LocationPickerSheet> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  List<NominatimSearchResult> _results = [];
  bool _searching = false;
  bool _fetchingGps = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() {
        _results = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 600), () async {
      final results = await NominatimService().search(value.trim());
      if (mounted) {
        setState(() {
          _results = results;
          _searching = false;
        });
      }
    });
  }

  Future<void> _useMyLocation() async {
    if (_fetchingGps) return;
    setState(() => _fetchingGps = true);
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) setState(() => _fetchingGps = false);
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 10));

      String label = 'My Location';
      try {
        final addr = await NominatimService().reverseGeocode(pos.latitude, pos.longitude);
        label = addr.formattedLabel ?? 'My Location';
      } catch (_) {}

      if (mounted) {
        Navigator.of(context).pop(PickedLocation(
          lat: pos.latitude,
          lng: pos.longitude,
          label: label,
        ));
      }
    } catch (_) {
      if (mounted) setState(() => _fetchingGps = false);
    }
  }

  void _selectResult(NominatimSearchResult r) {
    Navigator.of(context).pop(PickedLocation(
      lat: r.latitude,
      lng: r.longitude,
      label: r.shortLabel,
    ));
  }

  Future<void> _openMap() async {
    final result = await showDialog<MapPickerResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const MapPickerDialog(),
    );
    if (result != null && mounted) {
      final label = result.line1 ?? result.city ?? 'Selected location';
      Navigator.of(context).pop(PickedLocation(
        lat: result.latitude,
        lng: result.longitude,
        label: label,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.80;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 8),
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFDDD8D2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 16, 12),
                child: Row(
                  children: [
                    Text(
                      'Choose a location',
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _openMap,
                      icon: const Icon(Icons.map_outlined, size: 16),
                      label: const Text('Map'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        textStyle: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F2EE),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TextField(
                    controller: _ctrl,
                    focusNode: _focus,
                    onChanged: _onChanged,
                    style: GoogleFonts.inter(fontSize: 14, color: AppColors.textPrimary),
                    decoration: InputDecoration(
                      hintText: 'Search city, area or address...',
                      hintStyle: GoogleFonts.inter(fontSize: 14, color: AppColors.textHint),
                      prefixIcon: const Icon(Icons.search_rounded,
                          size: 20, color: Color(0xFF9A948C)),
                      suffixIcon: _searching
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 1.5, color: AppColors.primary),
                              ),
                            )
                          : _ctrl.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close_rounded, size: 18),
                                  onPressed: () {
                                    _ctrl.clear();
                                    _onChanged('');
                                  },
                                )
                              : null,
                      border: InputBorder.none,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                onTap: _fetchingGps ? null : _useMyLocation,
                leading: Container(
                  width: 36,
                  height: 36,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE8F4FD),
                    shape: BoxShape.circle,
                  ),
                  child: _fetchingGps
                      ? const Padding(
                          padding: EdgeInsets.all(9),
                          child: CircularProgressIndicator(
                              strokeWidth: 1.5, color: Color(0xFF1A73E8)),
                        )
                      : const Icon(Icons.my_location_rounded,
                          size: 18, color: Color(0xFF1A73E8)),
                ),
                title: Text(
                  'Get Live Location',
                  style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary),
                ),
                subtitle: Text(
                  'Use your current GPS location',
                  style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary),
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: _results.isEmpty && !_searching
                    ? Padding(
                        padding:
                            const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.location_on_outlined,
                                size: 36, color: Color(0xFFDDD8D2)),
                            const SizedBox(height: 12),
                            Text(
                              _ctrl.text.isEmpty
                                  ? 'Type to search for a location'
                                  : 'No results found',
                              style: GoogleFonts.inter(
                                  fontSize: 13, color: AppColors.textSecondary),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: _results.length,
                        separatorBuilder: (_, _) =>
                            const Divider(height: 1, indent: 52),
                        itemBuilder: (_, i) {
                          final r = _results[i];
                          final parts = r.displayName.split(', ');
                          final title = parts.first;
                          final subtitle = parts.length > 1
                              ? parts.skip(1).take(2).join(', ')
                              : null;
                          return ListTile(
                            leading: Container(
                              width: 36,
                              height: 36,
                              decoration: const BoxDecoration(
                                color: Color(0xFFF5F2EE),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.location_on_outlined,
                                  size: 18, color: AppColors.primary),
                            ),
                            title: Text(
                              title,
                              style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: subtitle != null
                                ? Text(
                                    subtitle,
                                    style: GoogleFonts.inter(
                                        fontSize: 12,
                                        color: AppColors.textSecondary),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  )
                                : null,
                            onTap: () => _selectResult(r),
                          );
                        },
                      ),
              ),
              SizedBox(height: MediaQuery.of(context).padding.bottom + 8),
            ],
          ),
        ),
      ),
    );
  }
}
