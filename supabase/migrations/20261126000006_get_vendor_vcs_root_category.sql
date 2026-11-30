-- get_vendor_vcs: add vendor_root_category_name column.
-- Always returns vc.name (the vendor_categories root name) so the customer
-- filter sidebar shows root categories, not subcategory node names.

DROP FUNCTION IF EXISTS get_vendor_vcs(UUID, UUID);

CREATE FUNCTION get_vendor_vcs(
  p_vendor_id   UUID,
  p_category_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id                       UUID,
  service_name             TEXT,
  description              TEXT,
  price                    NUMERIC,
  active_price             NUMERIC,
  discount_type            TEXT,
  discount_value           NUMERIC,
  image_url                TEXT,
  pricing_type             TEXT,
  price_per_minute         NUMERIC,
  duration_minutes         INTEGER,
  vendor_category_id       UUID,
  vendor_node_id           UUID,
  vendor_node_path         TEXT,
  category_name            TEXT,
  vendor_root_category_name TEXT,
  category_icon_key        TEXT,
  rating                   NUMERIC,
  review_count             INTEGER,
  included_items           JSONB,
  excluded_items           JSONB,
  before_after_pairs       JSONB,
  vendor_id                UUID,
  vendor_name              TEXT,
  warranty_enabled         BOOLEAN,
  warranty_days            INTEGER,
  warranty_covers          TEXT,
  warranty_exclusions      TEXT,
  options_count            INTEGER,
  source_catalog_node_id   UUID,
  loyalty_config           JSONB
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
    vc.name                             AS vendor_root_category_name,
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
    vsr.source_catalog_node_id,
    (
      SELECT cnc.config
      FROM   catalog_node_configs cnc
      WHERE  cnc.custom_service_id = vsr.id
        AND  cnc.module            = 'loyalty'
        AND  cnc.is_enabled        = TRUE
        AND  (cnc.config->>'earn_enabled')::BOOLEAN = TRUE
      LIMIT 1
    )                                   AS loyalty_config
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
  ORDER BY vc.name ASC NULLS LAST, vsr.service_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vendor_vcs(UUID, UUID) TO anon, authenticated;
