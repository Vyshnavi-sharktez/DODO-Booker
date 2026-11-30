-- Allow DODO clone trees to be extended with vendor-owned sub-categories.
--
-- A vendor_catalog_node with catalog_parent_id set means it lives under a
-- DODO catalog_node in the vendor's copy of the catalog tree.
-- Services placed under such a node use vendor_node_id (not source_catalog_node_id).
--
-- Changes:
--   1. catalog_parent_id column on vendor_catalog_nodes
--   2. get_vendor_catalog_tree returns catalog_parent_id
--   3. upsert_vendor_catalog_node accepts p_catalog_parent_id

-- ── 1. catalog_parent_id on vendor_catalog_nodes ──────────────────────────────

ALTER TABLE vendor_catalog_nodes
  ADD COLUMN IF NOT EXISTS catalog_parent_id UUID
    REFERENCES catalog_nodes(id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS idx_vcn_catalog_parent
  ON vendor_catalog_nodes(catalog_parent_id)
  WHERE catalog_parent_id IS NOT NULL;

-- ── 2. Updated get_vendor_catalog_tree ────────────────────────────────────────

DROP FUNCTION IF EXISTS get_vendor_catalog_tree(UUID);

CREATE OR REPLACE FUNCTION get_vendor_catalog_tree(p_vendor_id UUID)
RETURNS TABLE (
  id                UUID,
  name              TEXT,
  parent_id         UUID,
  catalog_parent_id UUID,
  sort_order        INTEGER,
  service_count     BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    vcn.id,
    vcn.name,
    vcn.parent_id,
    vcn.catalog_parent_id,
    vcn.sort_order,
    COUNT(vsr.id) AS service_count
  FROM vendor_catalog_nodes vcn
  LEFT JOIN vendor_service_requests vsr
    ON  vsr.vendor_node_id = vcn.id
    AND vsr.request_type   = 'new_service'
    AND vsr.status         IN ('completed', 'pending')
  WHERE vcn.vendor_id = p_vendor_id
  GROUP BY vcn.id, vcn.name, vcn.parent_id, vcn.catalog_parent_id, vcn.sort_order
  ORDER BY vcn.sort_order ASC, vcn.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vendor_catalog_tree(UUID) TO authenticated, anon;

-- ── 3. upsert_vendor_catalog_node with catalog_parent_id ─────────────────────

DROP FUNCTION IF EXISTS upsert_vendor_catalog_node(UUID, TEXT, UUID, UUID);

CREATE OR REPLACE FUNCTION upsert_vendor_catalog_node(
  p_vendor_id         UUID,
  p_name              TEXT,
  p_parent_id         UUID DEFAULT NULL,
  p_id                UUID DEFAULT NULL,
  p_catalog_parent_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_id UUID;
BEGIN
  IF p_id IS NOT NULL THEN
    UPDATE vendor_catalog_nodes
    SET    name = trim(p_name)
    WHERE  id = p_id AND vendor_id = p_vendor_id
    RETURNING id INTO v_id;
  ELSE
    INSERT INTO vendor_catalog_nodes
      (vendor_id, name, parent_id, catalog_parent_id)
    VALUES
      (p_vendor_id, trim(p_name), p_parent_id, p_catalog_parent_id)
    RETURNING id INTO v_id;
  END IF;
  RETURN v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION upsert_vendor_catalog_node(UUID, TEXT, UUID, UUID, UUID) TO authenticated;
