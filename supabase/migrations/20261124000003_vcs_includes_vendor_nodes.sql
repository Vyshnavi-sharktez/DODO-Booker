-- ── VCS: Include Vendor-Owned Root Categories ────────────────────────────────
--
-- Current get_vcs_categories queries vendor_categories (flat, via
-- vendor_category_id). The newer vendor_catalog_nodes tree (20261124000001)
-- uses vendor_node_id — those root nodes never appeared in the customer
-- Vendor Services section.
--
-- Changes:
--   1. get_vcs_categories  — UNION vendor root nodes (vendor_catalog_nodes,
--                            parent_id IS NULL) grouped by name; excludes names
--                            already covered by an active vendor_category row
--   2. get_vcs_vendors     — also matches vendor_node_id (direct + cross-vendor
--                            root-node name) so the vendor list page works for
--                            vendor-catalog-node category tiles
-- ─────────────────────────────────────────────────────────────────────────────

-- ── 1. get_vcs_categories ─────────────────────────────────────────────────────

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
  SELECT id, name, slug, icon_key, image_url, sort_order, vendor_count
  FROM (
    -- Part A: vendor_categories with at least one approved service (existing)
    SELECT
      vc.id,
      vc.name,
      NULL::TEXT   AS slug,
      NULL::TEXT   AS icon_key,
      vc.icon_url  AS image_url,
      0            AS sort_order,
      COUNT(DISTINCT vsr.vendor_id) AS vendor_count
    FROM vendor_categories vc
    JOIN vendor_service_requests vsr ON vsr.vendor_category_id = vc.id
    JOIN vendors v                   ON v.id = vsr.vendor_id
    WHERE vsr.request_type = 'new_service'
      AND vsr.status       = 'completed'
      AND vsr.is_active    = true
      AND v.is_active      = true
    GROUP BY vc.id, vc.name, vc.icon_url

    UNION ALL

    -- Part B: vendor_catalog_nodes root categories grouped by name.
    --   MIN(vcn.id) is the representative ID passed to get_vcs_vendors.
    --   Names already covered by an active vendor_category row are excluded
    --   to avoid duplicate tiles on the customer home page.
    SELECT
      (array_agg(vcn.id   ORDER BY vcn.created_at))[1] AS id,
      (array_agg(vcn.name ORDER BY vcn.created_at))[1] AS name,
      NULL::TEXT                                        AS slug,
      NULL::TEXT                                        AS icon_key,
      NULL::TEXT                                        AS image_url,
      999999                                            AS sort_order,
      COUNT(DISTINCT vsr.vendor_id)                     AS vendor_count
    FROM vendor_catalog_nodes vcn
    JOIN vendor_service_requests vsr ON vsr.vendor_node_id = vcn.id
    JOIN vendors v                   ON v.id = vsr.vendor_id
    WHERE vcn.parent_id      IS NULL
      AND vsr.request_type   = 'new_service'
      AND vsr.status         = 'completed'
      AND vsr.is_active      = true
      AND v.is_active        = true
      AND lower(vcn.name) NOT IN (
        SELECT lower(vc2.name)
        FROM vendor_categories vc2
        JOIN vendor_service_requests vsr2 ON vsr2.vendor_category_id = vc2.id
        WHERE vsr2.request_type = 'new_service'
          AND vsr2.status       = 'completed'
          AND vsr2.is_active    = true
      )
    GROUP BY lower(vcn.name)
  ) combined
  ORDER BY sort_order ASC, vendor_count DESC, name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_categories() TO anon, authenticated;

-- ── 2. get_vcs_vendors ────────────────────────────────────────────────────────
-- Extends matching to cover vendor_node_id: direct match + cross-vendor match
-- via root-node name (all vendors with a root node sharing the same name as
-- the representative ID returned by Part B of get_vcs_categories).

DROP FUNCTION IF EXISTS get_vcs_vendors(UUID, FLOAT8, FLOAT8);

CREATE FUNCTION get_vcs_vendors(
  p_category_id UUID,
  p_lat         FLOAT8 DEFAULT NULL,
  p_lng         FLOAT8 DEFAULT NULL
)
RETURNS TABLE (
  id                UUID,
  business_name     TEXT,
  rating            NUMERIC,
  profile_image_url TEXT,
  is_online         BOOLEAN,
  service_count     BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    v.id,
    v.business_name,
    v.rating::NUMERIC         AS rating,
    v.profile_image_url,
    v.is_online,
    COUNT(DISTINCT vsr.id)    AS service_count
  FROM vendors v
  JOIN vendor_service_requests vsr ON vsr.vendor_id = v.id
  WHERE vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND (
      p_category_id IS NULL
      -- vendor_categories match (original)
      OR vsr.vendor_category_id = p_category_id
      -- direct vendor_catalog_node match
      OR vsr.vendor_node_id     = p_category_id
      -- cross-vendor: all root nodes sharing the same name as p_category_id
      OR vsr.vendor_node_id IN (
        SELECT vcn2.id
        FROM vendor_catalog_nodes vcn2
        WHERE vcn2.parent_id IS NULL
          AND lower(vcn2.name) = (
            SELECT lower(vcn3.name)
            FROM vendor_catalog_nodes vcn3
            WHERE vcn3.id = p_category_id
            LIMIT 1
          )
      )
    )
    AND (
      p_lat IS NULL
      OR p_lng IS NULL
      OR EXISTS (
        SELECT 1
        FROM vendor_serving_area_assignments vsaa
        JOIN vendor_serving_areas vsa ON vsa.id = vsaa.serving_area_id
        WHERE vsaa.vendor_id = v.id
          AND vsa.is_active  = true
          AND (
            2.0 * 6371.0 * asin(sqrt(
              power(sin(radians((vsa.latitude  - p_lat) / 2.0)), 2) +
              cos(radians(p_lat)) * cos(radians(vsa.latitude)) *
              power(sin(radians((vsa.longitude - p_lng) / 2.0)), 2)
            ))
          ) <= vsa.radius_km
      )
    )
  GROUP BY v.id, v.business_name, v.rating, v.profile_image_url, v.is_online
  ORDER BY v.rating DESC NULLS LAST, v.business_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_vendors(UUID, FLOAT8, FLOAT8) TO anon, authenticated;
