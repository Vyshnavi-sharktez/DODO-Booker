-- =============================================================================
-- Migration: 20261209000006_admin_delete_vcs_service.sql
-- Purpose:
--   Add admin_delete_vendor_service_request RPC — identical to
--   delete_vendor_service_request but without the status = 'pending'
--   restriction, so admins can remove any VCS service (approved, active,
--   completed, etc.) from the admin panel.
--
--   The existing delete_vendor_service_request RPC is intentionally kept
--   unchanged — it must continue to restrict vendors to pending-only deletes.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.admin_delete_vendor_service_request(
  p_request_id UUID,
  p_vendor_id  UUID
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count       INT;
  v_svc_name    TEXT;
  v_vendor_name TEXT;
BEGIN
  PERFORM public.fn_assert_active_admin();

  -- Capture service name before deletion for the notification.
  SELECT service_name INTO v_svc_name
  FROM   public.vendor_service_requests
  WHERE  id = p_request_id AND vendor_id = p_vendor_id;

  -- Also delete any child requests (price_change, config_change, etc.)
  -- that reference this service as their parent.
  DELETE FROM public.vendor_service_requests
  WHERE  parent_request_id = p_request_id
    AND  vendor_id         = p_vendor_id;

  -- Delete the service itself regardless of status.
  DELETE FROM public.vendor_service_requests
  WHERE  id        = p_request_id
    AND  vendor_id = p_vendor_id;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  IF v_count = 0 THEN
    RAISE EXCEPTION 'Service request % not found for vendor %', p_request_id, p_vendor_id
      USING ERRCODE = 'P0002';
  END IF;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name
  FROM   public.vendors
  WHERE  id = p_vendor_id;

  INSERT INTO public.notifications (
    user_type, user_id, title, message,
    notification_type, entity_type, entity_id,
    is_read, created_at
  ) VALUES (
    'admin', NULL,
    'Service Deleted by Admin',
    'Admin deleted service "' || COALESCE(v_svc_name, 'Unknown') || '" from '
      || COALESCE(v_vendor_name, 'a vendor') || '.',
    'vcs_deletion', 'vendor_service_request', p_request_id,
    FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_delete_vendor_service_request(UUID, UUID)
  TO authenticated;
