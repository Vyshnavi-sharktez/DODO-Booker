-- Make get_vcs_categories location-aware.
--
-- Previously vendor_count was a global figure regardless of where the customer
-- is located, so a category tile could show 3 vendors while only 1 would
-- appear after opening it.
--
-- Changes:
--   • Add p_lat / p_lng / p_radius_km parameters (all DEFAULT NULL / 0.0 so
--     the no-location call path is fully backward-compatible).
--   • Apply the same circle-overlap location filter from get_vcs_vendors inside
--     the vendor_services CTE so only location-eligible vendors are counted.
--   • All other logic (dual-path matching, subscription gate, sort order) is
--     unchanged from 20261209000002.
--
-- No tables, constraints, indexes or existing data are modified.
-- ─────────────────────────────────────────────────────────────────────────────

-- Drop the previous no-arg version (created in 20261209000002).
DROP FUNCTION IF EXISTS get_vcs_categories();

CREATE FUNCTION get_vcs_categories(
  p_lat       FLOAT8 DEFAULT NULL,
  p_lng       FLOAT8 DEFAULT NULL,
  p_radius_km FLOAT8 DEFAULT 0.0
)
RETURNS TABLE (
  id           UUID,
  name         TEXT,
  slug         TEXT,
  icon_key     TEXT,
  image_url    TEXT,
  sort_order   INTEGER,
  vendor_count BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH RECURSIVE
  -- Propagate each root node's global_category_id down to every descendant.
  node_children AS (
    SELECT vcn.id, vcn.global_category_id
    FROM   vendor_catalog_nodes vcn
    WHERE  vcn.global_category_id IS NOT NULL
      AND  vcn.parent_id IS NULL
    UNION ALL
    SELECT vcn2.id, nc.global_category_id
    FROM   vendor_catalog_nodes vcn2
    JOIN   node_children nc ON vcn2.parent_id = nc.id
  ),
  -- Vendors that pass the subscription gate.
  sub_ok AS (
    SELECT v.id AS vendor_id
    FROM   vendors v
    WHERE  v.is_active = true
      AND  (
        COALESCE((SELECT setting_value FROM settings
                  WHERE setting_key = 'subscription_enabled'), 'false') <> 'true'
        OR COALESCE((SELECT setting_value FROM settings
                     WHERE setting_key = 'subscription_require_active'), 'false') <> 'true'
        OR EXISTS (
             SELECT 1 FROM vendor_subscriptions vs
             WHERE  vs.vendor_id       = v.id
               AND  vs.catalog_node_id IS NULL
               AND  vs.status          = 'active'
               AND  vs.expiry_date     > now() - (
                 COALESCE(NULLIF(TRIM(COALESCE(
                   (SELECT setting_value FROM settings
                    WHERE setting_key = 'subscription_grace_period_days'), '0'
                 )), ''), '0')::INT || ' days'
               )::INTERVAL
           )
        OR EXISTS (
             SELECT 1 FROM vendor_service_requests asc2
             WHERE  asc2.vendor_id        = v.id
               AND  asc2.is_admin_created = TRUE
               AND  asc2.status           = 'completed'
               AND  asc2.is_active        = TRUE
           )
      )
  ),
  -- (global_category_id, vendor_id) pairs for vendors that are:
  --   • active + completed service
  --   • subscription-eligible
  --   • location-eligible (same circle-overlap logic as get_vcs_vendors)
  vendor_services AS (
    -- Path A: flat vendor_category_id path
    SELECT vc.global_category_id, vsr.vendor_id
    FROM   vendor_categories           vc
    JOIN   vendor_service_requests     vsr ON vsr.vendor_category_id = vc.id
    JOIN   sub_ok                       so  ON so.vendor_id = vsr.vendor_id
    JOIN   vendors                      v   ON v.id = vsr.vendor_id
    WHERE  vsr.request_type = 'new_service'
      AND  vsr.status       = 'completed'
      AND  vsr.is_active    = true
      AND  v.is_active      = true
      AND  (
        p_lat IS NULL OR p_lng IS NULL
        OR NOT EXISTS (
             SELECT 1 FROM vendor_serving_area_assignments
             WHERE  vendor_id = vsr.vendor_id
           )
        OR EXISTS (
             SELECT 1
             FROM   vendor_serving_area_assignments vsaa
             JOIN   service_availability_areas      saa
                    ON saa.id = vsaa.serving_area_id
             WHERE  vsaa.vendor_id = vsr.vendor_id
               AND  saa.is_active  = true
               AND  (
                 2.0 * 6371.0 * asin(sqrt(
                   power(sin(radians((saa.latitude  - p_lat) / 2.0)), 2) +
                   cos(radians(p_lat)) * cos(radians(saa.latitude)) *
                   power(sin(radians((saa.longitude - p_lng) / 2.0)), 2)
                 ))
               ) <= saa.radius_km + p_radius_km
           )
      )

    UNION

    -- Path B: tree vendor_node_id path
    SELECT nc.global_category_id, vsr.vendor_id
    FROM   node_children               nc
    JOIN   vendor_service_requests     vsr ON vsr.vendor_node_id = nc.id
    JOIN   sub_ok                       so  ON so.vendor_id = vsr.vendor_id
    JOIN   vendors                      v   ON v.id = vsr.vendor_id
    WHERE  vsr.request_type = 'new_service'
      AND  vsr.status       = 'completed'
      AND  vsr.is_active    = true
      AND  v.is_active      = true
      AND  (
        p_lat IS NULL OR p_lng IS NULL
        OR NOT EXISTS (
             SELECT 1 FROM vendor_serving_area_assignments
             WHERE  vendor_id = vsr.vendor_id
           )
        OR EXISTS (
             SELECT 1
             FROM   vendor_serving_area_assignments vsaa
             JOIN   service_availability_areas      saa
                    ON saa.id = vsaa.serving_area_id
             WHERE  vsaa.vendor_id = vsr.vendor_id
               AND  saa.is_active  = true
               AND  (
                 2.0 * 6371.0 * asin(sqrt(
                   power(sin(radians((saa.latitude  - p_lat) / 2.0)), 2) +
                   cos(radians(p_lat)) * cos(radians(saa.latitude)) *
                   power(sin(radians((saa.longitude - p_lng) / 2.0)), 2)
                 ))
               ) <= saa.radius_km + p_radius_km
           )
      )
  )
  SELECT
    gc.id,
    gc.name,
    NULL::TEXT   AS slug,
    NULL::TEXT   AS icon_key,
    gc.icon_url  AS image_url,
    gc.sort_order,
    COUNT(DISTINCT vs.vendor_id) AS vendor_count
  FROM   vcs_global_categories gc
  JOIN   vendor_services        vs ON vs.global_category_id = gc.id
  GROUP  BY gc.id, gc.name, gc.icon_url, gc.sort_order
  HAVING COUNT(DISTINCT vs.vendor_id) > 0
  ORDER  BY gc.sort_order ASC,
            COUNT(DISTINCT vs.vendor_id) DESC,
            gc.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_categories(FLOAT8, FLOAT8, FLOAT8) TO anon, authenticated;
