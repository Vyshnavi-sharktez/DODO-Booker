-- Broader version of get_pending_dodo_clone_groups that returns all statuses.
-- p_status = NULL returns all; pass 'pending'/'completed'/'rejected' to filter.
CREATE OR REPLACE FUNCTION get_dodo_clone_groups(
  p_status TEXT DEFAULT NULL
)
RETURNS TABLE (
  vendor_id        UUID,
  vendor_name      TEXT,
  vendor_category_id UUID,
  category_name    TEXT,
  service_count    INT,
  service_names    TEXT[],
  submitted_at     TIMESTAMPTZ,
  status           TEXT
)
LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT
    vsr.vendor_id,
    v.business_name                                              AS vendor_name,
    vsr.vendor_category_id,
    vc.name                                                      AS category_name,
    COUNT(*)::INT                                                AS service_count,
    ARRAY_AGG(vsr.service_name ORDER BY vsr.created_at)         AS service_names,
    MIN(vsr.created_at)                                         AS submitted_at,
    vsr.status
  FROM vendor_service_requests vsr
  JOIN vendors          v  ON v.id  = vsr.vendor_id
  JOIN vendor_categories vc ON vc.id = vsr.vendor_category_id
  WHERE vsr.source_catalog_node_id IS NOT NULL
    AND vsr.request_type = 'new_service'
    AND vsr.status != 'deleted'
    AND (p_status IS NULL OR vsr.status = p_status)
  GROUP BY vsr.vendor_id, v.business_name, vsr.vendor_category_id, vc.name, vsr.status
  ORDER BY MIN(vsr.created_at) DESC;
$$;
