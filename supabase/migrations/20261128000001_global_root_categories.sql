-- Global Root Category + Vendor-Owned Root Architecture
--
-- Problem: vendor_categories used a global normalized-name unique index, so ALL
-- vendors shared one physical row per root category name. Deleting/reassigning one
-- vendor's category affected every other vendor using the same name.
--
-- Solution:
--   • vcs_global_categories — stable UUID identity per root category name (admin-managed)
--   • vendor_categories — each vendor has their OWN row linked to a global ID via FK
--   • vendor_catalog_nodes root nodes — also linked to their global ID
--   • Discovery RPCs route through the global ID, never name-string matching
--   • Confirmation popup in vendor app when a typed name matches an existing global cat
-- ─────────────────────────────────────────────────────────────────────────────────

-- ═══════════════════════════════════════════════════════════════════════════════
-- PART A — Schema additions (nullable first; constraints enforced after migration)
-- ═══════════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS vcs_global_categories (
  id         UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  name       TEXT        NOT NULL,
  icon_url   TEXT,
  sort_order INTEGER     NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_vcs_global_categories_name_unique
  ON vcs_global_categories (LOWER(TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g'))));

ALTER TABLE vcs_global_categories ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "vcs_global_categories_public_read" ON vcs_global_categories;
CREATE POLICY "vcs_global_categories_public_read" ON vcs_global_categories
  FOR SELECT USING (true);

-- FK on vendor_categories: ON DELETE CASCADE removes vendor-owned rows when
-- a global category is deleted (VSRs then SET NULL via existing FK).
ALTER TABLE vendor_categories
  ADD COLUMN IF NOT EXISTS global_category_id UUID
    REFERENCES vcs_global_categories(id) ON DELETE CASCADE;

-- FK on vendor_catalog_nodes: ON DELETE SET NULL preserves vendor nodes but
-- unlinks them from the deleted global category.
ALTER TABLE vendor_catalog_nodes
  ADD COLUMN IF NOT EXISTS global_category_id UUID
    REFERENCES vcs_global_categories(id) ON DELETE SET NULL;

-- ═══════════════════════════════════════════════════════════════════════════════
-- PART B — Data migration
-- ═══════════════════════════════════════════════════════════════════════════════

-- B1. Seed vcs_global_categories from vendor_categories names.
-- For each normalized name, prefer the admin-created row (vendor_id IS NULL)
-- for icon/sort, then fall back to the alphabetically first vendor row.
WITH best_per_name AS (
  SELECT DISTINCT ON (LOWER(TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g'))))
    name, icon_url, sort_order
  FROM vendor_categories
  ORDER BY
    LOWER(TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g'))),
    (vendor_id IS NULL) DESC,
    sort_order ASC NULLS LAST,
    created_at ASC
)
INSERT INTO vcs_global_categories (name, icon_url, sort_order)
SELECT name, icon_url, sort_order FROM best_per_name
ON CONFLICT DO NOTHING;

-- B2. Link all vendor_categories rows to their global category.
UPDATE vendor_categories vc
SET global_category_id = gc.id
FROM vcs_global_categories gc
WHERE LOWER(TRIM(REGEXP_REPLACE(vc.name, '\s+', ' ', 'g')))
    = LOWER(TRIM(REGEXP_REPLACE(gc.name, '\s+', ' ', 'g')));

-- B3. Create vendor-owned rows for vendors whose VSRs point to categories
-- not owned by them (admin-created rows or cross-vendor shared rows).
INSERT INTO vendor_categories (vendor_id, name, icon_url, sort_order, global_category_id)
SELECT DISTINCT ON (vsr.vendor_id, gc.id)
  vsr.vendor_id,
  gc.name,
  gc.icon_url,
  gc.sort_order,
  gc.id
FROM vendor_service_requests vsr
JOIN vendor_categories vc_shared ON vc_shared.id = vsr.vendor_category_id
JOIN vcs_global_categories gc    ON gc.id = vc_shared.global_category_id
WHERE (vc_shared.vendor_id IS NULL OR vc_shared.vendor_id != vsr.vendor_id)
  AND NOT EXISTS (
    SELECT 1 FROM vendor_categories vc2
    WHERE vc2.vendor_id = vsr.vendor_id
      AND vc2.global_category_id = gc.id
  )
ON CONFLICT DO NOTHING;

-- B4. Redirect VSRs from shared/admin rows to vendor-owned rows.
UPDATE vendor_service_requests
SET vendor_category_id = vc_own.id
FROM vendor_categories vc_shared,
     vendor_categories vc_own
WHERE vendor_service_requests.vendor_category_id = vc_shared.id
  AND (vc_shared.vendor_id IS NULL OR vc_shared.vendor_id != vendor_service_requests.vendor_id)
  AND vc_own.vendor_id          = vendor_service_requests.vendor_id
  AND vc_own.global_category_id = vc_shared.global_category_id
  AND vc_own.id                != vc_shared.id
  AND vc_own.vendor_id IS NOT NULL;

-- B4.5 Safety guard: abort if any live VSR still points to an admin-owned
-- category. Active VSRs must all have been redirected by B4; if any remain
-- it means B3 failed to create a vendor-owned row for that combination and
-- proceeding would silently destroy category associations on live services.
DO $$
DECLARE v_stuck BIGINT;
BEGIN
  SELECT COUNT(*) INTO v_stuck
  FROM  vendor_service_requests vsr
  JOIN  vendor_categories       vc  ON vc.id = vsr.vendor_category_id
  WHERE vc.vendor_id IS NULL
    AND vsr.status NOT IN ('deleted', 'rejected');

  IF v_stuck > 0 THEN
    RAISE EXCEPTION
      'Phase 1 migration aborted: % active VSR(s) still reference admin-owned '
      'categories after the B4 redirect step. '
      'Inspect vendor_categories and vendor_service_requests before retrying.',
      v_stuck;
  END IF;
END;
$$;

-- B5. NULL out deleted/rejected VSR references to admin-owned rows.
-- Active VSRs were confirmed redirected by B4.5 above.
-- The ON DELETE SET NULL FK on vendor_service_requests handles any residual
-- references automatically when B6 deletes the admin rows.
UPDATE vendor_service_requests
SET    vendor_category_id = NULL
WHERE  vendor_category_id IN (SELECT id FROM vendor_categories WHERE vendor_id IS NULL)
  AND  status IN ('deleted', 'rejected');

-- B6. Remove admin-created rows (vendor_id IS NULL).
DELETE FROM vendor_categories WHERE vendor_id IS NULL;

-- B7. Seed vcs_global_categories from vendor_catalog_nodes root names
-- that have no matching global category yet.
WITH new_root_names AS (
  SELECT DISTINCT ON (LOWER(TRIM(REGEXP_REPLACE(vcn.name, '\s+', ' ', 'g'))))
    vcn.name
  FROM vendor_catalog_nodes vcn
  WHERE vcn.parent_id IS NULL
    AND NOT EXISTS (
      SELECT 1 FROM vcs_global_categories gc
      WHERE LOWER(TRIM(REGEXP_REPLACE(gc.name, '\s+', ' ', 'g')))
          = LOWER(TRIM(REGEXP_REPLACE(vcn.name, '\s+', ' ', 'g')))
    )
  ORDER BY LOWER(TRIM(REGEXP_REPLACE(vcn.name, '\s+', ' ', 'g'))), vcn.created_at ASC
)
INSERT INTO vcs_global_categories (name)
SELECT name FROM new_root_names
ON CONFLICT DO NOTHING;

-- B8. Link root vendor_catalog_nodes to global categories.
-- Pick at most one root node per (vendor_id, normalized name) to avoid the
-- partial unique index violation if a vendor somehow has two roots with the same name.
WITH root_assignments AS (
  SELECT DISTINCT ON (vcn.vendor_id, LOWER(TRIM(REGEXP_REPLACE(vcn.name, '\s+', ' ', 'g'))))
    vcn.id, gc.id AS gc_id
  FROM vendor_catalog_nodes vcn
  JOIN vcs_global_categories gc
    ON LOWER(TRIM(REGEXP_REPLACE(gc.name, '\s+', ' ', 'g')))
     = LOWER(TRIM(REGEXP_REPLACE(vcn.name, '\s+', ' ', 'g')))
  WHERE vcn.parent_id IS NULL
  ORDER BY vcn.vendor_id, LOWER(TRIM(REGEXP_REPLACE(vcn.name, '\s+', ' ', 'g'))),
           vcn.sort_order ASC, vcn.created_at ASC
)
UPDATE vendor_catalog_nodes vcn
SET global_category_id = ra.gc_id
FROM root_assignments ra
WHERE vcn.id = ra.id;

-- ═══════════════════════════════════════════════════════════════════════════════
-- PART C — Enforce constraints (safe now that data is clean)
-- ═══════════════════════════════════════════════════════════════════════════════

ALTER TABLE vendor_categories
  ALTER COLUMN vendor_id         SET NOT NULL,
  ALTER COLUMN global_category_id SET NOT NULL;

DROP INDEX IF EXISTS idx_vendor_categories_name_global_unique;

ALTER TABLE vendor_categories
  DROP CONSTRAINT IF EXISTS vendor_categories_vendor_global_unique;
ALTER TABLE vendor_categories
  ADD CONSTRAINT vendor_categories_vendor_global_unique
  UNIQUE (vendor_id, global_category_id);

-- One root node per vendor per global category.
CREATE UNIQUE INDEX IF NOT EXISTS idx_vcn_vendor_global_root_unique
  ON vendor_catalog_nodes (vendor_id, global_category_id)
  WHERE parent_id IS NULL AND global_category_id IS NOT NULL;

-- ═══════════════════════════════════════════════════════════════════════════════
-- PART D — Helper RPCs
-- ═══════════════════════════════════════════════════════════════════════════════

-- ── D1. find_or_create_vcs_global_category ───────────────────────────────────

CREATE OR REPLACE FUNCTION find_or_create_vcs_global_category(
  p_name     TEXT,
  p_icon_url TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_id UUID;
BEGIN
  SELECT id INTO v_id
  FROM vcs_global_categories
  WHERE LOWER(TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g')))
      = LOWER(TRIM(REGEXP_REPLACE(p_name, '\s+', ' ', 'g')));

  IF v_id IS NULL THEN
    INSERT INTO vcs_global_categories (name, icon_url)
    VALUES (TRIM(p_name), p_icon_url)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_id;

    -- Race condition: another session won the insert, re-read.
    IF v_id IS NULL THEN
      SELECT id INTO v_id
      FROM vcs_global_categories
      WHERE LOWER(TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g')))
          = LOWER(TRIM(REGEXP_REPLACE(p_name, '\s+', ' ', 'g')));
    END IF;
  END IF;

  RETURN v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION find_or_create_vcs_global_category(TEXT, TEXT) TO authenticated;

-- ── D2. check_vcs_global_category ────────────────────────────────────────────
-- Returns the global category matching p_name and whether p_vendor_id already
-- has a vendor-owned row (via vendor_categories or vendor_catalog_nodes) for it.
-- Returns empty set when no matching global category exists.

CREATE OR REPLACE FUNCTION check_vcs_global_category(
  p_name      TEXT,
  p_vendor_id UUID
)
RETURNS TABLE (id UUID, name TEXT, already_joined BOOLEAN)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    gc.id,
    gc.name,
    (
      EXISTS (
        SELECT 1 FROM vendor_catalog_nodes vcn
        WHERE vcn.vendor_id        = p_vendor_id
          AND vcn.global_category_id = gc.id
          AND vcn.parent_id IS NULL
      )
      OR
      EXISTS (
        SELECT 1 FROM vendor_categories vc
        WHERE vc.vendor_id        = p_vendor_id
          AND vc.global_category_id = gc.id
      )
    ) AS already_joined
  FROM vcs_global_categories gc
  WHERE LOWER(TRIM(REGEXP_REPLACE(gc.name, '\s+', ' ', 'g')))
      = LOWER(TRIM(REGEXP_REPLACE(p_name, '\s+', ' ', 'g')))
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION check_vcs_global_category(TEXT, UUID) TO authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════
-- PART E — Updated vendor-facing RPCs
-- ═══════════════════════════════════════════════════════════════════════════════

-- ── E1. find_or_create_vendor_category ───────────────────────────────────────
-- Finds/creates the global category by name, then finds/creates the calling
-- vendor's own row for it.  Now accepts optional p_icon_url.

DROP FUNCTION IF EXISTS find_or_create_vendor_category(UUID, TEXT);

CREATE FUNCTION find_or_create_vendor_category(
  p_vendor_id UUID,
  p_name      TEXT,
  p_icon_url  TEXT DEFAULT NULL
)
RETURNS TABLE (category_id UUID)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_global_id     UUID;
  v_vendor_cat_id UUID;
BEGIN
  v_global_id := find_or_create_vcs_global_category(p_name, p_icon_url);

  SELECT id INTO v_vendor_cat_id
  FROM vendor_categories
  WHERE vendor_id = p_vendor_id AND global_category_id = v_global_id;

  IF v_vendor_cat_id IS NULL THEN
    INSERT INTO vendor_categories (vendor_id, name, icon_url, global_category_id)
    SELECT p_vendor_id, gc.name, COALESCE(p_icon_url, gc.icon_url), gc.id
    FROM vcs_global_categories gc WHERE gc.id = v_global_id
    ON CONFLICT (vendor_id, global_category_id) DO NOTHING
    RETURNING id INTO v_vendor_cat_id;

    IF v_vendor_cat_id IS NULL THEN
      SELECT id INTO v_vendor_cat_id
      FROM vendor_categories
      WHERE vendor_id = p_vendor_id AND global_category_id = v_global_id;
    END IF;
  END IF;

  RETURN QUERY SELECT v_vendor_cat_id;
END;
$$;

GRANT EXECUTE ON FUNCTION find_or_create_vendor_category(UUID, TEXT, TEXT) TO authenticated;

-- ── E2. get_my_vendor_categories ─────────────────────────────────────────────
-- Now returns only the calling vendor's own rows linked to global categories.

DROP FUNCTION IF EXISTS get_my_vendor_categories();

CREATE FUNCTION get_my_vendor_categories()
RETURNS TABLE (
  id                 UUID,
  name               TEXT,
  icon_url           TEXT,
  sort_order         INTEGER,
  global_category_id UUID,
  service_count      BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    vc.id,
    gc.name,
    gc.icon_url,
    vc.sort_order,
    vc.global_category_id,
    COUNT(vsr.id) AS service_count
  FROM vendor_categories vc
  JOIN vcs_global_categories gc ON gc.id = vc.global_category_id
  LEFT JOIN vendor_service_requests vsr
         ON vsr.vendor_category_id = vc.id
        AND vsr.vendor_id IN (
              SELECT id FROM vendors WHERE auth_user_id = auth.uid()
            )
        AND vsr.request_type = 'new_service'
        AND vsr.status       IN ('pending', 'completed', 'needs_catalog')
        AND vsr.is_active    = true
  WHERE vc.vendor_id IN (SELECT id FROM vendors WHERE auth_user_id = auth.uid())
  GROUP BY vc.id, gc.name, gc.icon_url, vc.sort_order, vc.global_category_id
  ORDER BY vc.sort_order ASC, gc.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_my_vendor_categories() TO authenticated;

-- ── E3. upsert_vendor_catalog_node ───────────────────────────────────────────
-- Adds p_global_category_id parameter. For root nodes: links to the given
-- global category ID (or finds/creates one by name if omitted).

DROP FUNCTION IF EXISTS upsert_vendor_catalog_node(UUID, TEXT, UUID, UUID, UUID);

CREATE FUNCTION upsert_vendor_catalog_node(
  p_vendor_id          UUID,
  p_name               TEXT,
  p_parent_id          UUID DEFAULT NULL,
  p_id                 UUID DEFAULT NULL,
  p_catalog_parent_id  UUID DEFAULT NULL,
  p_global_category_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id      UUID;
  v_glob_id UUID;
BEGIN
  IF p_id IS NOT NULL THEN
    UPDATE vendor_catalog_nodes
    SET name = trim(p_name)
    WHERE id = p_id AND vendor_id = p_vendor_id
    RETURNING id INTO v_id;
  ELSE
    IF p_parent_id IS NULL THEN
      v_glob_id := COALESCE(
        p_global_category_id,
        find_or_create_vcs_global_category(p_name)
      );
      INSERT INTO vendor_catalog_nodes
        (vendor_id, name, parent_id, catalog_parent_id, global_category_id)
      VALUES
        (p_vendor_id, trim(p_name), p_parent_id, p_catalog_parent_id, v_glob_id)
      RETURNING id INTO v_id;
    ELSE
      INSERT INTO vendor_catalog_nodes
        (vendor_id, name, parent_id, catalog_parent_id)
      VALUES
        (p_vendor_id, trim(p_name), p_parent_id, p_catalog_parent_id)
      RETURNING id INTO v_id;
    END IF;
  END IF;

  RETURN v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION upsert_vendor_catalog_node(UUID, TEXT, UUID, UUID, UUID, UUID) TO authenticated;

-- ── E4. get_vendor_catalog_tree ──────────────────────────────────────────────
-- Now includes global_category_id on root nodes.

DROP FUNCTION IF EXISTS get_vendor_catalog_tree(UUID);

CREATE FUNCTION get_vendor_catalog_tree(p_vendor_id UUID)
RETURNS TABLE (
  id                 UUID,
  name               TEXT,
  parent_id          UUID,
  catalog_parent_id  UUID,
  sort_order         INTEGER,
  service_count      BIGINT,
  is_shared          BOOLEAN,
  global_category_id UUID
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    vcn.id, vcn.name, vcn.parent_id, vcn.catalog_parent_id, vcn.sort_order,
    COUNT(vsr.id) AS service_count,
    FALSE AS is_shared,
    vcn.global_category_id
  FROM vendor_catalog_nodes vcn
  LEFT JOIN vendor_service_requests vsr
    ON  vsr.vendor_node_id = vcn.id
    AND vsr.request_type   = 'new_service'
    AND vsr.status         IN ('completed', 'pending')
  WHERE vcn.vendor_id = p_vendor_id
  GROUP BY vcn.id, vcn.name, vcn.parent_id, vcn.catalog_parent_id, vcn.sort_order, vcn.global_category_id

  UNION ALL

  SELECT
    vcn.id, vcn.name, vcn.parent_id, vcn.catalog_parent_id, vcn.sort_order,
    (
      SELECT COUNT(*) FROM vendor_service_requests vsr2
      WHERE vsr2.vendor_node_id = vcn.id AND vsr2.vendor_id = p_vendor_id
        AND vsr2.request_type = 'new_service' AND vsr2.status IN ('completed', 'pending')
    )::BIGINT AS service_count,
    TRUE AS is_shared,
    vcn.global_category_id
  FROM vendor_catalog_nodes vcn
  WHERE vcn.vendor_id <> p_vendor_id
    AND vcn.parent_id IS NULL
    AND (
      EXISTS (
        SELECT 1 FROM vendor_service_requests vsr3
        WHERE vsr3.vendor_node_id = vcn.id AND vsr3.vendor_id = p_vendor_id
          AND vsr3.request_type = 'new_service' AND vsr3.status IN ('completed', 'pending')
      )
      OR EXISTS (
        SELECT 1 FROM vendor_catalog_nodes child
        WHERE child.parent_id = vcn.id AND child.vendor_id = p_vendor_id
      )
    )

  ORDER BY sort_order ASC, name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vendor_catalog_tree(UUID) TO authenticated, anon;

-- ── E5. get_vendor_vcs ───────────────────────────────────────────────────────
-- Adds global_category_id to return columns.
-- Uses global ID for category filtering instead of name or raw UUID matching.

DROP FUNCTION IF EXISTS get_vendor_vcs(UUID, UUID);

CREATE FUNCTION get_vendor_vcs(
  p_vendor_id   UUID,
  p_category_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id                        UUID,
  service_name              TEXT,
  description               TEXT,
  price                     NUMERIC,
  active_price              NUMERIC,
  discount_type             TEXT,
  discount_value            NUMERIC,
  image_url                 TEXT,
  pricing_type              TEXT,
  price_per_minute          NUMERIC,
  duration_minutes          INTEGER,
  vendor_category_id        UUID,
  vendor_node_id            UUID,
  vendor_node_path          TEXT,
  category_name             TEXT,
  vendor_root_category_name TEXT,
  category_icon_key         TEXT,
  rating                    NUMERIC,
  review_count              INTEGER,
  included_items            JSONB,
  excluded_items            JSONB,
  before_after_pairs        JSONB,
  vendor_id                 UUID,
  vendor_name               TEXT,
  warranty_enabled          BOOLEAN,
  warranty_days             INTEGER,
  warranty_covers           TEXT,
  warranty_exclusions       TEXT,
  options_count             INTEGER,
  source_catalog_node_id    UUID,
  loyalty_config            JSONB,
  availability_status       TEXT,
  minimum_order_amount      NUMERIC,
  global_category_id        UUID
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH RECURSIVE
  -- Walk from vendor nodes up to find each root's global_category_id.
  node_walk AS (
    SELECT vcn.id AS start_id, vcn.id AS cur_id, vcn.parent_id, vcn.global_category_id
    FROM vendor_catalog_nodes vcn
    WHERE vcn.vendor_id = p_vendor_id
    UNION ALL
    SELECT nw.start_id, vcn2.id, vcn2.parent_id, vcn2.global_category_id
    FROM node_walk nw JOIN vendor_catalog_nodes vcn2 ON vcn2.id = nw.parent_id
  ),
  node_root_global AS (
    SELECT DISTINCT ON (start_id) start_id, global_category_id
    FROM node_walk WHERE parent_id IS NULL ORDER BY start_id
  ),
  -- All vendor_catalog_nodes at any depth under any root with global_category_id = p_category_id.
  target_nodes AS (
    SELECT vcn.id FROM vendor_catalog_nodes vcn
    WHERE p_category_id IS NOT NULL AND vcn.global_category_id = p_category_id
    UNION ALL
    SELECT vcn2.id FROM vendor_catalog_nodes vcn2
    JOIN target_nodes tn ON vcn2.parent_id = tn.id
    WHERE p_category_id IS NOT NULL
  )
  SELECT
    vsr.id,
    vsr.service_name,
    vsr.description,
    vsr.price,
    vsr.active_price,
    vsr.discount_type,
    vsr.discount_value,
    vsr.image_url,
    vsr.pricing_type,
    vsr.price_per_minute,
    vsr.duration_minutes,
    vsr.vendor_category_id,
    vsr.vendor_node_id,
    vcn.name                                   AS vendor_node_path,
    COALESCE(vcn.name, vc.name, vgc.name)      AS category_name,
    COALESCE(vgc.name, vgc2.name)              AS vendor_root_category_name,
    COALESCE(vgc.icon_url, vgc2.icon_url)      AS category_icon_key,
    vsr.rating,
    vsr.review_count,
    vsr.included_items,
    vsr.excluded_items,
    vsr.before_after_pairs,
    vsr.vendor_id,
    v.business_name                            AS vendor_name,
    vsr.warranty_enabled,
    vsr.warranty_days,
    vsr.warranty_covers,
    vsr.warranty_exclusions,
    (
      SELECT COALESCE(COUNT(sao.id), 0)::INTEGER
      FROM   service_attributes         sa
      JOIN   service_attribute_options  sao ON sao.attribute_id = sa.id
      WHERE  sa.custom_service_id = vsr.id
    )                                          AS options_count,
    vsr.source_catalog_node_id,
    (
      SELECT cnc.config FROM catalog_node_configs cnc
      WHERE  cnc.custom_service_id = vsr.id
        AND  cnc.module            = 'loyalty'
        AND  cnc.is_enabled        = TRUE
        AND  (cnc.config->>'earn_enabled')::BOOLEAN = TRUE
      LIMIT 1
    )                                          AS loyalty_config,
    vsr.availability_status,
    vsr.minimum_order_amount,
    COALESCE(vc.global_category_id, nrg.global_category_id) AS global_category_id
  FROM vendor_service_requests vsr
  LEFT JOIN vendor_catalog_nodes  vcn  ON vcn.id  = vsr.vendor_node_id
  LEFT JOIN vendor_categories     vc   ON vc.id   = vsr.vendor_category_id
  LEFT JOIN vcs_global_categories vgc  ON vgc.id  = vc.global_category_id
  LEFT JOIN node_root_global      nrg  ON nrg.start_id = vsr.vendor_node_id
  LEFT JOIN vcs_global_categories vgc2 ON vgc2.id = nrg.global_category_id
  JOIN  vendors v ON v.id = vsr.vendor_id
  WHERE vsr.vendor_id    = p_vendor_id
    AND vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND vsr.availability_status <> 'hidden'
    AND (
      p_category_id IS NULL
      OR vsr.vendor_category_id IN (
           SELECT id FROM vendor_categories WHERE global_category_id = p_category_id
         )
      OR vsr.vendor_node_id IN (SELECT id FROM target_nodes)
    )
  ORDER BY COALESCE(vgc.name, vgc2.name) ASC NULLS LAST, vsr.service_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vendor_vcs(UUID, UUID) TO anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════
-- PART F — Discovery RPCs (get_vcs_categories + get_vcs_vendors)
-- ═══════════════════════════════════════════════════════════════════════════════

-- ── F1. get_vcs_categories ───────────────────────────────────────────────────
-- Returns vcs_global_categories.id as the category tile ID (stable UUID).
-- vendor_count counts distinct vendors across BOTH paths (vendor_categories and
-- vendor_catalog_nodes) for each global category.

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
  node_children AS (
    SELECT vcn.id, vcn.global_category_id
    FROM vendor_catalog_nodes vcn
    WHERE vcn.global_category_id IS NOT NULL AND vcn.parent_id IS NULL
    UNION ALL
    SELECT vcn2.id, nc.global_category_id
    FROM vendor_catalog_nodes vcn2 JOIN node_children nc ON vcn2.parent_id = nc.id
  ),
  vendor_services AS (
    SELECT vc.global_category_id, vsr.vendor_id
    FROM vendor_categories vc
    JOIN vendor_service_requests vsr ON vsr.vendor_category_id = vc.id
    JOIN vendors v ON v.id = vsr.vendor_id
    WHERE vsr.request_type = 'new_service' AND vsr.status = 'completed'
      AND vsr.is_active = true AND v.is_active = true
    UNION
    SELECT nc.global_category_id, vsr.vendor_id
    FROM node_children nc
    JOIN vendor_service_requests vsr ON vsr.vendor_node_id = nc.id
    JOIN vendors v ON v.id = vsr.vendor_id
    WHERE vsr.request_type = 'new_service' AND vsr.status = 'completed'
      AND vsr.is_active = true AND v.is_active = true
  )
  SELECT
    gc.id,
    gc.name,
    NULL::TEXT  AS slug,
    NULL::TEXT  AS icon_key,
    gc.icon_url AS image_url,
    gc.sort_order,
    COUNT(DISTINCT vs.vendor_id) AS vendor_count
  FROM vcs_global_categories gc
  JOIN vendor_services vs ON vs.global_category_id = gc.id
  GROUP BY gc.id, gc.name, gc.icon_url, gc.sort_order
  ORDER BY gc.sort_order ASC, COUNT(DISTINCT vs.vendor_id) DESC, gc.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_categories() TO anon, authenticated;

-- ── F2. get_vcs_vendors ──────────────────────────────────────────────────────
-- p_category_id is now a vcs_global_categories.id.
-- Matches vendors via vendor_categories.global_category_id OR
-- vendor_catalog_nodes.global_category_id (recursive tree walk).

DROP FUNCTION IF EXISTS get_vcs_vendors(UUID, FLOAT8, FLOAT8);

CREATE FUNCTION get_vcs_vendors(
  p_category_id UUID   DEFAULT NULL,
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
  matching_nodes AS (
    SELECT vcn.id FROM vendor_catalog_nodes vcn
    WHERE p_category_id IS NOT NULL AND vcn.global_category_id = p_category_id
    UNION ALL
    SELECT vcn2.id FROM vendor_catalog_nodes vcn2
    JOIN matching_nodes mn ON vcn2.parent_id = mn.id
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
      OR vsr.vendor_category_id IN (
           SELECT id FROM vendor_categories WHERE global_category_id = p_category_id
         )
      OR vsr.vendor_node_id IN (SELECT id FROM matching_nodes)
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

-- ═══════════════════════════════════════════════════════════════════════════════
-- PART G — Admin RPCs (all operate on vcs_global_categories now)
-- ═══════════════════════════════════════════════════════════════════════════════

-- ── G1. admin_get_vendor_categories ──────────────────────────────────────────

DROP FUNCTION IF EXISTS admin_get_vendor_categories();

CREATE FUNCTION admin_get_vendor_categories()
RETURNS TABLE (
  id            UUID,
  name          TEXT,
  icon_url      TEXT,
  sort_order    INTEGER,
  vendor_id     UUID,
  created_at    TIMESTAMPTZ,
  service_count BIGINT,
  vendor_count  BIGINT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE id = auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  RETURN QUERY
  WITH RECURSIVE
  node_children AS (
    SELECT vcn.id, vcn.global_category_id
    FROM vendor_catalog_nodes vcn
    WHERE vcn.global_category_id IS NOT NULL AND vcn.parent_id IS NULL
    UNION ALL
    SELECT vcn2.id, nc.global_category_id
    FROM vendor_catalog_nodes vcn2 JOIN node_children nc ON vcn2.parent_id = nc.id
  ),
  all_service_counts AS (
    SELECT vc.global_category_id, vsr.id AS vsr_id, vsr.vendor_id AS vsr_vendor_id
    FROM vendor_categories vc
    JOIN vendor_service_requests vsr ON vsr.vendor_category_id = vc.id
    WHERE vsr.request_type = 'new_service' AND vsr.status NOT IN ('deleted', 'rejected')
    UNION ALL
    SELECT nc.global_category_id, vsr.id, vsr.vendor_id
    FROM node_children nc
    JOIN vendor_service_requests vsr ON vsr.vendor_node_id = nc.id
    WHERE vsr.request_type = 'new_service' AND vsr.status NOT IN ('deleted', 'rejected')
  )
  SELECT
    gc.id,
    gc.name,
    gc.icon_url,
    gc.sort_order,
    NULL::UUID  AS vendor_id,
    gc.created_at,
    COUNT(DISTINCT asc2.vsr_id)        AS service_count,
    COUNT(DISTINCT asc2.vsr_vendor_id) AS vendor_count
  FROM vcs_global_categories gc
  LEFT JOIN all_service_counts asc2 ON asc2.global_category_id = gc.id
  GROUP BY gc.id, gc.name, gc.icon_url, gc.sort_order, gc.created_at
  ORDER BY gc.sort_order ASC, gc.name ASC;
END;
$$;

GRANT EXECUTE ON FUNCTION admin_get_vendor_categories() TO authenticated;

-- ── G2. admin_create_vendor_category ─────────────────────────────────────────

DROP FUNCTION IF EXISTS admin_create_vendor_category(TEXT, TEXT, INTEGER);

CREATE FUNCTION admin_create_vendor_category(
  p_name       TEXT,
  p_icon_url   TEXT    DEFAULT NULL,
  p_sort_order INTEGER DEFAULT 0
)
RETURNS UUID
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_id UUID;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE id = auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  INSERT INTO vcs_global_categories (name, icon_url, sort_order)
  VALUES (TRIM(p_name), p_icon_url, p_sort_order)
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION admin_create_vendor_category(TEXT, TEXT, INTEGER) TO authenticated;

-- ── G3. admin_update_vendor_category ─────────────────────────────────────────

DROP FUNCTION IF EXISTS admin_update_vendor_category(UUID, TEXT, TEXT, INTEGER);

CREATE FUNCTION admin_update_vendor_category(
  p_id         UUID,
  p_name       TEXT,
  p_icon_url   TEXT    DEFAULT NULL,
  p_sort_order INTEGER DEFAULT 0
)
RETURNS VOID
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE id = auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  UPDATE vcs_global_categories
     SET name       = TRIM(p_name),
         icon_url   = p_icon_url,
         sort_order = p_sort_order
   WHERE id = p_id;

  IF NOT FOUND THEN RAISE EXCEPTION 'Category % not found', p_id; END IF;

  -- Propagate name and sort_order changes to all vendor-owned rows.
  UPDATE vendor_categories
     SET name       = TRIM(p_name),
         sort_order = p_sort_order
   WHERE global_category_id = p_id;
END;
$$;

GRANT EXECUTE ON FUNCTION admin_update_vendor_category(UUID, TEXT, TEXT, INTEGER) TO authenticated;

-- ── G4. admin_check_vendor_category_deps ─────────────────────────────────────
-- p_id is now a vcs_global_categories.id. Counts across BOTH paths.

DROP FUNCTION IF EXISTS admin_check_vendor_category_deps(UUID);

CREATE FUNCTION admin_check_vendor_category_deps(p_id UUID)
RETURNS TABLE (
  active_service_count BIGINT,
  total_service_count  BIGINT,
  vendor_count         BIGINT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE id = auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  RETURN QUERY
  WITH RECURSIVE
  matching_nodes AS (
    SELECT vcn.id FROM vendor_catalog_nodes vcn WHERE vcn.global_category_id = p_id
    UNION ALL
    SELECT vcn2.id FROM vendor_catalog_nodes vcn2
    JOIN matching_nodes mn ON vcn2.parent_id = mn.id
  ),
  all_vsrs AS (
    SELECT vsr.id, vsr.vendor_id, vsr.status, vsr.is_active
    FROM vendor_service_requests vsr
    JOIN vendor_categories vc ON vc.id = vsr.vendor_category_id
    WHERE vc.global_category_id = p_id AND vsr.request_type = 'new_service'
    UNION ALL
    SELECT vsr.id, vsr.vendor_id, vsr.status, vsr.is_active
    FROM vendor_service_requests vsr
    WHERE vsr.vendor_node_id IN (SELECT id FROM matching_nodes)
      AND vsr.request_type = 'new_service'
  )
  SELECT
    COUNT(*) FILTER (WHERE status = 'completed' AND is_active = true) AS active_service_count,
    COUNT(*) FILTER (WHERE status NOT IN ('deleted', 'rejected'))      AS total_service_count,
    COUNT(DISTINCT vendor_id)                                          AS vendor_count
  FROM all_vsrs;
END;
$$;

GRANT EXECUTE ON FUNCTION admin_check_vendor_category_deps(UUID) TO authenticated;

-- ── G5. admin_reassign_vendor_category ───────────────────────────────────────
-- p_from_id / p_to_id are now vcs_global_categories IDs.
-- Creates vendor-owned rows for the target category, redirects VSRs,
-- and updates root vendor_catalog_nodes where possible.

DROP FUNCTION IF EXISTS admin_reassign_vendor_category(UUID, UUID);

CREATE FUNCTION admin_reassign_vendor_category(
  p_from_id UUID,
  p_to_id   UUID
)
RETURNS BIGINT
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_count BIGINT;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE id = auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF p_from_id = p_to_id THEN
    RAISE EXCEPTION 'Source and target categories must differ';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM vcs_global_categories WHERE id = p_to_id) THEN
    RAISE EXCEPTION 'Target category % not found', p_to_id;
  END IF;

  -- Ensure a vendor-owned row exists for the target category for each
  -- affected vendor that does not already have one.
  INSERT INTO vendor_categories (vendor_id, name, icon_url, sort_order, global_category_id)
  SELECT DISTINCT ON (vsr.vendor_id)
    vsr.vendor_id,
    gc_to.name,
    gc_to.icon_url,
    gc_to.sort_order,
    p_to_id
  FROM vendor_service_requests vsr
  JOIN vendor_categories vc_from ON vc_from.id = vsr.vendor_category_id
  CROSS JOIN vcs_global_categories gc_to
  WHERE vc_from.global_category_id = p_from_id
    AND gc_to.id = p_to_id
    AND NOT EXISTS (
      SELECT 1 FROM vendor_categories vc2
      WHERE vc2.vendor_id = vsr.vendor_id AND vc2.global_category_id = p_to_id
    )
  ON CONFLICT DO NOTHING;

  -- Redirect VSRs from source vendor-owned rows to target vendor-owned rows.
  UPDATE vendor_service_requests
  SET vendor_category_id = vc_to.id
  FROM vendor_categories vc_from,
       vendor_categories vc_to
  WHERE vendor_service_requests.vendor_category_id = vc_from.id
    AND vc_from.global_category_id = p_from_id
    AND vc_to.vendor_id          = vendor_service_requests.vendor_id
    AND vc_to.global_category_id = p_to_id;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  -- Move root vendor_catalog_nodes that are not already linked to p_to_id.
  UPDATE vendor_catalog_nodes vcn
  SET global_category_id = p_to_id
  WHERE vcn.global_category_id = p_from_id
    AND vcn.parent_id IS NULL
    AND NOT EXISTS (
      SELECT 1 FROM vendor_catalog_nodes vcn2
      WHERE vcn2.vendor_id          = vcn.vendor_id
        AND vcn2.global_category_id = p_to_id
        AND vcn2.parent_id IS NULL
        AND vcn2.id                != vcn.id
    );

  RETURN v_count;
END;
$$;

GRANT EXECUTE ON FUNCTION admin_reassign_vendor_category(UUID, UUID) TO authenticated;

-- ── G6. admin_delete_vendor_category ─────────────────────────────────────────
-- p_id is now a vcs_global_categories.id.
-- Cascade: vcs_global_categories → vendor_categories (CASCADE) → VSRs (SET NULL via FK).
-- vendor_catalog_nodes.global_category_id becomes NULL (FK ON DELETE SET NULL).

DROP FUNCTION IF EXISTS admin_delete_vendor_category(UUID);

CREATE FUNCTION admin_delete_vendor_category(p_id UUID)
RETURNS VOID
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_blocking BIGINT;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE id = auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT COUNT(*) INTO v_blocking
  FROM vendor_service_requests vsr
  JOIN vendor_categories vc ON vc.id = vsr.vendor_category_id
  WHERE vc.global_category_id = p_id
    AND vsr.request_type      = 'new_service'
    AND vsr.status NOT IN ('deleted', 'rejected');

  IF v_blocking > 0 THEN
    RAISE EXCEPTION
      'Cannot delete: % active service(s) still reference this category. Reassign them first.',
      v_blocking;
  END IF;

  -- Clear residual (deleted/rejected) VSR references before cascade.
  UPDATE vendor_service_requests
  SET vendor_category_id = NULL
  FROM vendor_categories vc
  WHERE vendor_service_requests.vendor_category_id = vc.id
    AND vc.global_category_id = p_id;

  -- Deleting the global category cascades to vendor_categories rows;
  -- the vendor_service_requests FK (ON DELETE SET NULL) handles VSRs automatically.
  -- vendor_catalog_nodes.global_category_id becomes NULL (ON DELETE SET NULL).
  DELETE FROM vcs_global_categories WHERE id = p_id;

  IF NOT FOUND THEN RAISE EXCEPTION 'Category % not found', p_id; END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION admin_delete_vendor_category(UUID) TO authenticated;
