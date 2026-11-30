-- ── Vendor Catalog Nodes ─────────────────────────────────────────────────────
--
-- Adds multi-level hierarchy support for vendor custom services.
-- Vendors can build an unlimited-depth tree of their own categories/subcategories
-- and place services at any node — without touching DODO's catalog_nodes.
--
-- Changes:
--   1. vendor_catalog_nodes table (self-referencing tree)
--   2. vendor_node_id column on vendor_service_requests
--   3. RPC get_vendor_catalog_tree(p_vendor_id)
--   4. RPC upsert_vendor_catalog_node(...)
--   5. RPC delete_vendor_catalog_node(...)
--   6. Updated get_vendor_vcs to return vendor_node_id + vendor node path
-- ─────────────────────────────────────────────────────────────────────────────

-- ── 1. vendor_catalog_nodes ───────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS vendor_catalog_nodes (
  id         UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  vendor_id  UUID        NOT NULL REFERENCES vendors(id) ON DELETE CASCADE,
  parent_id  UUID        REFERENCES vendor_catalog_nodes(id) ON DELETE CASCADE,
  name       TEXT        NOT NULL CHECK (char_length(trim(name)) > 0),
  sort_order INTEGER     NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_vcn_vendor_id        ON vendor_catalog_nodes(vendor_id);
CREATE INDEX IF NOT EXISTS idx_vcn_vendor_parent    ON vendor_catalog_nodes(vendor_id, parent_id);

ALTER TABLE vendor_catalog_nodes ENABLE ROW LEVEL SECURITY;

CREATE POLICY "vcn_public_read"    ON vendor_catalog_nodes FOR SELECT USING (true);
CREATE POLICY "vcn_vendor_insert"  ON vendor_catalog_nodes FOR INSERT
  WITH CHECK (vendor_id = auth.uid());
CREATE POLICY "vcn_vendor_update"  ON vendor_catalog_nodes FOR UPDATE
  USING (vendor_id = auth.uid());
CREATE POLICY "vcn_vendor_delete"  ON vendor_catalog_nodes FOR DELETE
  USING (vendor_id = auth.uid());

-- ── 2. vendor_node_id on vendor_service_requests ──────────────────────────────

ALTER TABLE vendor_service_requests
  ADD COLUMN IF NOT EXISTS vendor_node_id UUID
    REFERENCES vendor_catalog_nodes(id) ON DELETE SET NULL;

-- ── 3. RPC: get_vendor_catalog_tree ──────────────────────────────────────────
-- Returns all vendor_catalog_nodes for a vendor, with the count of active
-- services placed at each node.

CREATE OR REPLACE FUNCTION get_vendor_catalog_tree(p_vendor_id UUID)
RETURNS TABLE (
  id            UUID,
  name          TEXT,
  parent_id     UUID,
  sort_order    INTEGER,
  service_count BIGINT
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
    vcn.sort_order,
    COUNT(vsr.id) AS service_count
  FROM vendor_catalog_nodes vcn
  LEFT JOIN vendor_service_requests vsr
    ON  vsr.vendor_node_id  = vcn.id
    AND vsr.request_type    = 'new_service'
    AND vsr.status          IN ('completed', 'pending')
  WHERE vcn.vendor_id = p_vendor_id
  GROUP BY vcn.id, vcn.name, vcn.parent_id, vcn.sort_order
  ORDER BY vcn.sort_order ASC, vcn.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vendor_catalog_tree(UUID) TO authenticated, anon;

-- ── 4. RPC: upsert_vendor_catalog_node ───────────────────────────────────────
-- Creates a new node (p_id IS NULL) or renames an existing one (p_id NOT NULL).

CREATE OR REPLACE FUNCTION upsert_vendor_catalog_node(
  p_vendor_id UUID,
  p_name      TEXT,
  p_parent_id UUID DEFAULT NULL,
  p_id        UUID DEFAULT NULL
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
    INSERT INTO vendor_catalog_nodes (vendor_id, name, parent_id)
    VALUES (p_vendor_id, trim(p_name), p_parent_id)
    RETURNING id INTO v_id;
  END IF;
  RETURN v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION upsert_vendor_catalog_node(UUID, TEXT, UUID, UUID) TO authenticated;

-- ── 5. RPC: delete_vendor_catalog_node ───────────────────────────────────────
-- Deletes a node (and cascades to children). Services that referenced the node
-- get vendor_node_id = NULL (via ON DELETE SET NULL on the FK above).

CREATE OR REPLACE FUNCTION delete_vendor_catalog_node(
  p_vendor_id UUID,
  p_node_id   UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  DELETE FROM vendor_catalog_nodes
  WHERE id = p_node_id AND vendor_id = p_vendor_id;
END;
$$;

GRANT EXECUTE ON FUNCTION delete_vendor_catalog_node(UUID, UUID) TO authenticated;

-- ── 6. Updated get_vendor_vcs ─────────────────────────────────────────────────
-- Adds vendor_node_id and vendor_node_path to the return set.
-- category_name now resolves from vendor_catalog_nodes first, then vendor_categories.

DROP FUNCTION IF EXISTS get_vendor_vcs(UUID, UUID);

CREATE FUNCTION get_vendor_vcs(
  p_vendor_id   UUID,
  p_category_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id                     UUID,
  service_name           TEXT,
  description            TEXT,
  price                  NUMERIC,
  active_price           NUMERIC,
  discount_type          TEXT,
  discount_value         NUMERIC,
  image_url              TEXT,
  pricing_type           TEXT,
  price_per_minute       NUMERIC,
  duration_minutes       INTEGER,
  vendor_category_id     UUID,
  vendor_node_id         UUID,
  vendor_node_path       TEXT,
  category_name          TEXT,
  category_icon_key      TEXT,
  rating                 NUMERIC,
  review_count           INTEGER,
  included_items         JSONB,
  excluded_items         JSONB,
  before_after_pairs     JSONB,
  vendor_id              UUID,
  vendor_name            TEXT,
  warranty_enabled       BOOLEAN,
  warranty_days          INTEGER,
  warranty_covers        TEXT,
  warranty_exclusions    TEXT,
  options_count          INTEGER,
  source_catalog_node_id UUID
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    vsr.id,
    vsr.service_name,
    vsr.description,
    vsr.price,
    vsr.active_price,
    vsr.discount_type,
    vsr.discount_value,
    vsr.image_url,
    vsr.pricing_type,
    vsr.price_per_minute,
    vsr.duration_minutes,
    vsr.vendor_category_id,
    vsr.vendor_node_id,
    vcn.name                            AS vendor_node_path,
    COALESCE(vcn.name, vc.name)         AS category_name,
    vc.icon_url                         AS category_icon_key,
    vsr.rating,
    vsr.review_count,
    vsr.included_items,
    vsr.excluded_items,
    vsr.before_after_pairs,
    vsr.vendor_id,
    v.business_name                     AS vendor_name,
    vsr.warranty_enabled,
    vsr.warranty_days,
    vsr.warranty_covers,
    vsr.warranty_exclusions,
    (
      SELECT COALESCE(COUNT(sao.id), 0)::INTEGER
      FROM   service_attributes         sa
      JOIN   service_attribute_options  sao ON sao.attribute_id = sa.id
      WHERE  sa.custom_service_id = vsr.id
    )                                   AS options_count,
    vsr.source_catalog_node_id
  FROM vendor_service_requests vsr
  LEFT JOIN vendor_catalog_nodes vcn ON vcn.id = vsr.vendor_node_id
  LEFT JOIN vendor_categories    vc  ON vc.id  = vsr.vendor_category_id
  JOIN  vendors v ON v.id = vsr.vendor_id
  WHERE vsr.vendor_id    = p_vendor_id
    AND vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND (
      p_category_id IS NULL
      OR vsr.vendor_category_id = p_category_id
      OR vsr.vendor_node_id     = p_category_id
    )
  ORDER BY COALESCE(vcn.name, vc.name) ASC NULLS LAST, vsr.service_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vendor_vcs(UUID, UUID) TO anon, authenticated;
