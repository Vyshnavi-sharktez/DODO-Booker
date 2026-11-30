-- Fix get_vcs_categories Part B and get_vcs_vendors to handle services at any
-- depth in vendor_catalog_nodes.  The previous migration required
-- vendor_service_requests.vendor_node_id to point directly at a root node
-- (parent_id IS NULL).  Vendors can place services at any depth (root, child,
-- grandchild …), so we now use a recursive CTE to walk up from any node to its
-- root ancestor.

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
  WITH RECURSIVE

  -- Walk from each node referenced by an approved service up to its root.
  vcn_to_root AS (
    SELECT vcn.id AS node_id, vcn.id AS cur_id, vcn.name AS cur_name, vcn.parent_id
    FROM vendor_catalog_nodes vcn
    WHERE EXISTS (
      SELECT 1 FROM vendor_service_requests vsr
      JOIN vendors v ON v.id = vsr.vendor_id
      WHERE vsr.vendor_node_id = vcn.id
        AND vsr.request_type = 'new_service'
        AND vsr.status        = 'completed'
        AND vsr.is_active     = true
        AND v.is_active       = true
    )
    UNION ALL
    SELECT r.node_id, vcn2.id, vcn2.name, vcn2.parent_id
    FROM vcn_to_root r
    JOIN vendor_catalog_nodes vcn2 ON vcn2.id = r.parent_id
  ),

  -- For each original node_id, the row where parent_id IS NULL is the root.
  node_root_map AS (
    SELECT DISTINCT node_id, cur_id AS root_id, cur_name AS root_name
    FROM vcn_to_root
    WHERE parent_id IS NULL
  ),

  -- Root names already covered by Part A (vendor_categories).
  excluded_names AS (
    SELECT lower(vc.name) AS n
    FROM vendor_categories vc
    JOIN vendor_service_requests vsr ON vsr.vendor_category_id = vc.id
    WHERE vsr.request_type = 'new_service'
      AND vsr.status       = 'completed'
      AND vsr.is_active    = true
  ),

  -- Part A: existing vendor_categories with at least one approved service.
  part_a AS (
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
  ),

  -- Part B: vendor_catalog_nodes root categories, grouping services at any depth.
  part_b AS (
    SELECT
      (array_agg(nrm.root_id   ORDER BY vcn_root.created_at))[1] AS id,
      (array_agg(nrm.root_name ORDER BY vcn_root.created_at))[1] AS name,
      NULL::TEXT AS slug,
      NULL::TEXT AS icon_key,
      NULL::TEXT AS image_url,
      999999     AS sort_order,
      COUNT(DISTINCT vsr.vendor_id) AS vendor_count
    FROM node_root_map nrm
    JOIN vendor_catalog_nodes vcn_root ON vcn_root.id = nrm.root_id
    JOIN vendor_service_requests vsr   ON vsr.vendor_node_id = nrm.node_id
    JOIN vendors v                     ON v.id = vsr.vendor_id
    WHERE vsr.request_type = 'new_service'
      AND vsr.status       = 'completed'
      AND vsr.is_active    = true
      AND v.is_active      = true
      AND lower(nrm.root_name) NOT IN (SELECT n FROM excluded_names)
    GROUP BY lower(nrm.root_name)
  )

  SELECT id, name, slug, icon_key, image_url, sort_order, vendor_count
  FROM (
    SELECT * FROM part_a
    UNION ALL
    SELECT * FROM part_b
  ) combined
  ORDER BY sort_order ASC, vendor_count DESC, name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_categories() TO anon, authenticated;

-- ── 2. get_vcs_vendors ────────────────────────────────────────────────────────
-- Finds all nodes (at any depth) under any root that shares a name with
-- p_category_id's root, then matches services against those nodes.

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
  WITH RECURSIVE

  -- Walk p_category_id up to its root to get the canonical root name.
  param_to_root AS (
    SELECT id, name, parent_id
    FROM vendor_catalog_nodes
    WHERE id = p_category_id
    UNION ALL
    SELECT vcn.id, vcn.name, vcn.parent_id
    FROM param_to_root ptr
    JOIN vendor_catalog_nodes vcn ON vcn.id = ptr.parent_id
  ),

  -- All root nodes whose name matches the target root name.
  matching_roots AS (
    SELECT vcn.id
    FROM vendor_catalog_nodes vcn
    WHERE vcn.parent_id IS NULL
      AND lower(vcn.name) = (
        SELECT lower(name) FROM param_to_root WHERE parent_id IS NULL LIMIT 1
      )
  ),

  -- Every node at any depth under any of those matching roots.
  all_matching_nodes AS (
    SELECT id FROM matching_roots
    UNION ALL
    SELECT vcn.id
    FROM vendor_catalog_nodes vcn
    JOIN all_matching_nodes amn ON vcn.parent_id = amn.id
  )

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
      OR vsr.vendor_category_id = p_category_id          -- old vendor_categories system
      OR vsr.vendor_node_id IN (SELECT id FROM all_matching_nodes) -- new tree system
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
