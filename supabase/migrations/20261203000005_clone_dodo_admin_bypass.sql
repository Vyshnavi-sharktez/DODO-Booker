-- When an admin calls clone_dodo_service_to_vendor, skip the pending approval
-- queue and insert the service directly as completed + active + is_admin_created.
-- Vendor callers keep the existing pending flow.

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
  v_is_admin    BOOLEAN;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  v_is_admin := EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE (auth_user_id = auth.uid() OR id = auth.uid())
      AND is_active = true
  );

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

  IF v_is_admin THEN
    -- Admin: immediately live, no approval required.
    INSERT INTO public.vendor_service_requests (
      vendor_id, service_name, description, price, active_price,
      image_url, included_items, excluded_items, before_after_pairs,
      warranty_enabled, warranty_days, warranty_covers, warranty_exclusions,
      pricing_type, request_type, status, is_active, is_admin_created,
      source_catalog_node_id, vendor_category_id
    ) VALUES (
      p_vendor_id, v_name, v_description, v_base_price, v_base_price,
      v_image_url,
      COALESCE(v_included, '[]'::jsonb),
      COALESCE(v_excluded, '[]'::jsonb),
      COALESCE(v_bap,      '[]'::jsonb),
      COALESCE(v_warranty, false),
      v_wdays, v_wcovers, v_wexcl,
      'fixed', 'new_service', 'completed', true, true,
      p_catalog_node_id, p_vendor_category_id
    )
    RETURNING id INTO v_new_id;
  ELSE
    -- Vendor: pending approval flow.
    INSERT INTO public.vendor_service_requests (
      vendor_id, service_name, description, price, active_price,
      image_url, included_items, excluded_items, before_after_pairs,
      warranty_enabled, warranty_days, warranty_covers, warranty_exclusions,
      pricing_type, request_type, status, is_active, is_admin_created,
      source_catalog_node_id, vendor_category_id
    ) VALUES (
      p_vendor_id, v_name, v_description, v_base_price, v_base_price,
      v_image_url,
      COALESCE(v_included, '[]'::jsonb),
      COALESCE(v_excluded, '[]'::jsonb),
      COALESCE(v_bap,      '[]'::jsonb),
      COALESCE(v_warranty, false),
      v_wdays, v_wcovers, v_wexcl,
      'fixed', 'new_service', 'pending', false, false,
      p_catalog_node_id, p_vendor_category_id
    )
    RETURNING id INTO v_new_id;
  END IF;

  RETURN v_new_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.clone_dodo_service_to_vendor(UUID, UUID, UUID) TO authenticated;
