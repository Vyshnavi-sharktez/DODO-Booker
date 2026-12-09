class PickedLocation {
  final double lat;
  final double lng;
  final String label;
  // 0.0 for GPS/map-pin (point); area.radiusKm for named service-area picks.
  final double radiusKm;
  const PickedLocation({
    required this.lat,
    required this.lng,
    required this.label,
    this.radiusKm = 0.0,
  });
}
