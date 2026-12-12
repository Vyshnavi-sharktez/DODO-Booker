-- =============================================================================
-- Migration: 20261212000001_attr_clone_and_price_change.sql
-- Purpose:
--   1. Extend clone_dodo_service_to_vendor() to copy service_attributes +
--      service_attribute_options from the DODO catalog source node so vendor
--      clones inherit variant pricing (e.g. "1 AC — ₹800", "2 ACs — ₹1500").
--   2. Add 'attr_price_change' to the vsr_request_type_check constraint so
--      vendors can submit per-variant price change requests.
--   3. Add admin_accept_attr_price_change(p_request_id) RPC that updates the
--      live service_attribute_options.price_adjustment on approval.
-- =============================================================================

-- ── 1. Add attr_price_change to request type check ───────────────────────────
ALTER TABLE public.vendor_service_requests
  DROP CONSTRAINT IF EXISTS vsr_request_type_check;

ALTER TABLE public.vendor_service_requests
  ADD CONSTRAINT vsr_request_type_check CHECK (
    request_type IN (
      'new_service', 'price_change', 'delete_service', 'edit_service',
      'slot_config',
      'config_change',
      'disable_request',
      'calendar_override',
      'instahelp_new_duration', 'instahelp_edit_duration', 'instahelp_delete_duration',
      'instahelp_new_activity', 'instahelp_edit_activity', 'instahelp_delete_activity',
      'instahelp_slot_config', 'instahelp_delete_slot_config', 'instahelp_financial_config',
      'vcs_amc_plan_new',
      'vcs_amc_plan_edit',
      'vcs_amc_plan_delete',
      'attr_price_change'
    )
  );

-- ── 2. clone_dodo_service_to_vendor — also copy attributes ───────────────────
CREATE OR REPLACE FUNCTION public.clone_dodo_service_to_vendor(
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
  v_existing_id    UUID;
  v_new_id         UUID;
  v_name           TEXT;
  v_description    TEXT;
  v_image_url      TEXT;
  v_root_image_url TEXT;
  v_base_price     NUMERIC;
  v_included       JSONB;
  v_excluded       JSONB;
  v_bap            JSONB;
  v_warranty       BOOLEAN;
  v_wdays          INT;
  v_wcovers        TEXT;
  v_wexcl          TEXT;
  v_old_attr       RECORD;
  v_new_attr_id    UUID;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  -- Backfill VCS root category icon from the DODO catalog root node.
  IF p_vendor_category_id IS NOT NULL THEN
    WITH RECURSIVE
    canonical_parent AS (
      SELECT DISTINCT ON (child_id) child_id, parent_id
      FROM   public.catalog_node_relationships
      ORDER  BY child_id, sort_order ASC, created_at ASC
    ),
    anc(node_id, depth, visited) AS (
      SELECT p_catalog_node_id, 0, ARRAY[p_catalog_node_id]
      UNION ALL
      SELECT cp.parent_id, a.depth + 1, a.visited || cp.parent_id
      FROM   anc a
      JOIN   canonical_parent cp ON cp.child_id = a.node_id
      WHERE  a.depth < 20
        AND  cp.parent_id IS NOT NULL
        AND  NOT (cp.parent_id = ANY(a.visited))
    )
    SELECT COALESCE(NULLIF(TRIM(cn.image_url), ''), NULLIF(TRIM(cn.mobile_image_url), ''))
    INTO   v_root_image_url
    FROM   anc a
    JOIN   public.catalog_nodes cn ON cn.id = a.node_id
    ORDER  BY a.depth DESC
    LIMIT  1;

    IF v_root_image_url IS NOT NULL THEN
      UPDATE public.vcs_global_categories gc
      SET    icon_url = v_root_image_url
      FROM   public.vendor_categories vc
      WHERE  vc.id = p_vendor_category_id
        AND  gc.id = vc.global_category_id
        AND  NULLIF(TRIM(gc.icon_url), '') IS NULL;

      UPDATE public.vendor_categories
      SET    icon_url = v_root_image_url
      WHERE  id = p_vendor_category_id
        AND  NULLIF(TRIM(icon_url), '') IS NULL;
    END IF;
  END IF;

  -- Return early if already cloned.
  SELECT id INTO v_existing_id
  FROM   public.vendor_service_requests
  WHERE  vendor_id              = p_vendor_id
    AND  source_catalog_node_id = p_catalog_node_id
    AND  request_type           = 'new_service'
    AND  status                 NOT IN ('deleted', 'rejected')
  LIMIT  1;

  IF v_existing_id IS NOT NULL THEN RETURN v_existing_id; END IF;

  SELECT name, description, image_url, base_price,
         included_items, excluded_items, before_after_pairs,
         warranty_enabled, warranty_days, warranty_covers, warranty_exclusions
  INTO   v_name, v_description, v_image_url, v_base_price,
         v_included, v_excluded, v_bap,
         v_warranty, v_wdays, v_wcovers, v_wexcl
  FROM   public.catalog_nodes
  WHERE  id = p_catalog_node_id AND is_active = true AND is_bookable = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Catalog node % not found or not bookable', p_catalog_node_id;
  END IF;

  INSERT INTO public.vendor_service_requests (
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
    'fixed', 'new_service', 'pending', false,
    p_catalog_node_id, p_vendor_category_id
  )
  RETURNING id INTO v_new_id;

  -- Copy service_attributes + service_attribute_options from catalog source.
  FOR v_old_attr IN
    SELECT sa.id, sa.name, sa.field_type, sa.is_required
    FROM   public.service_attributes sa
    WHERE  sa.service_id = p_catalog_node_id
       OR  sa.node_id    = p_catalog_node_id
  LOOP
    INSERT INTO public.service_attributes (custom_service_id, name, field_type, is_required)
    VALUES (v_new_id, v_old_attr.name, v_old_attr.field_type, v_old_attr.is_required)
    RETURNING id INTO v_new_attr_id;

    INSERT INTO public.service_attribute_options
      (attribute_id, option_name, price_adjustment, sort_order, discount_type, discount_value)
    SELECT v_new_attr_id,
           sao.option_name,
           sao.price_adjustment,
           sao.sort_order,
           sao.discount_type,
           sao.discount_value
    FROM   public.service_attribute_options sao
    WHERE  sao.attribute_id = v_old_attr.id;
  END LOOP;

  RETURN v_new_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.clone_dodo_service_to_vendor(UUID, UUID, UUID) TO authenticated;

-- ── 3. admin_accept_attr_price_change ────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.admin_accept_attr_price_change(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req    public.vendor_service_requests%ROWTYPE;
  v_data   JSONB;
  v_opt_id UUID;
  v_price  NUMERIC;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized: caller is not an active admin'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM   public.vendor_service_requests
  WHERE  id           = p_request_id
    AND  request_type = 'attr_price_change'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'attr_price_change request not found: %', p_request_id;
  END IF;

  v_data   := COALESCE(v_req.request_data, '{}'::JSONB);
  v_opt_id := (v_data->>'option_id')::UUID;
  v_price  := (v_data->>'new_price')::NUMERIC;

  IF v_opt_id IS NULL OR v_price IS NULL THEN
    RAISE EXCEPTION 'Malformed attr_price_change: missing option_id or new_price in request_data';
  END IF;

  UPDATE public.service_attribute_options
  SET    price_adjustment = v_price
  WHERE  id = v_opt_id;

  UPDATE public.vendor_service_requests
  SET    status     = 'completed',
         updated_at = NOW()
  WHERE  id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_attr_price_change(UUID) TO authenticated;
