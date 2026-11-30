-- find_or_create_vendor_category: returns existing category ID (case-insensitive
-- name match) or creates a new one. Used when cloning DODO services so cloned
-- services land in the correct category instead of Uncategorized.
--
-- Also updates clone_dodo_service_to_vendor to accept an optional
-- p_vendor_category_id so the category is set at insert time.

-- ── 1. find_or_create_vendor_category ────────────────────────────────────────

CREATE OR REPLACE FUNCTION find_or_create_vendor_category(
  p_vendor_id UUID,
  p_name      TEXT
)
RETURNS TABLE (category_id UUID)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id UUID;
BEGIN
  SELECT id INTO v_id
  FROM   vendor_categories
  WHERE  vendor_id    = p_vendor_id
    AND  lower(name) = lower(p_name)
  LIMIT  1;

  IF v_id IS NULL THEN
    INSERT INTO vendor_categories (vendor_id, name)
    VALUES (p_vendor_id, p_name)
    ON CONFLICT (vendor_id, name) DO UPDATE SET name = EXCLUDED.name
    RETURNING id INTO v_id;
  END IF;

  RETURN QUERY SELECT v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION find_or_create_vendor_category(UUID, TEXT) TO authenticated;

-- ── 2. clone_dodo_service_to_vendor — add p_vendor_category_id param ─────────

CREATE OR REPLACE FUNCTION clone_dodo_service_to_vendor(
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
  v_existing_id UUID;
  v_new_id      UUID;
  v_name        TEXT;
  v_description TEXT;
  v_image_url   TEXT;
  v_base_price  NUMERIC;
  v_included    JSONB;
  v_excluded    JSONB;
  v_bap         JSONB;
  v_warranty    BOOLEAN;
  v_wdays       INT;
  v_wcovers     TEXT;
  v_wexcl       TEXT;
BEGIN
  SELECT id INTO v_existing_id
  FROM   vendor_service_requests
  WHERE  vendor_id              = p_vendor_id
    AND  source_catalog_node_id = p_catalog_node_id
    AND  request_type           = 'new_service'
    AND  status                 != 'deleted'
  LIMIT  1;

  IF v_existing_id IS NOT NULL THEN
    RETURN v_existing_id;
  END IF;

  SELECT
    name, description, image_url, base_price,
    included_items, excluded_items, before_after_pairs,
    warranty_enabled, warranty_days, warranty_covers, warranty_exclusions
  INTO
    v_name, v_description, v_image_url, v_base_price,
    v_included, v_excluded, v_bap,
    v_warranty, v_wdays, v_wcovers, v_wexcl
  FROM catalog_nodes
  WHERE id          = p_catalog_node_id
    AND is_active   = true
    AND is_bookable = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Catalog node % not found or not bookable', p_catalog_node_id;
  END IF;

  INSERT INTO vendor_service_requests (
    vendor_id,
    service_name,
    description,
    price,
    active_price,
    image_url,
    included_items,
    excluded_items,
    before_after_pairs,
    warranty_enabled,
    warranty_days,
    warranty_covers,
    warranty_exclusions,
    pricing_type,
    request_type,
    status,
    is_active,
    source_catalog_node_id,
    vendor_category_id
  )
  VALUES (
    p_vendor_id,
    v_name,
    v_description,
    v_base_price,
    v_base_price,
    v_image_url,
    COALESCE(v_included, '[]'::jsonb),
    COALESCE(v_excluded, '[]'::jsonb),
    COALESCE(v_bap,      '[]'::jsonb),
    COALESCE(v_warranty, false),
    v_wdays,
    v_wcovers,
    v_wexcl,
    'fixed',
    'new_service',
    'completed',
    true,
    p_catalog_node_id,
    p_vendor_category_id
  )
  RETURNING id INTO v_new_id;

  RETURN v_new_id;
END;
$$;

GRANT EXECUTE ON FUNCTION clone_dodo_service_to_vendor(UUID, UUID, UUID) TO authenticated;
