-- Fix: admin_accept_vcs_amc_plan_delete was deleting the vcs_amc_plan_links row,
-- which broke the vendor UI's ability to detect the plan as deleted (it would
-- revert to showing "Live"). Keep the link; rely solely on amc_plans.is_active = false.

CREATE OR REPLACE FUNCTION public.admin_accept_vcs_amc_plan_delete(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req     vendor_service_requests%ROWTYPE;
  v_data    JSONB;
  v_plan_id UUID;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM admin_users WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id AND request_type = 'vcs_amc_plan_delete'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'vcs_amc_plan_delete request not found: %', p_request_id;
  END IF;

  v_data    := COALESCE(v_req.request_data, '{}'::JSONB);
  v_plan_id := (v_data->>'existing_plan_id')::UUID;

  IF v_plan_id IS NULL THEN
    RAISE EXCEPTION 'Missing existing_plan_id in request_data';
  END IF;

  -- Deactivate the plan. Keep the vcs_amc_plan_links row so the vendor UI
  -- can still resolve amc_plan_id → is_active = false → show "Deleted".
  UPDATE amc_plans SET is_active = FALSE, updated_at = NOW() WHERE id = v_plan_id;

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;

  INSERT INTO notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES (
    'vendor', v_req.vendor_id,
    'AMC Plan Deleted',
    'Your request to delete the AMC plan for "' || v_req.service_name || '" has been approved.',
    'vendor_service_request', 'vendor_service_request', p_request_id, FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_vcs_amc_plan_delete(UUID) TO authenticated;
