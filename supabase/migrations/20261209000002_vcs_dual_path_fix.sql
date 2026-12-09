-- Fix VCS vendor visibility: restore dual-path category matching.
--
-- Root cause (migration 20261203000006):
--   get_vcs_categories was rewritten to return vendor_categories.id instead of
--   vcs_global_categories.id, and get_vcs_vendors was rewritten to use an INNER
--   JOIN on vendor_category_id only. This silently excluded every vendor that
--   registered their services via the vendor_node_id (tree) path — their VSRs
--   have vendor_category_id = NULL, so the INNER JOIN dropped them entirely.
--
-- This migration:
--   1. Restores get_vcs_categories to return vcs_global_categories.id (stable
--      UUID, independent of any individual vendor's data) and to count vendors
--      across both category paths.
--   2. Restores dual-path category matching in get_vcs_vendors:
--        Path A — VSR.vendor_category_id → vendor_categories.global_category_id
--        Path B — VSR.vendor_node_id → descendant of a vendor_catalog_nodes root
--                 node whose global_category_id matches p_category_id
--   3. Preserves the circle-overlap location filter from 20261209000001:
--        distance(customer_area_center, vendor_area_center)
--          <= vendor_area_radius + p_radius_km
--   4. Preserves the NOT EXISTS fallback: vendors with no area assignments
--      serve every location (unchanged from 20261208000002).
--   5. Restores the subscription visibility gate from 20261203000004 so that
--      vendors without an active subscription (when enforcement is on) are
--      hidden from both the category tiles and the vendor list.
--   6. Preserves the 4-parameter signature (p_category_id, p_lat, p_lng,
--      p_radius_km) and the 9-column return type from 20261209000001.
--
-- No tables, constraints, indexes or existing data are modified.
-- ─────────────────────────────────────────────────────────────────────────────

-- ── 1. get_vcs_categories ─────────────────────────────────────────────────────
-- Returns vcs_global_categories.id as the tile ID.
-- Vendor count covers both category paths so vendors using either system are
-- visible and counted independently.

DROP FUNCTION IF EXISTS get_vcs_categories();

CREATE FUNCTION get_vcs_categories()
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
  -- Reusable subscription eligibility fragment.
  -- A vendor passes when enforcement is off, subscription is in grace window,
  -- or the vendor has at least one admin-created active service.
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
  -- Union of (global_category_id, vendor_id) across both paths,
  -- restricted to active + completed services by eligible vendors.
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

GRANT EXECUTE ON FUNCTION get_vcs_categories() TO anon, authenticated;


-- ── 2. get_vcs_vendors ────────────────────────────────────────────────────────
-- p_category_id is a vcs_global_categories.id (returned by get_vcs_categories).
--
-- Category matching (dual path):
--   Path A — vsr.vendor_category_id IN
--             (SELECT id FROM vendor_categories WHERE global_category_id = p_category_id)
--   Path B — vsr.vendor_node_id IN (recursive descendants of root nodes
--             with global_category_id = p_category_id)
--
-- Location filter (circle-overlap, p_radius_km = 0.0 for GPS/map-pin):
--   - No lat/lng → no filter
--   - Vendor has no assignments → serves everywhere (NOT EXISTS branch)
--   - Vendor has assignments → distance(centers) <= vendor_radius + p_radius_km
--
-- Subscription gate: same enforcement logic as get_vcs_categories.

-- Drop both arities defensively; only the 4-arg exists after 20261209000001.
DROP FUNCTION IF EXISTS get_vcs_vendors(UUID, FLOAT8, FLOAT8);
DROP FUNCTION IF EXISTS get_vcs_vendors(UUID, FLOAT8, FLOAT8, FLOAT8);

CREATE FUNCTION get_vcs_vendors(
  p_category_id UUID   DEFAULT NULL,
  p_lat         FLOAT8 DEFAULT NULL,
  p_lng         FLOAT8 DEFAULT NULL,
  p_radius_km   FLOAT8 DEFAULT 0.0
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
  WITH RECURSIVE
  -- Walk from root nodes that belong to p_category_id down to all descendants.
  -- Non-root nodes have no global_category_id of their own; we use the root's.
  matching_nodes AS (
    SELECT vcn.id
    FROM   vendor_catalog_nodes vcn
    WHERE  p_category_id IS NOT NULL
      AND  vcn.global_category_id = p_category_id
    UNION ALL
    SELECT vcn2.id
    FROM   vendor_catalog_nodes vcn2
    JOIN   matching_nodes       mn  ON vcn2.parent_id = mn.id
  )
  SELECT
    v.id,
    v.business_name,
    v.rating::NUMERIC                  AS rating,
    v.profile_image_url,
    v.is_online,
    COUNT(DISTINCT vsr.id)             AS service_count,
    v.city,
    -- Total reviews: sum across all this vendor's active services
    (
      SELECT COALESCE(SUM(r.review_count), 0)
      FROM   vendor_service_requests r
      WHERE  r.vendor_id    = v.id
        AND  r.request_type = 'new_service'
        AND  r.status       = 'completed'
        AND  r.is_active    = true
    )::BIGINT                          AS total_reviews,
    -- Minimum list price across all this vendor's active services
    (
      SELECT MIN(vsr2.price)
      FROM   vendor_service_requests vsr2
      WHERE  vsr2.vendor_id    = v.id
        AND  vsr2.request_type = 'new_service'
        AND  vsr2.status       = 'completed'
        AND  vsr2.is_active    = true
    )::NUMERIC                         AS min_service_price
  FROM   vendors                      v
  JOIN   vendor_service_requests      vsr ON vsr.vendor_id = v.id
  WHERE  vsr.request_type = 'new_service'
    AND  vsr.status       = 'completed'
    AND  vsr.is_active    = true
    AND  v.is_active      = true

    -- ── Category filter (dual path) ──────────────────────────────────────────
    -- Either path may match; neither path's absence hides a vendor.
    AND (
      p_category_id IS NULL

      -- Path A: flat vendor_category_id → vendor_categories.global_category_id
      OR vsr.vendor_category_id IN (
           SELECT id
           FROM   vendor_categories
           WHERE  global_category_id = p_category_id
         )

      -- Path B: tree vendor_node_id → descendant of a matching root node
      OR vsr.vendor_node_id IN (SELECT id FROM matching_nodes)
    )

    -- ── Subscription visibility gate ─────────────────────────────────────────
    AND (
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

    -- ── Location filter (circle-overlap) ─────────────────────────────────────
    AND (
      -- No location provided → show every vendor.
      p_lat IS NULL
      OR p_lng IS NULL

      -- Vendor has no area assignments → serves every location.
      OR NOT EXISTS (
           SELECT 1
           FROM   vendor_serving_area_assignments
           WHERE  vendor_id = v.id
         )

      -- Vendor has assignments → at least one must circle-overlap the
      -- customer's selected area.
      -- Overlap: distance(centers) <= vendor_area_radius + p_radius_km
      -- When p_radius_km = 0.0 (GPS / map-pin) this degenerates to point-in-circle.
      OR EXISTS (
           SELECT 1
           FROM   vendor_serving_area_assignments vsaa
           JOIN   service_availability_areas      saa
                  ON saa.id = vsaa.serving_area_id
           WHERE  vsaa.vendor_id = v.id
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

  GROUP  BY v.id, v.business_name, v.rating, v.profile_image_url,
            v.is_online, v.city
  ORDER  BY v.is_online DESC, v.rating DESC NULLS LAST, v.business_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_vendors(UUID, FLOAT8, FLOAT8, FLOAT8) TO anon, authenticated;
