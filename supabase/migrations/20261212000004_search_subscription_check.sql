-- Restore subscription enforcement in search_vendor_custom_services.
-- The check was present in 20261209000008 but was dropped when the function
-- was rewritten in 20261212000003. Behaviour matches get_vcs_categories /
-- get_vcs_vendors: vendor passes when ANY of the following is true:
--   • subscription module is off (subscription_enabled ≠ 'true')
--   • require_active is off (subscription_require_active ≠ 'true')
--   • vendor has an active global subscription within grace period
--   • vendor has at least one admin-created service (exempt class)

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
  JOIN vendors                  v   ON v.id  = vsr.vendor_id
  LEFT JOIN vendor_categories    vc  ON vc.id  = vsr.vendor_category_id
  LEFT JOIN vcs_global_categories vgc ON vgc.id = vc.global_category_id
  WHERE vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND v.is_online      = true
    -- subscription gate (mirrors get_vcs_categories / get_vcs_vendors)
    AND (
      COALESCE((SELECT setting_value FROM settings
                WHERE setting_key = 'subscription_enabled'), 'false') <> 'true'
      OR COALESCE((SELECT setting_value FROM settings
                   WHERE setting_key = 'subscription_require_active'), 'false') <> 'true'
      OR EXISTS (
        SELECT 1 FROM vendor_subscriptions vs
        WHERE vs.vendor_id       = v.id
          AND vs.catalog_node_id IS NULL
          AND vs.status          = 'active'
          AND vs.expiry_date     > NOW() - (
            COALESCE(NULLIF(TRIM(COALESCE(
              (SELECT setting_value FROM settings
               WHERE setting_key = 'subscription_grace_period_days'), '0'
            )), ''), '0')::INT || ' days'
          )::INTERVAL
      )
      OR EXISTS (
        SELECT 1 FROM vendor_service_requests asc2
        WHERE asc2.vendor_id        = v.id
          AND asc2.is_admin_created = TRUE
          AND asc2.status           = 'completed'
          AND asc2.is_active        = TRUE
      )
    )
    -- text match
    AND (
      vsr.service_name   ILIKE '%' || p_query || '%'
      OR vsr.description ILIKE '%' || p_query || '%'
      OR vc.name         ILIKE '%' || p_query || '%'
      OR vgc.name        ILIKE '%' || p_query || '%'
    )
    -- location filter
    AND (
      p_lat IS NULL
      OR p_lng IS NULL
      OR NOT EXISTS (
        SELECT 1 FROM vendor_serving_area_assignments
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
