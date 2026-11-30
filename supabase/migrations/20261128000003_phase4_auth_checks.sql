-- Phase 4: auth.uid() ownership enforcement on three SECURITY DEFINER mutation RPCs
-- that validated vendor_id but did not verify the calling user owns that vendor.
-- ─────────────────────────────────────────────────────────────────────────────

-- ═══════════════════════════════════════════════════════════════════════════
-- 1. clone_dodo_service_to_vendor — add auth check (body otherwise identical to 20261123000008)
-- ═══════════════════════════════════════════════════════════════════════════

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
  IF NOT EXISTS (
    SELECT 1 FROM vendors WHERE id = p_vendor_id AND auth_user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT id INTO v_existing_id
  FROM   vendor_service_requests
  WHERE  vendor_id              = p_vendor_id
    AND  source_catalog_node_id = p_catalog_node_id
    AND  request_type           = 'new_service'
    AND  status                 != 'deleted'
  LIMIT  1;

  IF v_existing_id IS NOT NULL THEN RETURN v_existing_id; END IF;

  SELECT name, description, image_url, base_price,
         included_items, excluded_items, before_after_pairs,
         warranty_enabled, warranty_days, warranty_covers, warranty_exclusions
  INTO   v_name, v_description, v_image_url, v_base_price,
         v_included, v_excluded, v_bap,
         v_warranty, v_wdays, v_wcovers, v_wexcl
  FROM   catalog_nodes
  WHERE  id = p_catalog_node_id AND is_active = true AND is_bookable = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Catalog node % not found or not bookable', p_catalog_node_id;
  END IF;

  INSERT INTO vendor_service_requests (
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
    'fixed', 'new_service', 'completed', true,
    p_catalog_node_id, p_vendor_category_id
  )
  RETURNING id INTO v_new_id;

  RETURN v_new_id;
END;
$$;

GRANT EXECUTE ON FUNCTION clone_dodo_service_to_vendor(UUID, UUID, UUID) TO authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- 2. delete_vendor_catalog_node — add auth check (body otherwise identical to 20261126000008)
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION delete_vendor_catalog_node(
  p_vendor_id UUID,
  p_node_id   UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_node_name   TEXT;
  v_is_root     BOOLEAN;
  v_vendor_name TEXT;
  v_svc_count   INT;
  v_node_ids    UUID[];
  v_svc_ids     UUID[];
  v_title       TEXT;
  v_message     TEXT;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM vendors WHERE id = p_vendor_id AND auth_user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT name, (parent_id IS NULL)
  INTO   v_node_name, v_is_root
  FROM   vendor_catalog_nodes
  WHERE  id = p_node_id AND vendor_id = p_vendor_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Node not found or not owned by this vendor' USING ERRCODE = 'P0002';
  END IF;

  WITH RECURSIVE descendants AS (
    SELECT id FROM vendor_catalog_nodes
    WHERE  id = p_node_id AND vendor_id = p_vendor_id
    UNION ALL
    SELECT vcn.id FROM vendor_catalog_nodes vcn
    JOIN   descendants d ON vcn.parent_id = d.id
    WHERE  vcn.vendor_id = p_vendor_id
  )
  SELECT ARRAY(SELECT id FROM descendants) INTO v_node_ids;

  SELECT ARRAY(
    SELECT id FROM vendor_service_requests
    WHERE  vendor_node_id = ANY(v_node_ids)
      AND  vendor_id      = p_vendor_id
      AND  request_type   = 'new_service'
  ) INTO v_svc_ids;

  SELECT COUNT(*)::INT INTO v_svc_count
  FROM   vendor_service_requests
  WHERE  vendor_node_id = ANY(v_node_ids)
    AND  vendor_id      = p_vendor_id
    AND  request_type   = 'new_service'
    AND  status NOT IN ('deleted', 'rejected');

  IF array_length(v_svc_ids, 1) > 0 THEN
    DELETE FROM vendor_service_requests
    WHERE  parent_request_id = ANY(v_svc_ids) AND vendor_id = p_vendor_id;
  END IF;

  DELETE FROM vendor_service_requests
  WHERE  vendor_node_id = ANY(v_node_ids) AND vendor_id = p_vendor_id;

  DELETE FROM vendor_catalog_nodes
  WHERE  id = p_node_id AND vendor_id = p_vendor_id;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name FROM vendors WHERE id = p_vendor_id;

  v_title   := CASE WHEN v_is_root THEN 'Root Category Deleted' ELSE 'Subcategory Deleted' END;
  v_message := v_vendor_name
    || CASE WHEN v_is_root THEN ' deleted root category "' ELSE ' deleted subcategory "' END
    || v_node_name || '"'
    || CASE WHEN v_svc_count > 0
            THEN ', including ' || v_svc_count
                 || ' service' || CASE WHEN v_svc_count = 1 THEN '' ELSE 's' END
            ELSE '' END
    || '.';

  INSERT INTO notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES ('admin', NULL, v_title, v_message,
    'vcs_deletion', 'vendor_catalog_node', p_node_id, FALSE, NOW());
END;
$$;

GRANT EXECUTE ON FUNCTION delete_vendor_catalog_node(UUID, UUID) TO authenticated, anon;

-- ═══════════════════════════════════════════════════════════════════════════
-- 3. delete_vendor_service_request — add auth check (body otherwise identical to 20261126000008)
-- ═══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION delete_vendor_service_request(
  p_request_id UUID,
  p_vendor_id  UUID
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count       INT;
  v_svc_name    TEXT;
  v_vendor_name TEXT;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM vendors WHERE id = p_vendor_id AND auth_user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT service_name INTO v_svc_name
  FROM   vendor_service_requests
  WHERE  id = p_request_id AND vendor_id = p_vendor_id AND status = 'pending';

  DELETE FROM vendor_service_requests
  WHERE  id = p_request_id AND vendor_id = p_vendor_id AND status = 'pending';

  GET DIAGNOSTICS v_count = ROW_COUNT;

  IF v_count = 0 THEN
    RAISE EXCEPTION 'No pending request found for this vendor' USING ERRCODE = 'P0002';
  END IF;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name FROM vendors WHERE id = p_vendor_id;

  INSERT INTO notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES ('admin', NULL,
    'Service Deleted',
    v_vendor_name || ' deleted service "' || COALESCE(v_svc_name, 'Unknown') || '".',
    'vcs_deletion', 'vendor_service_request', p_request_id, FALSE, NOW());
END;
$$;

GRANT EXECUTE ON FUNCTION delete_vendor_service_request(UUID, UUID) TO anon, authenticated;
