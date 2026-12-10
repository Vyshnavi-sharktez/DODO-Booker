import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/clickable.dart';
import '../../../../core/services/nominatim_service.dart';
import '../../../auth/presentation/providers/auth_controller.dart';
import '../../../serving_areas/presentation/providers/serving_areas_provider.dart';
import '../../../serving_areas/presentation/widgets/serving_areas_selector.dart';
import '../../domain/models/vendor_profile.dart';
import '../providers/profile_provider.dart';

class EditProfilePage extends ConsumerStatefulWidget {
  const EditProfilePage({super.key, required this.profile});
  final VendorProfile profile;

  @override
  ConsumerState<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends ConsumerState<EditProfilePage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _businessNameCtrl;
  late final TextEditingController _ownerNameCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _cityCtrl;

  double? _latitude;
  double? _longitude;
  String? _city;
  bool _isLocating = false;
  String? _locationError;

  // Map picker state
  bool _showMapPicker = false;
  LatLng _mapCenter = const LatLng(17.3850, 78.4867);
  double _mapZoom = 13.0;
  bool _isConfirmingMap = false;

  bool _areasInitialized = false;
  Set<String> _selectedAreaIds = {};
  bool _savingAreas = false;

  void _toggleArea(String id) {
    setState(() {
      if (_selectedAreaIds.contains(id)) {
        _selectedAreaIds.remove(id);
      } else {
        _selectedAreaIds.add(id);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _businessNameCtrl =
        TextEditingController(text: widget.profile.businessName);
    _ownerNameCtrl =
        TextEditingController(text: widget.profile.ownerName ?? '');
    _emailCtrl = TextEditingController(text: widget.profile.email ?? '');
    _addressCtrl = TextEditingController(text: widget.profile.address ?? '');
    _cityCtrl = TextEditingController(text: widget.profile.city ?? '');
    _latitude = widget.profile.latitude;
    _longitude = widget.profile.longitude;
    _city = widget.profile.city;
  }

  @override
  void dispose() {
    _businessNameCtrl.dispose();
    _ownerNameCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _cityCtrl.dispose();
    super.dispose();
  }

  Future<void> _useCurrentLocation() async {
    setState(() {
      _isLocating = true;
      _locationError = null;
    });
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        setState(() => _locationError =
            'Location services are disabled. Please enable GPS.');
        await Geolocator.openLocationSettings();
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied) {
        setState(() => _locationError = 'Location permission denied.');
        return;
      }
      if (perm == LocationPermission.deniedForever) {
        setState(
            () => _locationError = 'Location permission permanently denied.');
        await Geolocator.openAppSettings();
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 10));

      String? resolvedCity;
      try {
        final addr = await NominatimService()
            .reverseGeocode(pos.latitude, pos.longitude);
        resolvedCity = addr.city;
        final parts = <String>[
          if (addr.line1?.isNotEmpty ?? false) addr.line1!,
          if (addr.city?.isNotEmpty ?? false) addr.city!,
        ];
        if (parts.isNotEmpty) _addressCtrl.text = parts.join(', ');
      } catch (_) {
        // Geocoding failed — coordinates still captured
      }

      setState(() {
        _latitude = pos.latitude;
        _longitude = pos.longitude;
        _city = resolvedCity ?? _city;
        if (resolvedCity != null) _cityCtrl.text = resolvedCity;
        _locationError = null;
      });
    } on TimeoutException {
      setState(() => _locationError = 'Location request timed out. Try again.');
    } on LocationServiceDisabledException {
      setState(
          () => _locationError = 'Location services are disabled. Enable GPS.');
      await Geolocator.openLocationSettings();
    } catch (_) {
      setState(() => _locationError = 'Could not get location. Try again.');
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _openMapPicker() {
    setState(() {
      _showMapPicker = true;
      if (_latitude != null && _longitude != null) {
        _mapCenter = LatLng(_latitude!, _longitude!);
        _mapZoom = 15.0;
      } else {
        _mapCenter = const LatLng(17.3850, 78.4867);
        _mapZoom = 13.0;
      }
    });
  }

  Future<void> _confirmMapPicker() async {
    setState(() => _isConfirmingMap = true);
    try {
      final addr = await NominatimService()
          .reverseGeocode(_mapCenter.latitude, _mapCenter.longitude);
      if (!mounted) return;
      final parts = <String>[
        if (addr.line1?.isNotEmpty ?? false) addr.line1!,
        if (addr.city?.isNotEmpty ?? false) addr.city!,
      ];
      setState(() {
        _latitude = _mapCenter.latitude;
        _longitude = _mapCenter.longitude;
        _city = addr.city ?? _city;
        if (addr.city != null) _cityCtrl.text = addr.city!;
        _locationError = null;
        if (parts.isNotEmpty) _addressCtrl.text = parts.join(', ');
        _showMapPicker = false;
        _isConfirmingMap = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _latitude = _mapCenter.latitude;
        _longitude = _mapCenter.longitude;
        _locationError = null;
        _showMapPicker = false;
        _isConfirmingMap = false;
      });
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final user = ref.read(currentVendorUserProvider);
    if (user == null) return;

    setState(() => _savingAreas = true);
    try {
      await ref.read(servingAreasDatasourceProvider).syncAssignments(
            widget.profile.id,
            _selectedAreaIds.toList(),
          );
      if (mounted) {
        ref.invalidate(vendorAssignedAreaIdsProvider(widget.profile.id));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Serving areas failed to save: $e'),
          backgroundColor: AppColors.error,
        ),
      );
      setState(() => _savingAreas = false);
      return;
    }
    if (mounted) setState(() => _savingAreas = false);

    if (!mounted) return;
    ref.read(editProfileProvider.notifier).save(
      phone: user.phone,
      fields: {
        'business_name': _businessNameCtrl.text.trim(),
        'owner_name': _ownerNameCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'city': _cityCtrl.text.trim(),
        'updated_at': DateTime.now().toIso8601String(),
        'latitude': ?_latitude,
        'longitude': ?_longitude,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<void>>(editProfileProvider, (prev, next) {
      if (next is AsyncData && prev?.isLoading == true) {
        ref.invalidate(vendorProfileProvider);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Profile updated successfully'),
            backgroundColor: AppColors.success,
          ),
        );
        Navigator.of(context).pop();
      } else if (next is AsyncError) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Update failed: ${next.error}'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    });

    ref
        .watch(vendorAssignedAreaIdsProvider(widget.profile.id))
        .whenData((ids) {
      if (!_areasInitialized) {
        _areasInitialized = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _selectedAreaIds = ids.toSet());
        });
      }
    });

    final isSaving =
        ref.watch(editProfileProvider).isLoading || _savingAreas;

    return Stack(
      children: [
        AbsorbPointer(
          absorbing: isSaving || _showMapPicker,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildField(
                    controller: _businessNameCtrl,
                    label: 'Business Name',
                    icon: Icons.store_outlined,
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Business name is required'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  _buildField(
                    controller: _ownerNameCtrl,
                    label: 'Owner Name',
                    icon: Icons.person_outline_rounded,
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Owner name is required'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  _buildField(
                    controller: _emailCtrl,
                    label: 'Email',
                    icon: Icons.email_outlined,
                    keyboardType: TextInputType.emailAddress,
                    validator: _validateEmail,
                  ),
                  const SizedBox(height: 16),

                  // Location buttons row
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: (_isLocating || isSaving)
                                ? null
                                : _useCurrentLocation,
                            icon: _isLocating
                                ? const SizedBox.square(
                                    dimension: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation(
                                          AppColors.primary),
                                    ),
                                  )
                                : const Icon(Icons.my_location_rounded, size: 16),
                            label: Text(
                              _isLocating ? 'Locating…' : 'Use My Location',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 14),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: isSaving ? null : _openMapPicker,
                            icon: const Icon(Icons.map_outlined, size: 16),
                            label: const Text(
                              'Pick on Map',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5),
                            ),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 14),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_locationError != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _locationError!,
                      style: TextStyle(fontSize: 12, color: AppColors.error),
                    ),
                  ],
                  if (_latitude != null && _longitude != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.check_circle_outline_rounded,
                            size: 13, color: Color(0xFF2E7D32)),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            'Location pinned  '
                            '(${_latitude!.toStringAsFixed(5)}, '
                            '${_longitude!.toStringAsFixed(5)})',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF2E7D32),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Clickable(
                          onTap: () => setState(() {
                            _latitude = null;
                            _longitude = null;
                          }),
                          child: Icon(Icons.close_rounded,
                              size: 14, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  _buildField(
                    controller: _cityCtrl,
                    label: 'City',
                    icon: Icons.location_city_outlined,
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'City is required'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  _buildField(
                    controller: _addressCtrl,
                    label: 'Business Address',
                    icon: Icons.place_outlined,
                    maxLines: 3,
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Business address is required'
                        : null,
                  ),
                  const SizedBox(height: 20),

                  ServingAreasSelector(
                    selected: _selectedAreaIds,
                    onToggle: _toggleArea,
                  ),

                  const SizedBox(height: 32),
                  FilledButton.icon(
                    onPressed: isSaving ? null : _submit,
                    icon: isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(isSaving ? 'Saving…' : 'Save Changes'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),

        // Floating map picker overlay
        if (_showMapPicker)
          Positioned.fill(
            child: GestureDetector(
              onTap: () => setState(() => _showMapPicker = false),
              child: Container(
                color: Colors.black.withValues(alpha: 0.45),
                child: Center(
                  child: GestureDetector(
                    onTap: () {}, // absorb taps inside the card
                    child: Container(
                      margin: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 32),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.2),
                            blurRadius: 20,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _buildMapPickerCard(),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildMapPickerCard() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Header
        Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border(
                bottom: BorderSide(color: AppColors.border, width: 1)),
          ),
          child: Row(
            children: [
              const Icon(Icons.map_outlined, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              const Text(
                'Pick Location',
                style: TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 15),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () => setState(() => _showMapPicker = false),
                child: const Icon(Icons.close_rounded,
                    size: 20, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),

        // Map
        SizedBox(
          height: (MediaQuery.sizeOf(context).height * 0.42).clamp(200.0, 320.0),
          child: Stack(
            children: [
              FlutterMap(
                options: MapOptions(
                  initialCenter: _mapCenter,
                  initialZoom: _mapZoom,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.all,
                  ),
                  onPositionChanged: (camera, _) {
                    if (mounted) {
                      setState(() => _mapCenter = camera.center);
                    }
                  },
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.dodo.vendor_app',
                  ),
                ],
              ),
              // Crosshair pin
              const IgnorePointer(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.location_pin,
                          size: 40, color: AppColors.primary),
                      SizedBox(height: 20),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        // Bottom bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border:
                Border(top: BorderSide(color: AppColors.border, width: 1)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${_mapCenter.latitude.toStringAsFixed(5)},  '
                '${_mapCenter.longitude.toStringAsFixed(5)}',
                style: const TextStyle(
                    fontSize: 11, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 2),
              const Text(
                'Drag map to position the pin',
                style: TextStyle(
                    fontSize: 11, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: _isConfirmingMap ? null : _confirmMapPicker,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  backgroundColor: AppColors.primary,
                ),
                child: _isConfirmingMap
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text(
                        'Confirm Location',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType keyboardType = TextInputType.text,
    int maxLines = 1,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      maxLines: maxLines,
      validator: validator,
      keyboardType: maxLines > 1 ? TextInputType.multiline : keyboardType,
      textInputAction:
          maxLines > 1 ? TextInputAction.newline : TextInputAction.next,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        filled: true,
        fillColor: AppColors.background,
      ),
    );
  }

  String? _validateEmail(String? value) {
    if (value == null || value.trim().isEmpty) return 'Email is required';
    final emailRegex = RegExp(r'^[\w.+\-]+@[\w\-]+\.[a-zA-Z]{2,}$');
    if (!emailRegex.hasMatch(value.trim())) {
      return 'Enter a valid email address';
    }
    return null;
  }
}
