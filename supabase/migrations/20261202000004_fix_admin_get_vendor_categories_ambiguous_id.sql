-- Fix: admin_get_vendor_categories() — ambiguous column reference "id"
--
-- RETURNS TABLE (id UUID, ...) causes PL/pgSQL to declare an implicit OUT
-- variable named "id", making `WHERE id = auth.uid()` on admin_users
-- ambiguous (error 42702). Fix by qualifying as admin_users.id.
-- ─────────────────────────────────────────────────────────────────────────────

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
  IF NOT EXISTS (SELECT 1 FROM admin_users WHERE admin_users.id = auth.uid()) THEN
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
