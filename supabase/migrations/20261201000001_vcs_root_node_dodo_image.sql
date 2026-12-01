-- =============================================================================
-- Migration: 20261201000001_vcs_root_node_dodo_image.sql
-- Purpose:
--   Ensure VCS root categories added from Available Services (DODO catalog)
--   inherit the DODO catalog root node's image just like subcategories and
--   cloned products:
--   1. get_catalog_tree_for_vendor: fall back to mobile_image_url when
--      image_url is empty so root nodes always expose their catalog image.
--   2. find_or_create_vcs_global_category: backfill icon_url when an existing
--      global category has no image yet (never overwriting custom admin icons).
--   3. find_or_create_vendor_category: backfill vendor_categories.icon_url
--      from p_icon_url / vcs_global_categories.icon_url when empty.
--   4. clone_dodo_service_to_vendor: resolve the DODO catalog root node's
--      image_url from p_catalog_node_id and backfill vcs_global_categories and
--      vendor_categories icon_url when empty.
--   5. One-time backfill for existing VCS root categories cloned from DODO.
-- =============================================================================

-- ── 1. get_catalog_tree_for_vendor ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_catalog_tree_for_vendor()
RETURNS TABLE (
  id                  UUID,
  name                TEXT,
  parent_id           UUID,
  is_bookable         BOOLEAN,
  base_price          NUMERIC,
  description         TEXT,
  image_url           TEXT,
  sort_order          INTEGER,
  included_items      JSONB,
  excluded_items      JSONB,
  before_after_pairs  JSONB,
  warranty_enabled    BOOLEAN,
  warranty_days       INT,
  warranty_covers     TEXT,
  warranty_exclusions TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    n.id,
    n.name,
    (SELECT r.parent_id
     FROM   public.catalog_node_relationships r
     WHERE  r.child_id = n.id
     ORDER  BY r.sort_order ASC, r.created_at ASC
     LIMIT  1) AS parent_id,
    n.is_bookable,
    n.base_price,
    n.description,
    COALESCE(NULLIF(TRIM(n.image_url), ''), NULLIF(TRIM(n.mobile_image_url), '')) AS image_url,
    n.sort_order,
    n.included_items,
    n.excluded_items,
    n.before_after_pairs,
    n.warranty_enabled,
    n.warranty_days,
    n.warranty_covers,
    n.warranty_exclusions
  FROM   public.catalog_nodes n
  WHERE  n.is_active = true
  ORDER  BY n.sort_order ASC NULLS LAST, n.name ASC;
$$;

GRANT EXECUTE ON FUNCTION public.get_catalog_tree_for_vendor() TO authenticated, anon;

-- ── 2. find_or_create_vcs_global_category ────────────────────────────────────
CREATE OR REPLACE FUNCTION public.find_or_create_vcs_global_category(
  p_name     TEXT,
  p_icon_url TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id       UUID;
  v_icon_url TEXT := NULLIF(TRIM(p_icon_url), '');
BEGIN
  SELECT id INTO v_id
  FROM public.vcs_global_categories
  WHERE LOWER(TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g')))
      = LOWER(TRIM(REGEXP_REPLACE(p_name, '\s+', ' ', 'g')));

  IF v_id IS NULL THEN
    INSERT INTO public.vcs_global_categories (name, icon_url)
    VALUES (TRIM(p_name), v_icon_url)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_id;

    -- Race condition: another session won the insert, re-read.
    IF v_id IS NULL THEN
      SELECT id INTO v_id
      FROM public.vcs_global_categories
      WHERE LOWER(TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g')))
          = LOWER(TRIM(REGEXP_REPLACE(p_name, '\s+', ' ', 'g')));
    END IF;
  END IF;

  -- Backfill icon_url if missing (never overwrite an existing custom image).
  IF v_id IS NOT NULL AND v_icon_url IS NOT NULL THEN
    UPDATE public.vcs_global_categories
    SET    icon_url = v_icon_url
    WHERE  id = v_id
      AND  NULLIF(TRIM(icon_url), '') IS NULL;
  END IF;

  RETURN v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.find_or_create_vcs_global_category(TEXT, TEXT) TO authenticated;

-- ── 3. find_or_create_vendor_category ────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.find_or_create_vendor_category(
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
  v_icon_url      TEXT := NULLIF(TRIM(p_icon_url), '');
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  v_global_id := public.find_or_create_vcs_global_category(p_name, v_icon_url);

  SELECT id INTO v_vendor_cat_id
  FROM   public.vendor_categories
  WHERE  vendor_id = p_vendor_id AND global_category_id = v_global_id;

  IF v_vendor_cat_id IS NULL THEN
    INSERT INTO public.vendor_categories
      (vendor_id, name, icon_url, global_category_id, is_placeholder)
    SELECT
      p_vendor_id,
      gc.name,
      COALESCE(v_icon_url, gc.icon_url),
      gc.id,
      p_is_placeholder
    FROM   public.vcs_global_categories gc WHERE gc.id = v_global_id
    ON CONFLICT (vendor_id, global_category_id) DO NOTHING
    RETURNING id INTO v_vendor_cat_id;

    IF v_vendor_cat_id IS NULL THEN
      SELECT id INTO v_vendor_cat_id
      FROM   public.vendor_categories
      WHERE  vendor_id = p_vendor_id AND global_category_id = v_global_id;
    END IF;
  END IF;

  IF v_vendor_cat_id IS NOT NULL THEN
    UPDATE public.vendor_categories vc
    SET    icon_url = COALESCE(v_icon_url, gc.icon_url)
    FROM   public.vcs_global_categories gc
    WHERE  vc.id = v_vendor_cat_id
      AND  gc.id = vc.global_category_id
      AND  NULLIF(TRIM(vc.icon_url), '') IS NULL
      AND  COALESCE(v_icon_url, gc.icon_url) IS NOT NULL;
  END IF;

  RETURN QUERY SELECT v_vendor_cat_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.find_or_create_vendor_category(UUID, TEXT, TEXT, BOOLEAN) TO authenticated;

-- ── 4. clone_dodo_service_to_vendor ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.clone_dodo_service_to_vendor(
  p_vendor_id          UUID,
  p_catalog_node_id    UUID,
  p_vendor_category_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_existing_id    UUID;
  v_new_id         UUID;
  v_name           TEXT;
  v_description    TEXT;
  v_image_url      TEXT;
  v_root_image_url TEXT;
  v_base_price     NUMERIC;
  v_included       JSONB;
  v_excluded       JSONB;
  v_bap            JSONB;
  v_warranty       BOOLEAN;
  v_wdays          INT;
  v_wcovers        TEXT;
  v_wexcl          TEXT;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  -- Resolve the DODO catalog root node's image and backfill the VCS root
  -- category (global + vendor) whenever it does not yet have an icon_url.
  IF p_vendor_category_id IS NOT NULL THEN
    WITH RECURSIVE
    canonical_parent AS (
      SELECT DISTINCT ON (child_id) child_id, parent_id
      FROM   public.catalog_node_relationships
      ORDER  BY child_id, sort_order ASC, created_at ASC
    ),
    anc(node_id, depth, visited) AS (
      SELECT p_catalog_node_id, 0, ARRAY[p_catalog_node_id]
      UNION ALL
      SELECT cp.parent_id, a.depth + 1, a.visited || cp.parent_id
      FROM   anc a
      JOIN   canonical_parent cp ON cp.child_id = a.node_id
      WHERE  a.depth < 20
        AND  cp.parent_id IS NOT NULL
        AND  NOT (cp.parent_id = ANY(a.visited))
    )
    SELECT COALESCE(NULLIF(TRIM(cn.image_url), ''), NULLIF(TRIM(cn.mobile_image_url), ''))
    INTO   v_root_image_url
    FROM   anc a
    JOIN   public.catalog_nodes cn ON cn.id = a.node_id
    ORDER  BY a.depth DESC
    LIMIT  1;

    IF v_root_image_url IS NOT NULL THEN
      UPDATE public.vcs_global_categories gc
      SET    icon_url = v_root_image_url
      FROM   public.vendor_categories vc
      WHERE  vc.id = p_vendor_category_id
        AND  gc.id = vc.global_category_id
        AND  NULLIF(TRIM(gc.icon_url), '') IS NULL;

      UPDATE public.vendor_categories
      SET    icon_url = v_root_image_url
      WHERE  id = p_vendor_category_id
        AND  NULLIF(TRIM(icon_url), '') IS NULL;
    END IF;
  END IF;

  SELECT id INTO v_existing_id
  FROM   public.vendor_service_requests
  WHERE  vendor_id              = p_vendor_id
    AND  source_catalog_node_id = p_catalog_node_id
    AND  request_type           = 'new_service'
    AND  status                 NOT IN ('deleted', 'rejected')
  LIMIT  1;

  IF v_existing_id IS NOT NULL THEN RETURN v_existing_id; END IF;

  SELECT name, description, image_url, base_price,
         included_items, excluded_items, before_after_pairs,
         warranty_enabled, warranty_days, warranty_covers, warranty_exclusions
  INTO   v_name, v_description, v_image_url, v_base_price,
         v_included, v_excluded, v_bap,
         v_warranty, v_wdays, v_wcovers, v_wexcl
  FROM   public.catalog_nodes
  WHERE  id = p_catalog_node_id AND is_active = true AND is_bookable = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Catalog node % not found or not bookable', p_catalog_node_id;
  END IF;

  -- Always insert as 'pending' (is_active = false) so vendor-added services
  -- require Admin approval in Service Requests before going live.
  INSERT INTO public.vendor_service_requests (
    vendor_id, service_name, description, price, active_price,
    image_url, included_items, excluded_items, before_after_pairs,
    warranty_enabled, warranty_days, warranty_covers, warranty_exclusions,
    pricing_type, request_type, status, is_active,
    source_catalog_node_id, vendor_category_id
  ) VALUES (
    p_vendor_id, v_name, v_description, v_base_price, v_base_price,
    v_image_url,
    COALESCE(v_included, '[]'::jsonb),
    COALESCE(v_excluded, '[]'::jsonb),
    COALESCE(v_bap,      '[]'::jsonb),
    COALESCE(v_warranty, false),
    v_wdays, v_wcovers, v_wexcl,
    'fixed', 'new_service', 'pending', false,
    p_catalog_node_id, p_vendor_category_id
  )
  RETURNING id INTO v_new_id;

  RETURN v_new_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.clone_dodo_service_to_vendor(UUID, UUID, UUID) TO authenticated;

-- ── 5. One-time backfill for existing VCS root categories from DODO catalog ──
WITH RECURSIVE
canonical_parent AS (
  SELECT DISTINCT ON (child_id) child_id, parent_id
  FROM   public.catalog_node_relationships
  ORDER  BY child_id, sort_order ASC, created_at ASC
),
anc(source_id, node_id, depth, visited) AS (
  SELECT DISTINCT
    vsr.source_catalog_node_id,
    vsr.source_catalog_node_id,
    0,
    ARRAY[vsr.source_catalog_node_id]
  FROM  public.vendor_service_requests vsr
  WHERE vsr.source_catalog_node_id IS NOT NULL
    AND vsr.vendor_category_id     IS NOT NULL
    AND vsr.request_type           = 'new_service'
    AND vsr.status                 NOT IN ('deleted', 'rejected')
  UNION ALL
  SELECT a.source_id, cp.parent_id, a.depth + 1, a.visited || cp.parent_id
  FROM   anc a
  JOIN   canonical_parent cp ON cp.child_id = a.node_id
  WHERE  a.depth < 20
    AND  cp.parent_id IS NOT NULL
    AND  NOT (cp.parent_id = ANY(a.visited))
),
source_root AS (
  SELECT DISTINCT ON (a.source_id)
    a.source_id,
    COALESCE(NULLIF(TRIM(cn.image_url), ''), NULLIF(TRIM(cn.mobile_image_url), '')) AS root_image_url
  FROM  anc a
  JOIN  public.catalog_nodes cn ON cn.id = a.node_id
  ORDER BY a.source_id, a.depth DESC
),
global_images AS (
  SELECT DISTINCT ON (vc.global_category_id)
    vc.global_category_id,
    sr.root_image_url
  FROM  public.vendor_service_requests vsr
  JOIN  public.vendor_categories vc ON vc.id = vsr.vendor_category_id
  JOIN  source_root sr ON sr.source_id = vsr.source_catalog_node_id
  WHERE vsr.request_type = 'new_service'
    AND vsr.status       NOT IN ('deleted', 'rejected')
    AND sr.root_image_url IS NOT NULL
  ORDER BY vc.global_category_id, vsr.created_at DESC
)
UPDATE public.vcs_global_categories gc
SET    icon_url = gi.root_image_url
FROM   global_images gi
WHERE  gc.id = gi.global_category_id
  AND  NULLIF(TRIM(gc.icon_url), '') IS NULL;

UPDATE public.vendor_categories vc
SET    icon_url = gc.icon_url
FROM   public.vcs_global_categories gc
WHERE  gc.id = vc.global_category_id
  AND  NULLIF(TRIM(vc.icon_url), '') IS NULL
  AND  NULLIF(TRIM(gc.icon_url), '') IS NOT NULL;
