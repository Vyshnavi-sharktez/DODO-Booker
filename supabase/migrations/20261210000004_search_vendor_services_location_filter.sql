-- search_vendor_custom_services: add optional location filtering
-- When p_lat/p_lng are supplied, only return services whose vendor's serving
-- area overlaps the customer's selected location (same haversine logic as
-- get_vcs_vendors). Vendors with no area assignments are still returned.

DROP FUNCTION IF EXISTS search_vendor_custom_services(TEXT);

CREATE FUNCTION search_vendor_custom_services(
  p_query     TEXT,
  p_lat       FLOAT8  DEFAULT NULL,
  p_lng       FLOAT8  DEFAULT NULL,
  p_radius_km FLOAT8  DEFAULT 0.0
)
RETURNS TABLE (
  id            UUID,
  service_name  TEXT,
  description   TEXT,
  active_price  NUMERIC,
  image_url     TEXT,
  vendor_id     UUID,
  vendor_name   TEXT,
  rating        NUMERIC,
  review_count  INTEGER
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    vsr.id,
    vsr.service_name,
    vsr.description,
    vsr.active_price,
    vsr.image_url,
    vsr.vendor_id,
    v.business_name AS vendor_name,
    vsr.rating,
    vsr.review_count
  FROM vendor_service_requests vsr
  JOIN vendors v ON v.id = vsr.vendor_id
  WHERE vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND (
      vsr.service_name ILIKE '%' || p_query || '%'
      OR vsr.description ILIKE '%' || p_query || '%'
    )
    AND (
      -- No location supplied → no area filter
      p_lat IS NULL
      OR p_lng IS NULL
      -- Vendor has no assigned areas → visible everywhere
      OR NOT EXISTS (
        SELECT 1
        FROM vendor_serving_area_assignments
        WHERE vendor_id = vsr.vendor_id
      )
      -- Vendor has areas → at least one must overlap customer location
      OR EXISTS (
        SELECT 1
        FROM vendor_serving_area_assignments vsaa
        JOIN service_availability_areas saa ON saa.id = vsaa.serving_area_id
        WHERE vsaa.vendor_id = vsr.vendor_id
          AND saa.is_active  = true
          AND (
            2.0 * 6371.0 * asin(sqrt(
              power(sin(radians((saa.latitude  - p_lat) / 2.0)), 2) +
              cos(radians(p_lat)) * cos(radians(saa.latitude)) *
              power(sin(radians((saa.longitude - p_lng) / 2.0)), 2)
            ))
          ) <= saa.radius_km + p_radius_km
      )
    )
  ORDER BY vsr.service_name
  LIMIT 50;
$$;

GRANT EXECUTE ON FUNCTION search_vendor_custom_services(TEXT, FLOAT8, FLOAT8, FLOAT8) TO authenticated, anon;
