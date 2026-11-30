-- Phase 1 Foundations — My Services Architecture
-- Depends on: 20261128000001_global_root_categories.sql (must be applied first)
-- ─────────────────────────────────────────────────────────────────────────────
-- Changes:
--   1. vendor_categories.is_placeholder column
--   2. vendor_catalog_nodes.source_catalog_node_id column
--   3. Trigger: auto-clear is_placeholder on first VSR insert
--   4. upsert_vendor_catalog_node — auth check + root rename guard
--   5. admin_update_vendor_category — propagate name to vendor_catalog_nodes
--   6. find_or_create_vendor_category — auth check + is_placeholder (INSERT only)
--   7. get_my_vendor_categories — return is_placeholder
--   8. get_vendor_vcs — pending_deletion + NULL-safe hidden filter
--   9. get_vcs_categories — pending_deletion + NULL-safe hidden filter
--  10. get_vcs_vendors — pending_deletion + NULL-safe hidden filter
-- ─────────────────────────────────────────────────────────────────────────────

-- ═══════════════════════════════════════════════════════════════════════════
-- DATA INTEGRITY PRE-FLIGHT
-- Abort if 20261128000001 left any active VSRs pointing to now-missing rows.
-- ═══════════════════════════════════════════════════════════════════════════

DO $$
DECLARE v_orphaned BIGINT;
BEGIN
  SELECT COUNT(*) INTO v_orphaned
  FROM  vendor_service_requests vsr
  LEFT  JOIN vendor_categories vc ON vc.id = vsr.vendor_category_id
  WHERE vsr.vendor_category_id IS NOT NULL
    AND vc.id IS NULL
    AND vsr.status NOT IN ('deleted', 'rejected');

  IF v_orphaned > 0 THEN
    RAISE EXCEPTION
      'Pre-flight check: % active VSR(s) reference non-existent vendor_categories '
      'rows. Verify 20261128000001 completed cleanly before running this migration.',
      v_orphaned;
  END IF;
END;
$$;

-- ═══════════════════════════════════════════════════════════════════════════
-- 1. vendor_categories.is_placeholder
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE vendor_categories
  ADD COLUMN IF NOT EXISTS is_placeholder BOOLEAN NOT NULL DEFAULT false;

-- ═══════════════════════════════════════════════════════════════════════════
-- 2. vendor_catalog_nodes.source_catalog_node_id
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE vendor_catalog_nodes
  ADD COLUMN IF NOT EXISTS source_catalog_node_id UUID
    REFERENCES catalog_nodes(id) ON DELETE SET NULL;

-- ═══════════════════════════════════════════════════════════════════════════
-- 3. Trigger: auto-clear is_placeholder when first VSR is added to a category.
--    Fires on INSERT and on UPDATE of status or vendor_category_id.
--    The WHEN clause pre-filters so the function only runs on relevant rows.
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION fn_clear_category_placeholder()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE vendor_categories
     SET is_placeholder = false
   WHERE id = NEW.vendor_category_id
     AND is_placeholder = true;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_clear_category_placeholder ON vendor_service_requests;
CREATE TRIGGER trg_clear_category_placeholder
  AFTER INSERT OR UPDATE OF status, vendor_category_id
  ON vendor_service_requests
  FOR EACH ROW
  WHEN (
    NEW.vendor_category_id IS NOT NULL
    AND NEW.request_type = 'new_service'
    AND NEW.status NOT IN ('deleted', 'rejected')
  )
  EXECUTE FUNCTION fn_clear_category_placeholder();

-- ═══════════════════════════════════════════════════════════════════════════
-- 4. upsert_vendor_catalog_node
--    Auth check: calling user must own the vendor account.
--    Root rename guard: vendors cannot rename root nodes (parent_id IS NULL).
--    Same 6-arg signature as 20261128000001 Part E3.
-- ═══════════════════════════════════════════════════════════════════════════

DROP FUNCTION IF EXISTS upsert_vendor_catalog_node(UUID, TEXT, UUID, UUID, UUID, UUID);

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
  IF NOT EXISTS (
    SELECT 1 FROM vendors WHERE id = p_vendor_id AND auth_user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  IF p_id IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM vendor_catalog_nodes
      WHERE  id = p_id AND vendor_id = p_vendor_id AND parent_id IS NULL
    ) THEN
      RAISE EXCEPTION
        'Root category names are managed by admin. '
        'Use admin_update_vendor_category to rename root categories.'
      USING ERRCODE = 'P0001';
    END IF;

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

-- ═══════════════════════════════════════════════════════════════════════════
-- 5. admin_update_vendor_category
--    Extends 20261128000001 G3: also propagates name to root vendor_catalog_nodes.
--    Admin auth check, vcs_global_categories update, and vendor_categories
--    propagation are identical to G3.
-- ═══════════════════════════════════════════════════════════════════════════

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

  UPDATE vendor_categories
     SET name       = TRIM(p_name),
         sort_order = p_sort_order
   WHERE global_category_id = p_id;

  UPDATE vendor_catalog_nodes
     SET name = TRIM(p_name)
   WHERE global_category_id = p_id
     AND parent_id IS NULL;
END;
$$;

GRANT EXECUTE ON FUNCTION admin_update_vendor_category(UUID, TEXT, TEXT, INTEGER) TO authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- 6. find_or_create_vendor_category
--    Auth check: calling user must own the vendor account.
--    is_placeholder applied only on INSERT; never updated on existing rows.
--    Trigger (step 3) clears the flag automatically when a VSR is added.
--    Old (UUID, TEXT, TEXT) signature dropped; new 4th arg defaults to false
--    so all existing callers continue to work without change.
-- ═══════════════════════════════════════════════════════════════════════════

DROP FUNCTION IF EXISTS find_or_create_vendor_category(UUID, TEXT, TEXT);

CREATE FUNCTION find_or_create_vendor_category(
  p_vendor_id      UUID,
  p_name           TEXT,
  p_icon_url       TEXT    DEFAULT NULL,
  p_is_placeholder BOOLEAN DEFAULT false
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
  IF NOT EXISTS (
    SELECT 1 FROM vendors WHERE id = p_vendor_id AND auth_user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  v_global_id := find_or_create_vcs_global_category(p_name, p_icon_url);

  SELECT id INTO v_vendor_cat_id
  FROM   vendor_categories
  WHERE  vendor_id = p_vendor_id AND global_category_id = v_global_id;

  IF v_vendor_cat_id IS NULL THEN
    INSERT INTO vendor_categories
      (vendor_id, name, icon_url, global_category_id, is_placeholder)
    SELECT
      p_vendor_id,
      gc.name,
      COALESCE(p_icon_url, gc.icon_url),
      gc.id,
      p_is_placeholder
    FROM   vcs_global_categories gc WHERE gc.id = v_global_id
    ON CONFLICT (vendor_id, global_category_id) DO NOTHING
    RETURNING id INTO v_vendor_cat_id;

    -- Race-condition fallback: another session won the INSERT.
    IF v_vendor_cat_id IS NULL THEN
      SELECT id INTO v_vendor_cat_id
      FROM   vendor_categories
      WHERE  vendor_id = p_vendor_id AND global_category_id = v_global_id;
    END IF;
  END IF;
  -- Row already exists: is_placeholder is intentionally NOT updated here.
  -- trg_clear_category_placeholder clears it when the first VSR is added.

  RETURN QUERY SELECT v_vendor_cat_id;
END;
$$;

GRANT EXECUTE ON FUNCTION find_or_create_vendor_category(UUID, TEXT, TEXT, BOOLEAN) TO authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- 7. get_my_vendor_categories — add is_placeholder to return set.
--    All other logic identical to 20261128000001 Part E2.
-- ═══════════════════════════════════════════════════════════════════════════

DROP FUNCTION IF EXISTS get_my_vendor_categories();

CREATE FUNCTION get_my_vendor_categories()
RETURNS TABLE (
  id                 UUID,
  name               TEXT,
  icon_url           TEXT,
  sort_order         INTEGER,
  global_category_id UUID,
  service_count      BIGINT,
  is_placeholder     BOOLEAN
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
    COUNT(vsr.id) AS service_count,
    vc.is_placeholder
  FROM  vendor_categories     vc
  JOIN  vcs_global_categories gc ON gc.id = vc.global_category_id
  LEFT  JOIN vendor_service_requests vsr
          ON  vsr.vendor_category_id = vc.id
         AND  vsr.vendor_id IN (
                SELECT id FROM vendors WHERE auth_user_id = auth.uid()
              )
         AND  vsr.request_type = 'new_service'
         AND  vsr.status       IN ('pending', 'completed', 'needs_catalog')
         AND  vsr.is_active    = true
  WHERE vc.vendor_id IN (SELECT id FROM vendors WHERE auth_user_id = auth.uid())
  GROUP BY vc.id, gc.name, gc.icon_url, vc.sort_order,
           vc.global_category_id, vc.is_placeholder
  ORDER BY vc.sort_order ASC, gc.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_my_vendor_categories() TO authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- 8. get_vendor_vcs
--    Change: status = 'completed' → status IN ('completed', 'pending_deletion')
--    Change: availability_status <> 'hidden'
--         → (availability_status IS NULL OR availability_status <> 'hidden')
--    All CTEs, JOINs, columns, and GRANTs identical to 20261128000001 Part E5.
-- ═══════════════════════════════════════════════════════════════════════════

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
  node_walk AS (
    SELECT vcn.id AS start_id, vcn.id AS cur_id,
           vcn.parent_id, vcn.global_category_id
    FROM   vendor_catalog_nodes vcn
    WHERE  vcn.vendor_id = p_vendor_id
    UNION ALL
    SELECT nw.start_id, vcn2.id, vcn2.parent_id, vcn2.global_category_id
    FROM   node_walk nw
    JOIN   vendor_catalog_nodes vcn2 ON vcn2.id = nw.parent_id
  ),
  node_root_global AS (
    SELECT DISTINCT ON (start_id) start_id, global_category_id
    FROM   node_walk
    WHERE  parent_id IS NULL
    ORDER  BY start_id
  ),
  target_nodes AS (
    SELECT vcn.id FROM vendor_catalog_nodes vcn
    WHERE  p_category_id IS NOT NULL
      AND  vcn.global_category_id = p_category_id
    UNION ALL
    SELECT vcn2.id FROM vendor_catalog_nodes vcn2
    JOIN   target_nodes tn ON vcn2.parent_id = tn.id
    WHERE  p_category_id IS NOT NULL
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
  FROM  vendor_service_requests vsr
  LEFT  JOIN vendor_catalog_nodes  vcn  ON vcn.id  = vsr.vendor_node_id
  LEFT  JOIN vendor_categories     vc   ON vc.id   = vsr.vendor_category_id
  LEFT  JOIN vcs_global_categories vgc  ON vgc.id  = vc.global_category_id
  LEFT  JOIN node_root_global      nrg  ON nrg.start_id = vsr.vendor_node_id
  LEFT  JOIN vcs_global_categories vgc2 ON vgc2.id = nrg.global_category_id
  JOIN  vendors v ON v.id = vsr.vendor_id
  WHERE vsr.vendor_id    = p_vendor_id
    AND vsr.request_type = 'new_service'
    AND vsr.status       IN ('completed', 'pending_deletion')
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND (vsr.availability_status IS NULL OR vsr.availability_status <> 'hidden')
    AND (
      p_category_id IS NULL
      OR vsr.vendor_category_id IN (
           SELECT id FROM vendor_categories
           WHERE  global_category_id = p_category_id
         )
      OR vsr.vendor_node_id IN (SELECT id FROM target_nodes)
    )
  ORDER BY COALESCE(vgc.name, vgc2.name) ASC NULLS LAST, vsr.service_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vendor_vcs(UUID, UUID) TO anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- 9. get_vcs_categories
--    Change: status = 'completed' → IN ('completed', 'pending_deletion') (both arms)
--    Change: add NULL-safe hidden exclusion to both arms of vendor_services CTE.
--    All other logic identical to 20261128000001 Part F1.
-- ═══════════════════════════════════════════════════════════════════════════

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
    FROM   vendor_catalog_nodes vcn
    WHERE  vcn.global_category_id IS NOT NULL AND vcn.parent_id IS NULL
    UNION ALL
    SELECT vcn2.id, nc.global_category_id
    FROM   vendor_catalog_nodes vcn2
    JOIN   node_children nc ON vcn2.parent_id = nc.id
  ),
  vendor_services AS (
    SELECT vc.global_category_id, vsr.vendor_id
    FROM   vendor_categories vc
    JOIN   vendor_service_requests vsr ON vsr.vendor_category_id = vc.id
    JOIN   vendors v ON v.id = vsr.vendor_id
    WHERE  vsr.request_type = 'new_service'
      AND  vsr.status       IN ('completed', 'pending_deletion')
      AND  vsr.is_active    = true
      AND  v.is_active      = true
      AND  (vsr.availability_status IS NULL OR vsr.availability_status <> 'hidden')
    UNION
    SELECT nc.global_category_id, vsr.vendor_id
    FROM   node_children nc
    JOIN   vendor_service_requests vsr ON vsr.vendor_node_id = nc.id
    JOIN   vendors v ON v.id = vsr.vendor_id
    WHERE  vsr.request_type = 'new_service'
      AND  vsr.status       IN ('completed', 'pending_deletion')
      AND  vsr.is_active    = true
      AND  v.is_active      = true
      AND  (vsr.availability_status IS NULL OR vsr.availability_status <> 'hidden')
  )
  SELECT
    gc.id,
    gc.name,
    NULL::TEXT  AS slug,
    NULL::TEXT  AS icon_key,
    gc.icon_url AS image_url,
    gc.sort_order,
    COUNT(DISTINCT vs.vendor_id) AS vendor_count
  FROM  vcs_global_categories gc
  JOIN  vendor_services vs ON vs.global_category_id = gc.id
  GROUP BY gc.id, gc.name, gc.icon_url, gc.sort_order
  ORDER BY gc.sort_order ASC,
           COUNT(DISTINCT vs.vendor_id) DESC,
           gc.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_categories() TO anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- 10. get_vcs_vendors
--     Change: status = 'completed' → IN ('completed', 'pending_deletion')
--     Change: add NULL-safe hidden exclusion.
--     All other logic (geo radius, matching_nodes CTE, GRANTs) identical to
--     20261128000001 Part F2.
-- ═══════════════════════════════════════════════════════════════════════════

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
    WHERE  p_category_id IS NOT NULL
      AND  vcn.global_category_id = p_category_id
    UNION ALL
    SELECT vcn2.id FROM vendor_catalog_nodes vcn2
    JOIN   matching_nodes mn ON vcn2.parent_id = mn.id
  )
  SELECT
    v.id,
    v.business_name,
    v.rating::NUMERIC         AS rating,
    v.profile_image_url,
    v.is_online,
    COUNT(DISTINCT vsr.id)    AS service_count
  FROM  vendors v
  JOIN  vendor_service_requests vsr ON vsr.vendor_id = v.id
  WHERE vsr.request_type = 'new_service'
    AND vsr.status       IN ('completed', 'pending_deletion')
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND (vsr.availability_status IS NULL OR vsr.availability_status <> 'hidden')
    AND (
      p_category_id IS NULL
      OR vsr.vendor_category_id IN (
           SELECT id FROM vendor_categories
           WHERE  global_category_id = p_category_id
         )
      OR vsr.vendor_node_id IN (SELECT id FROM matching_nodes)
    )
    AND (
      p_lat IS NULL
      OR p_lng IS NULL
      OR EXISTS (
        SELECT 1
        FROM   vendor_serving_area_assignments vsaa
        JOIN   vendor_serving_areas vsa ON vsa.id = vsaa.serving_area_id
        WHERE  vsaa.vendor_id = v.id
          AND  vsa.is_active  = true
          AND  (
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
