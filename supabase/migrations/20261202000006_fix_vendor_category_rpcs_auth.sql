-- Fix: admin_create/update/check/reassign/delete_vendor_category auth guard
--
-- All 5 RPCs used `admin_users.id = auth.uid()` but admin_users.id is the
-- surrogate PK. The correct column is auth_user_id.
-- ─────────────────────────────────────────────────────────────────────────────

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
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE auth_user_id = auth.uid()) THEN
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
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE auth_user_id = auth.uid()) THEN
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
END;
$$;

GRANT EXECUTE ON FUNCTION admin_update_vendor_category(UUID, TEXT, TEXT, INTEGER) TO authenticated;

-- ── G4. admin_check_vendor_category_deps ─────────────────────────────────────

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
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE auth_user_id = auth.uid()) THEN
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
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE auth_user_id = auth.uid()) THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF p_from_id = p_to_id THEN
    RAISE EXCEPTION 'Source and target categories must differ';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM vcs_global_categories WHERE id = p_to_id) THEN
    RAISE EXCEPTION 'Target category % not found', p_to_id;
  END IF;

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

  UPDATE vendor_service_requests
  SET vendor_category_id = vc_to.id
  FROM vendor_categories vc_from,
       vendor_categories vc_to
  WHERE vendor_service_requests.vendor_category_id = vc_from.id
    AND vc_from.global_category_id = p_from_id
    AND vc_to.vendor_id          = vendor_service_requests.vendor_id
    AND vc_to.global_category_id = p_to_id;

  GET DIAGNOSTICS v_count = ROW_COUNT;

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
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE auth_user_id = auth.uid()) THEN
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

  UPDATE vendor_service_requests
  SET vendor_category_id = NULL
  FROM vendor_categories vc
  WHERE vendor_service_requests.vendor_category_id = vc.id
    AND vc.global_category_id = p_id;

  DELETE FROM vcs_global_categories WHERE id = p_id;

  IF NOT FOUND THEN RAISE EXCEPTION 'Category % not found', p_id; END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION admin_delete_vendor_category(UUID) TO authenticated;
