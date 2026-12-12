-- Fix search_vendor_custom_services:
--   1. Restore v.is_online = TRUE filter dropped in 20261210000004.
--   2. Extend match to vendor category name and global category name so that
--      searching "interior" finds services that live in an "Interior" category
--      even when the individual service name does not contain the word.

CREATE OR REPLACE FUNCTION search_vendor_custom_services(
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
  JOIN vendors              v   ON v.id  = vsr.vendor_id
  LEFT JOIN vendor_categories    vc  ON vc.id  = vsr.vendor_category_id
  LEFT JOIN vcs_global_categories vgc ON vgc.id = vc.global_category_id
  WHERE vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND v.is_online      = true
    AND (
      vsr.service_name   ILIKE '%' || p_query || '%'
      OR vsr.description ILIKE '%' || p_query || '%'
      OR vc.name         ILIKE '%' || p_query || '%'
      OR vgc.name        ILIKE '%' || p_query || '%'
    )
    AND (
      p_lat IS NULL
      OR p_lng IS NULL
      OR NOT EXISTS (
        SELECT 1
        FROM vendor_serving_area_assignments
        WHERE vendor_id = vsr.vendor_id
      )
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
