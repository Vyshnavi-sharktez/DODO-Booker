-- Fix: vendor_catalog_nodes anchored to a DODO catalog parent (catalog_parent_id IS NOT NULL)
-- were appearing as separate top-level category tiles instead of being grouped under
-- their DODO root category.
--
-- Root cause in get_vcs_categories:
--   The recursive CTE walked only vendor_catalog_nodes.parent_id. A node like
--   "testsubclean" has parent_id = NULL (no vendor parent) but catalog_parent_id
--   pointing to DODO "Cleaning Services". The CTE treated it as a root and emitted
--   a tile named "testsubclean".
--
-- Root cause in get_vcs_vendors:
--   When called with a DODO catalog_nodes UUID (the new tile ID from Part C), the
--   RPC only queried vendor_catalog_nodes and returned zero vendors.
--
-- Fix:
--   get_vcs_categories:
--     - node_root_map now captures catalog_parent_id of the vendor root node.
--     - Part B excludes vendor roots that have catalog_parent_id set.
--     - Part C (new): for DODO-linked vendor roots, walks up catalog_node_relationships
--       to find the DODO root and emits a tile with that DODO root's id/name.
--   get_vcs_vendors:
--     - New dodo_subtree CTE walks DOWN catalog_node_relationships from p_category_id.
--     - Vendor nodes whose root has catalog_parent_id inside that subtree are matched.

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

  -- Walk from each vendor node referenced by an active service up to its vendor root.
  vcn_to_root AS (
    SELECT vcn.id AS node_id, vcn.id AS cur_id, vcn.name AS cur_name, vcn.parent_id
    FROM vendor_catalog_nodes vcn
    WHERE EXISTS (
      SELECT 1 FROM vendor_service_requests vsr
      JOIN vendors v ON v.id = vsr.vendor_id
      WHERE vsr.vendor_node_id = vcn.id
        AND vsr.request_type   = 'new_service'
        AND vsr.status         = 'completed'
        AND vsr.is_active      = true
        AND v.is_active        = true
    )
    UNION ALL
    SELECT r.node_id, vcn2.id, vcn2.name, vcn2.parent_id
    FROM vcn_to_root r
    JOIN vendor_catalog_nodes vcn2 ON vcn2.id = r.parent_id
  ),

  -- Vendor root node for each service node, plus its catalog_parent_id.
  node_root_map AS (
    SELECT DISTINCT
      r.node_id,
      r.cur_id                  AS root_vcn_id,
      r.cur_name                AS root_vcn_name,
      vcn_r.catalog_parent_id  AS root_catalog_parent_id
    FROM vcn_to_root r
    JOIN vendor_catalog_nodes vcn_r ON vcn_r.id = r.cur_id
    WHERE r.parent_id IS NULL
  ),

  -- For DODO-linked vendor roots, walk up catalog_node_relationships to find DODO root.
  dodo_root_walk AS (
    SELECT
      nrm.root_vcn_id AS orig_vcn_root_id,
      cn.id           AS cur_dodo_id,
      cn.name         AS cur_dodo_name,
      (SELECT cnr.parent_id
       FROM   catalog_node_relationships cnr
       WHERE  cnr.child_id = cn.id
       ORDER  BY cnr.sort_order ASC, cnr.created_at ASC LIMIT 1) AS dodo_parent_id
    FROM node_root_map nrm
    JOIN catalog_nodes cn ON cn.id = nrm.root_catalog_parent_id
    WHERE nrm.root_catalog_parent_id IS NOT NULL

    UNION ALL

    SELECT
      drw.orig_vcn_root_id,
      cn.id,
      cn.name,
      (SELECT cnr.parent_id
       FROM   catalog_node_relationships cnr
       WHERE  cnr.child_id = cn.id
       ORDER  BY cnr.sort_order ASC, cnr.created_at ASC LIMIT 1)
    FROM dodo_root_walk drw
    JOIN catalog_nodes cn ON cn.id = drw.dodo_parent_id
    WHERE drw.dodo_parent_id IS NOT NULL
  ),

  -- The resolved DODO root for each DODO-linked vendor root node.
  dodo_root_resolved AS (
    SELECT DISTINCT
      orig_vcn_root_id,
      cur_dodo_id    AS dodo_root_id,
      cur_dodo_name  AS dodo_root_name
    FROM dodo_root_walk
    WHERE dodo_parent_id IS NULL
  ),

  -- Names already covered by vendor_categories (Part A) — excluded from B and C.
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

  -- Part B: pure vendor root nodes (catalog_parent_id IS NULL), services at any depth.
  part_b AS (
    SELECT
      (array_agg(nrm.root_vcn_id   ORDER BY vcn_root.created_at))[1] AS id,
      (array_agg(nrm.root_vcn_name ORDER BY vcn_root.created_at))[1] AS name,
      NULL::TEXT AS slug,
      NULL::TEXT AS icon_key,
      NULL::TEXT AS image_url,
      999999     AS sort_order,
      COUNT(DISTINCT vsr.vendor_id) AS vendor_count
    FROM node_root_map nrm
    JOIN vendor_catalog_nodes vcn_root ON vcn_root.id = nrm.root_vcn_id
    JOIN vendor_service_requests vsr   ON vsr.vendor_node_id = nrm.node_id
    JOIN vendors v                     ON v.id = vsr.vendor_id
    WHERE vsr.request_type             = 'new_service'
      AND vsr.status                   = 'completed'
      AND vsr.is_active                = true
      AND v.is_active                  = true
      AND nrm.root_catalog_parent_id IS NULL         -- exclude DODO-linked roots
      AND lower(nrm.root_vcn_name) NOT IN (SELECT n FROM excluded_names)
    GROUP BY lower(nrm.root_vcn_name)
  ),

  -- Part C: DODO-linked vendor roots resolved to their DODO root category.
  -- The tile id is the DODO root catalog_nodes UUID so get_vcs_vendors can match it.
  part_c AS (
    SELECT
      drr.dodo_root_id   AS id,
      drr.dodo_root_name AS name,
      NULL::TEXT         AS slug,
      NULL::TEXT         AS icon_key,
      NULL::TEXT         AS image_url,
      0                  AS sort_order,
      COUNT(DISTINCT vsr.vendor_id) AS vendor_count
    FROM dodo_root_resolved drr
    JOIN node_root_map nrm         ON nrm.root_vcn_id    = drr.orig_vcn_root_id
    JOIN vendor_service_requests vsr ON vsr.vendor_node_id = nrm.node_id
    JOIN vendors v                 ON v.id = vsr.vendor_id
    WHERE vsr.request_type = 'new_service'
      AND vsr.status       = 'completed'
      AND vsr.is_active    = true
      AND v.is_active      = true
    GROUP BY drr.dodo_root_id, drr.dodo_root_name
    HAVING lower(drr.dodo_root_name) NOT IN (SELECT n FROM excluded_names)
  )

  SELECT id, name, slug, icon_key, image_url, sort_order, vendor_count
  FROM (
    SELECT * FROM part_a
    UNION ALL
    SELECT * FROM part_b
    UNION ALL
    SELECT * FROM part_c
  ) combined
  ORDER BY sort_order ASC, vendor_count DESC, name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_categories() TO anon, authenticated;

-- ── 2. get_vcs_vendors ────────────────────────────────────────────────────────
-- When p_category_id is a DODO catalog_nodes UUID (from Part C tiles), locate
-- all vendor nodes whose vendor-tree root has catalog_parent_id inside the DODO
-- subtree rooted at p_category_id, and match services under those nodes.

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

  -- Existing: walk p_category_id up vendor_catalog_nodes to get canonical root name.
  param_to_root AS (
    SELECT id, name, parent_id
    FROM vendor_catalog_nodes
    WHERE id = p_category_id
    UNION ALL
    SELECT vcn.id, vcn.name, vcn.parent_id
    FROM param_to_root ptr
    JOIN vendor_catalog_nodes vcn ON vcn.id = ptr.parent_id
  ),

  -- All vendor root nodes sharing the same name as p_category_id's root.
  matching_roots AS (
    SELECT vcn.id
    FROM vendor_catalog_nodes vcn
    WHERE vcn.parent_id IS NULL
      AND lower(vcn.name) = (
        SELECT lower(name) FROM param_to_root WHERE parent_id IS NULL LIMIT 1
      )
  ),

  -- Every vendor node at any depth under matching roots.
  all_matching_nodes AS (
    SELECT id FROM matching_roots
    UNION ALL
    SELECT vcn.id
    FROM vendor_catalog_nodes vcn
    JOIN all_matching_nodes amn ON vcn.parent_id = amn.id
  ),

  -- NEW: If p_category_id is a DODO catalog_nodes UUID, walk DOWN the DODO tree
  -- to collect the full subtree (p_category_id itself + all descendants).
  -- If p_category_id is not in catalog_nodes, this CTE returns empty — no-op.
  dodo_subtree AS (
    SELECT id
    FROM catalog_nodes
    WHERE id = p_category_id
    UNION ALL
    SELECT cn.id
    FROM dodo_subtree ds
    JOIN catalog_node_relationships cnr ON cnr.parent_id = ds.id
    JOIN catalog_nodes cn               ON cn.id = cnr.child_id
  ),

  -- Vendor root nodes anchored to any node in the DODO subtree.
  dodo_linked_vcn_roots AS (
    SELECT vcn.id
    FROM vendor_catalog_nodes vcn
    WHERE vcn.parent_id IS NULL
      AND vcn.catalog_parent_id IN (SELECT id FROM dodo_subtree)
  ),

  -- All vendor nodes at any depth under those DODO-linked roots.
  dodo_linked_all_nodes AS (
    SELECT id FROM dodo_linked_vcn_roots
    UNION ALL
    SELECT vcn.id
    FROM vendor_catalog_nodes vcn
    JOIN dodo_linked_all_nodes dan ON vcn.parent_id = dan.id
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
      OR vsr.vendor_category_id = p_category_id
      OR vsr.vendor_node_id     = p_category_id
      OR vsr.vendor_node_id IN (SELECT id FROM all_matching_nodes)
      OR vsr.vendor_node_id IN (SELECT id FROM dodo_linked_all_nodes)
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
