-- =============================================================================
-- Migration: 20261210000005_batch_delete_vcs_services.sql
-- Purpose:
--   Add admin_batch_delete_vendor_services RPC so that deleting a VCS catalog
--   group node (with many sub-services) triggers exactly ONE admin notification
--   instead of one per service.
--
--   Previously _deleteCatNode called admin_delete_vendor_service_request per
--   service → N notifications → N push notifications to the admin's device.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.admin_batch_delete_vendor_services(
  p_vendor_id   UUID,
  p_service_ids UUID[],
  p_node_name   TEXT
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count       INT;
  v_vendor_name TEXT;
  v_cat_ids     UUID[];
BEGIN
  PERFORM public.fn_assert_active_admin();

  IF p_service_ids IS NULL OR array_length(p_service_ids, 1) = 0 THEN
    RETURN;
  END IF;

  -- Collect vendor_category_ids before deletion for cleanup.
  SELECT ARRAY(
    SELECT DISTINCT vendor_category_id
    FROM   public.vendor_service_requests
    WHERE  id = ANY(p_service_ids)
      AND  vendor_id = p_vendor_id
      AND  vendor_category_id IS NOT NULL
  ) INTO v_cat_ids;

  -- Delete child requests (price_change, config_change, etc.) first.
  DELETE FROM public.vendor_service_requests
  WHERE  parent_request_id = ANY(p_service_ids)
    AND  vendor_id = p_vendor_id;

  -- Delete the services themselves.
  DELETE FROM public.vendor_service_requests
  WHERE  id = ANY(p_service_ids)
    AND  vendor_id = p_vendor_id;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  -- Clean up any vendor_categories that now have no remaining services.
  IF v_cat_ids IS NOT NULL AND array_length(v_cat_ids, 1) > 0 THEN
    DELETE FROM public.vendor_categories vc
    WHERE  vc.id = ANY(v_cat_ids)
      AND  vc.vendor_id = p_vendor_id
      AND  NOT EXISTS (
        SELECT 1 FROM public.vendor_service_requests vsr
        WHERE  vsr.vendor_category_id = vc.id
          AND  vsr.vendor_id = p_vendor_id
      );
  END IF;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name
  FROM   public.vendors
  WHERE  id = p_vendor_id;

  -- ONE admin notification for the entire batch.
  INSERT INTO public.notifications (
    user_type, user_id, title, message,
    notification_type, entity_type, entity_id,
    is_read, created_at
  ) VALUES (
    'admin', NULL,
    'Services Deleted by Admin',
    'Admin deleted ' || v_count || ' service' || CASE WHEN v_count = 1 THEN '' ELSE 's' END
      || ' under "' || COALESCE(p_node_name, 'Unknown') || '" from '
      || COALESCE(v_vendor_name, 'a vendor') || '.',
    'vcs_deletion', 'vendor_service_request', NULL,
    FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_batch_delete_vendor_services(UUID, UUID[], TEXT)
  TO authenticated;
