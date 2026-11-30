-- ── Clone DODO Service to Vendor Custom Services ─────────────────────────────
--
-- Lets vendors adopt any DODO catalog service into their custom service catalog.
-- The clone is auto-approved (status = 'completed') and inherits all content
-- (name, description, image, included/excluded items, warranty) from the
-- catalog node at clone time. Vendor can then request price changes via the
-- existing price_change flow.
--
-- Changes:
--  1. source_catalog_node_id column on vendor_service_requests
--  2. get_dodo_services_for_clone() RPC — all bookable nodes, bypass toggle
--  3. get_vendor_cloned_source_ids(UUID) — which nodes a vendor already cloned
--  4. clone_dodo_service_to_vendor(UUID, UUID) — perform the clone
-- ─────────────────────────────────────────────────────────────────────────────

-- ── 1. Track the original DODO catalog node ───────────────────────────────────

ALTER TABLE vendor_service_requests
  ADD COLUMN IF NOT EXISTS source_catalog_node_id UUID
    REFERENCES catalog_nodes(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_vsr_source_catalog_node
  ON vendor_service_requests (vendor_id, source_catalog_node_id)
  WHERE source_catalog_node_id IS NOT NULL;

-- ── 2. RPC: list all bookable DODO services (bypasses catalog toggle) ─────────

CREATE OR REPLACE FUNCTION get_dodo_services_for_clone()
RETURNS TABLE (
  id                  UUID,
  name                TEXT,
  description         TEXT,
  image_url           TEXT,
  base_price          NUMERIC,
  parent_name         TEXT,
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
    n.description,
    n.image_url,
    n.base_price,
    n.parent_name,
    n.sort_order,
    n.included_items,
    n.excluded_items,
    n.before_after_pairs,
    n.warranty_enabled,
    n.warranty_days,
    n.warranty_covers,
    n.warranty_exclusions
  FROM   catalog_nodes_view n
  WHERE  n.is_active   = true
    AND  n.is_bookable = true
  ORDER BY n.parent_name ASC NULLS LAST, n.sort_order ASC, n.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_dodo_services_for_clone() TO authenticated;

-- ── 3. RPC: source IDs already cloned by this vendor ─────────────────────────

CREATE OR REPLACE FUNCTION get_vendor_cloned_source_ids(p_vendor_id UUID)
RETURNS TABLE (source_id UUID)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT source_catalog_node_id
  FROM   vendor_service_requests
  WHERE  vendor_id              = p_vendor_id
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 != 'deleted';
$$;

GRANT EXECUTE ON FUNCTION get_vendor_cloned_source_ids(UUID) TO authenticated;

-- ── 4. RPC: perform the clone ─────────────────────────────────────────────────
-- Idempotent: returns existing id if already cloned and not deleted.
-- Auto-approves (status = 'completed') since the DODO service already exists.

CREATE OR REPLACE FUNCTION clone_dodo_service_to_vendor(
  p_vendor_id       UUID,
  p_catalog_node_id UUID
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
  -- Idempotency: return existing clone if not deleted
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

  -- Fetch source node directly from catalog_nodes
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
    catalog_node_id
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
    p_catalog_node_id
  )
  RETURNING id INTO v_new_id;

  RETURN v_new_id;
END;
$$;

GRANT EXECUTE ON FUNCTION clone_dodo_service_to_vendor(UUID, UUID) TO authenticated;
