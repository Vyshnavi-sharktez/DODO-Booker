-- RPC: full catalog tree for vendor app navigation.
-- Returns ALL active nodes (not just bookable) so the vendor can drill down
-- through the same hierarchy the admin built, then clone leaf services.
--
-- parent_id is derived from catalog_node_relationships (the actual hierarchy
-- table) since catalog_nodes.parent_id was dropped in 20260714000007.

CREATE OR REPLACE FUNCTION get_catalog_tree_for_vendor()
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
     FROM   catalog_node_relationships r
     WHERE  r.child_id = n.id
     ORDER  BY r.sort_order ASC, r.created_at ASC
     LIMIT  1) AS parent_id,
    n.is_bookable,
    n.base_price,
    n.description,
    n.image_url,
    n.sort_order,
    n.included_items,
    n.excluded_items,
    n.before_after_pairs,
    n.warranty_enabled,
    n.warranty_days,
    n.warranty_covers,
    n.warranty_exclusions
  FROM   catalog_nodes n
  WHERE  n.is_active = true
  ORDER  BY n.sort_order ASC NULLS LAST, n.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_catalog_tree_for_vendor() TO authenticated;
