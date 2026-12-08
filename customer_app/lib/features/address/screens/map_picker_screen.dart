import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/nominatim_service.dart';

class MapPickerResult {
  final double latitude;
  final double longitude;
  final String? line1;
  final String? city;
  final String? state;
  final String? pincode;

  const MapPickerResult({
    required this.latitude,
    required this.longitude,
    this.line1,
    this.city,
    this.state,
    this.pincode,
  });
}

class MapPickerDialog extends StatefulWidget {
  final double? initialLatitude;
  final double? initialLongitude;

  const MapPickerDialog({super.key, this.initialLatitude, this.initialLongitude});

  @override
  State<MapPickerDialog> createState() => _MapPickerDialogState();
}

class _MapPickerDialogState extends State<MapPickerDialog> {
  static const _fallback = LatLng(17.3850, 78.4867);
  static const _streetZoom = 13.0;

  late final MapController _mapController;
  late final TextEditingController _searchCtrl;

  late LatLng _selectedLatLng;
  double _currentZoom = _streetZoom;
  bool _isConfirming = false;
  bool _userHasInteracted = false;

  List<NominatimSearchResult> _searchResults = [];
  bool _searching = false;
  bool _showResults = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _mapController = MapController();
    _searchCtrl = TextEditingController();

    if (widget.initialLatitude != null && widget.initialLongitude != null) {
      _selectedLatLng =
          LatLng(widget.initialLatitude!, widget.initialLongitude!);
      _currentZoom = 15;
    } else {
      _selectedLatLng = _fallback;
      _tryJumpToCurrentLocation();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() {
        _searchResults = [];
        _showResults = false;
      });
      return;
    }
    _debounce =
        Timer(const Duration(milliseconds: 500), () => _doSearch(value));
  }

  Future<void> _doSearch(String query) async {
    if (!mounted) return;
    setState(() {
      _searching = true;
      _showResults = true;
    });
    try {
      final results =
          await NominatimService().search(query, countrycodes: 'in');
      if (!mounted) return;
      setState(() {
        _searchResults = results;
        _searching = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _searchResults = [];
        _searching = false;
      });
    }
  }

  void _selectSearchResult(NominatimSearchResult result) {
    final newCenter = LatLng(result.lat, result.lon);
    _userHasInteracted = true;
    setState(() {
      _selectedLatLng = newCenter;
      _showResults = false;
      _searchResults = [];
      _searchCtrl.text = result.displayName;
    });
    try {
      _mapController.move(newCenter, 15);
    } catch (_) {}
  }

  Future<void> _tryJumpToCurrentLocation() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 8));
      if (!mounted) return;
      if (_userHasInteracted) return;
      _mapController.move(LatLng(pos.latitude, pos.longitude), 15);
    } catch (_) {}
  }

  Future<void> _confirm() async {
    setState(() => _isConfirming = true);
    try {
      final addr = await NominatimService()
          .reverseGeocode(_selectedLatLng.latitude, _selectedLatLng.longitude);
      if (!mounted) return;
      Navigator.of(context).pop(MapPickerResult(
        latitude: _selectedLatLng.latitude,
        longitude: _selectedLatLng.longitude,
        line1: addr.line1,
        city: addr.city,
        state: addr.state,
        pincode: addr.pincode,
      ));
    } catch (_) {
      if (!mounted) return;
      Navigator.of(context).pop(MapPickerResult(
        latitude: _selectedLatLng.latitude,
        longitude: _selectedLatLng.longitude,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 540),
        child: Column(
          children: [
            // ── Header ────────────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
              color: AppColors.primary,
              child: Row(
                children: [
                  const Icon(Icons.map_rounded, color: Colors.white, size: 18),
                  const SizedBox(width: 8),
                  const Text(
                    'Pick Location',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),

            // ── Map ───────────────────────────────────────────────────────────
            Expanded(
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: _selectedLatLng,
                      initialZoom: _currentZoom,
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.all,
                      ),
                      onTap: (_, point) {
                        _userHasInteracted = true;
                        _mapController.move(point, _currentZoom);
                      },
                      onPositionChanged: (camera, hasGesture) {
                        if (hasGesture) _userHasInteracted = true;
                        setState(() {
                          _selectedLatLng = camera.center;
                          _currentZoom = camera.zoom;
                        });
                      },
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.dodo.customer_app',
                      ),
                    ],
                  ),

                  // Crosshair
                  IgnorePointer(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(
                            Icons.location_pin,
                            size: 44,
                            color: AppColors.primary,
                          ),
                          SizedBox(height: 22),
                        ],
                      ),
                    ),
                  ),

                  // Search Bar
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            color: cs.surface,
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.12),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: TextFormField(
                            controller: _searchCtrl,
                            onChanged: _onSearchChanged,
                            decoration: InputDecoration(
                              hintText: 'Search location…',
                              hintStyle: TextStyle(
                                  fontSize: 13, color: cs.onSurfaceVariant),
                              prefixIcon: Icon(Icons.search_rounded,
                                  size: 20, color: cs.onSurfaceVariant),
                              suffixIcon: _searching
                                  ? const Padding(
                                      padding: EdgeInsets.all(12),
                                      child: SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      ),
                                    )
                                  : _searchCtrl.text.isNotEmpty
                                      ? IconButton(
                                          icon: Icon(Icons.clear_rounded,
                                              size: 18,
                                              color: cs.onSurfaceVariant),
                                          onPressed: () {
                                            _searchCtrl.clear();
                                            setState(() {
                                              _searchResults = [];
                                              _showResults = false;
                                            });
                                          },
                                        )
                                      : null,
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 12),
                              isDense: true,
                            ),
                          ),
                        ),
                        if (_showResults)
                          Container(
                            margin: const EdgeInsets.only(top: 4),
                            constraints: const BoxConstraints(maxHeight: 180),
                            decoration: BoxDecoration(
                              color: cs.surface,
                              borderRadius: BorderRadius.circular(10),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.12),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: _searchResults.isEmpty && !_searching
                                    ? [
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Text(
                                            'No results found.',
                                            style: TextStyle(
                                                fontSize: 13,
                                                color: cs.onSurfaceVariant),
                                          ),
                                        ),
                                      ]
                                    : _searchResults.map((r) {
                                        return InkWell(
                                          onTap: () =>
                                              _selectSearchResult(r),
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 14, vertical: 10),
                                            child: Row(
                                              children: [
                                                const Icon(
                                                    Icons.place_rounded,
                                                    size: 16,
                                                    color: AppColors.primary),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Text(
                                                    r.displayName,
                                                    style: TextStyle(
                                                        fontSize: 13,
                                                        color: cs.onSurface),
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      }).toList(),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // ── Bottom bar ────────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                color: cs.surface,
                border: Border(
                  top: BorderSide(color: cs.outline.withValues(alpha: 0.2)),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Drag or tap to position the pin on your address',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _isConfirming
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: FilledButton(
                          onPressed: _isConfirming ? null : _confirm,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(44),
                          ),
                          child: _isConfirming
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  'Confirm Location',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
