-- Shared root categories: extend get_vendor_catalog_tree to include
-- root nodes owned by other vendors that this vendor's hierarchy references.
-- Adds is_shared BOOLEAN so Flutter can distinguish own vs shared nodes.
--
-- A shared root is included if vendor B has EITHER:
--   (a) a service (vendor_service_requests) directly under it, OR
--   (b) their own child node (vendor_catalog_nodes) directly under it.
-- Using EXISTS avoids GROUP BY and correctly handles the "sub-category first" flow.
-- Vendor A's child nodes are NEVER returned — the first arm is scoped to
-- p_vendor_id only, and the second arm only returns root nodes (parent_id IS NULL).

DROP FUNCTION IF EXISTS get_vendor_catalog_tree(UUID);

CREATE OR REPLACE FUNCTION get_vendor_catalog_tree(p_vendor_id UUID)
RETURNS TABLE (
  id                UUID,
  name              TEXT,
  parent_id         UUID,
  catalog_parent_id UUID,
  sort_order        INTEGER,
  service_count     BIGINT,
  is_shared         BOOLEAN
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  -- ── Arm 1: vendor's own nodes (all levels) ───────────────────────────────────
  -- service_count counts all services under each node regardless of which vendor
  -- placed them (cosmetic badge only; non-critical).
  SELECT
    vcn.id,
    vcn.name,
    vcn.parent_id,
    vcn.catalog_parent_id,
    vcn.sort_order,
    COUNT(vsr.id) AS service_count,
    FALSE         AS is_shared
  FROM vendor_catalog_nodes vcn
  LEFT JOIN vendor_service_requests vsr
    ON  vsr.vendor_node_id = vcn.id
    AND vsr.request_type   = 'new_service'
    AND vsr.status         IN ('completed', 'pending')
  WHERE vcn.vendor_id = p_vendor_id
  GROUP BY vcn.id, vcn.name, vcn.parent_id, vcn.catalog_parent_id, vcn.sort_order

  UNION ALL

  -- ── Arm 2: shared roots from other vendors ───────────────────────────────────
  -- Included when vendor B has EITHER a service directly under the root OR their
  -- own direct child node under it.  Deeper levels are vendor B's own nodes and
  -- already handled by Arm 1.  Vendor A's children are excluded because this arm
  -- only returns rows WHERE vcn.parent_id IS NULL.
  SELECT
    vcn.id,
    vcn.name,
    vcn.parent_id,
    vcn.catalog_parent_id,
    vcn.sort_order,
    -- count only vendor B's direct services under this root (cosmetic)
    (
      SELECT COUNT(*)
      FROM vendor_service_requests vsr2
      WHERE vsr2.vendor_node_id = vcn.id
        AND vsr2.vendor_id      = p_vendor_id
        AND vsr2.request_type   = 'new_service'
        AND vsr2.status         IN ('completed', 'pending')
    )::BIGINT AS service_count,
    TRUE AS is_shared
  FROM vendor_catalog_nodes vcn
  WHERE vcn.vendor_id <> p_vendor_id
    AND vcn.parent_id IS NULL
    AND (
      -- (a) vendor B placed a service directly under this root
      EXISTS (
        SELECT 1
        FROM vendor_service_requests vsr3
        WHERE vsr3.vendor_node_id = vcn.id
          AND vsr3.vendor_id      = p_vendor_id
          AND vsr3.request_type   = 'new_service'
          AND vsr3.status         IN ('completed', 'pending')
      )
      OR
      -- (b) vendor B created a direct child node under this root
      EXISTS (
        SELECT 1
        FROM vendor_catalog_nodes child
        WHERE child.parent_id = vcn.id
          AND child.vendor_id = p_vendor_id
      )
    )

  ORDER BY sort_order ASC, name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vendor_catalog_tree(UUID) TO authenticated, anon;
