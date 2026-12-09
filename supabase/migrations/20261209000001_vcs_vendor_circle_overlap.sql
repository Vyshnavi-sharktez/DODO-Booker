-- Replace get_vcs_vendors with circle-to-circle overlap filtering.
--
-- Previous logic (point-in-circle):
--   distance(customer_point, vendor_area_center) <= vendor_area_radius
--
-- New logic (circle-to-circle overlap):
--   distance(selected_area_center, vendor_area_center) <= p_radius_km + vendor_area_radius
--
-- p_radius_km is the radius of the customer's selected service area.
--   Named area pick  → passes the area's radius_km from service_availability_areas.
--   GPS / map pin    → passes 0.0, which degenerates to point-in-circle (unchanged behaviour).
--   No location      → p_lat / p_lng are NULL, no filtering applied (unchanged behaviour).
--
-- Vendors with no area assignments still serve everywhere (NOT EXISTS branch unchanged).
-- Duplicate vendors when multiple assigned areas overlap are deduped by the outer GROUP BY.
-- DEFAULT 0.0 on p_radius_km keeps the old three-argument call signature backward-compatible.

DROP FUNCTION IF EXISTS get_vcs_vendors(UUID, FLOAT8, FLOAT8);

CREATE FUNCTION get_vcs_vendors(
  p_category_id UUID    DEFAULT NULL,
  p_lat         FLOAT8  DEFAULT NULL,
  p_lng         FLOAT8  DEFAULT NULL,
  p_radius_km   FLOAT8  DEFAULT 0.0
)
RETURNS TABLE (
  id                UUID,
  business_name     TEXT,
  rating            NUMERIC,
  profile_image_url TEXT,
  is_online         BOOLEAN,
  service_count     BIGINT,
  city              TEXT,
  total_reviews     BIGINT,
  min_service_price NUMERIC
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    v.id,
    v.business_name,
    v.rating::NUMERIC                  AS rating,
    v.profile_image_url,
    v.is_online,
    COUNT(DISTINCT vsr.id)             AS service_count,
    v.city,
    (
      SELECT COALESCE(SUM(r.review_count), 0)
      FROM   vendor_service_requests r
      WHERE  r.vendor_id     = v.id
        AND  r.request_type  = 'new_service'
        AND  r.status        = 'completed'
        AND  r.is_active     = true
    )::BIGINT                          AS total_reviews,
    (
      SELECT MIN(vsr2.price)
      FROM   vendor_service_requests vsr2
      WHERE  vsr2.vendor_id    = v.id
        AND  vsr2.request_type = 'new_service'
        AND  vsr2.status       = 'completed'
        AND  vsr2.is_active    = true
    )::NUMERIC                         AS min_service_price
  FROM vendors v
  JOIN vendor_service_requests vsr ON vsr.vendor_id = v.id
  WHERE (p_category_id IS NULL OR vsr.vendor_category_id = p_category_id)
    AND vsr.request_type        = 'new_service'
    AND vsr.status              = 'completed'
    AND vsr.is_active           = true
    AND v.is_active             = true
    AND (
      -- No location filter requested → show everyone.
      p_lat IS NULL
      OR p_lng IS NULL
      -- Vendor has no area assignments → serves everywhere.
      OR NOT EXISTS (
           SELECT 1
           FROM   vendor_serving_area_assignments
           WHERE  vendor_id = v.id
         )
      -- Vendor has assignments → at least one assigned area circle must overlap
      -- the customer's selected area circle.
      -- Overlap condition: distance(centers) <= vendor_area_radius + p_radius_km
      OR EXISTS (
           SELECT 1
           FROM   vendor_serving_area_assignments vsaa
           JOIN   service_availability_areas saa ON saa.id = vsaa.serving_area_id
           WHERE  vsaa.vendor_id  = v.id
             AND  saa.is_active   = true
             AND  (
               2.0 * 6371.0 * asin(sqrt(
                 power(sin(radians((saa.latitude  - p_lat) / 2.0)), 2) +
                 cos(radians(p_lat)) * cos(radians(saa.latitude)) *
                 power(sin(radians((saa.longitude - p_lng) / 2.0)), 2)
               ))
             ) <= saa.radius_km + p_radius_km
         )
    )
  GROUP BY v.id, v.business_name, v.rating, v.profile_image_url, v.is_online, v.city
  ORDER BY v.is_online DESC, v.rating DESC NULLS LAST, v.business_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_vendors(UUID, FLOAT8, FLOAT8, FLOAT8) TO anon, authenticated;
