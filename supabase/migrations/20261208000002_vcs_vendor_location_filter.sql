-- Fix get_vcs_vendors: vendors with no serving area assignments are considered
-- to serve all locations. Only vendors that have at least one active assignment
-- are filtered by the customer's lat/lng.
-- Previously a vendor with no assignments was excluded when lat/lng were passed
-- (EXISTS returned false), which incorrectly hid them from location-filtered lists.

DROP FUNCTION IF EXISTS get_vcs_vendors(UUID, FLOAT8, FLOAT8);

CREATE FUNCTION get_vcs_vendors(
  p_category_id UUID    DEFAULT NULL,
  p_lat         FLOAT8  DEFAULT NULL,
  p_lng         FLOAT8  DEFAULT NULL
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
      -- Vendor has assignments → customer must be inside at least one active area.
      -- serving_area_id FK points to service_availability_areas (since migration 20261030000007).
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
             ) <= saa.radius_km
         )
    )
  GROUP BY v.id, v.business_name, v.rating, v.profile_image_url, v.is_online, v.city
  ORDER BY v.is_online DESC, v.rating DESC NULLS LAST, v.business_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_vendors(UUID, FLOAT8, FLOAT8) TO anon, authenticated;
