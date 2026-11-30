-- DODO clone services now require admin approval before going live.
-- clone_dodo_service_to_vendor inserts status='pending', is_active=false.
-- Admin approves/rejects per vendor+category group via two new RPCs.
-- get_pending_dodo_clone_groups() returns grouped rows for the admin panel.

-- ── 1. clone_dodo_service_to_vendor — pending by default ─────────────────────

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
    AND  status                 NOT IN ('deleted', 'rejected')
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
    'pending',
    false,
    p_catalog_node_id,
    p_vendor_category_id
  )
  RETURNING id INTO v_new_id;

  RETURN v_new_id;
END;
$$;

GRANT EXECUTE ON FUNCTION clone_dodo_service_to_vendor(UUID, UUID, UUID) TO authenticated;

-- ── 2. get_pending_dodo_clone_groups — admin grouped view ─────────────────────

CREATE OR REPLACE FUNCTION get_pending_dodo_clone_groups()
RETURNS TABLE (
  vendor_id          UUID,
  vendor_name        TEXT,
  vendor_category_id UUID,
  category_name      TEXT,
  service_count      BIGINT,
  service_names      TEXT[],
  submitted_at       TIMESTAMPTZ
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    vsr.vendor_id,
    COALESCE(NULLIF(TRIM(v.business_name), ''), 'Unnamed Vendor') AS vendor_name,
    vsr.vendor_category_id,
    vc.name                                                        AS category_name,
    COUNT(vsr.id)                                                  AS service_count,
    ARRAY_AGG(vsr.service_name ORDER BY vsr.service_name)         AS service_names,
    MIN(vsr.created_at)                                            AS submitted_at
  FROM vendor_service_requests vsr
  JOIN vendors v ON v.id = vsr.vendor_id
  LEFT JOIN vendor_categories vc ON vc.id = vsr.vendor_category_id
  WHERE vsr.source_catalog_node_id IS NOT NULL
    AND vsr.request_type = 'new_service'
    AND vsr.status       = 'pending'
  GROUP BY vsr.vendor_id, v.business_name, vsr.vendor_category_id, vc.name
  ORDER BY MIN(vsr.created_at) ASC;
$$;

GRANT EXECUTE ON FUNCTION get_pending_dodo_clone_groups() TO authenticated;

-- ── 3. approve_dodo_clone_category ────────────────────────────────────────────

CREATE OR REPLACE FUNCTION approve_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM fn_assert_active_admin();

  UPDATE vendor_service_requests
  SET    status     = 'completed',
         is_active  = true,
         updated_at = NOW()
  WHERE  vendor_id              = p_vendor_id
    AND  (vendor_category_id    = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 = 'pending';
END;
$$;

GRANT EXECUTE ON FUNCTION approve_dodo_clone_category(UUID, UUID) TO authenticated;

-- ── 4. reject_dodo_clone_category ─────────────────────────────────────────────

CREATE OR REPLACE FUNCTION reject_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID,
  p_reason             TEXT DEFAULT ''
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM fn_assert_active_admin();

  UPDATE vendor_service_requests
  SET    status           = 'rejected',
         rejection_reason = NULLIF(TRIM(p_reason), ''),
         updated_at       = NOW()
  WHERE  vendor_id              = p_vendor_id
    AND  (vendor_category_id    = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 = 'pending';
END;
$$;

GRANT EXECUTE ON FUNCTION reject_dodo_clone_category(UUID, UUID, TEXT) TO authenticated;
