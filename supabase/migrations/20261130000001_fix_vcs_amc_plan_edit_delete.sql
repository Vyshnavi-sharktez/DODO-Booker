-- Fix: vcs_amc_plan_edit and vcs_amc_plan_delete were never added to the
-- request_type CHECK constraint (only vcs_amc_plan_new was), so the vendor app
-- could never insert these rows — every submission threw a constraint violation.
-- Also adds the two missing admin-accept RPCs called by the admin panel UI.

-- ── 1. Extend CHECK constraint ────────────────────────────────────────────────

ALTER TABLE vendor_service_requests
  DROP CONSTRAINT IF EXISTS vsr_request_type_check;

ALTER TABLE vendor_service_requests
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
      'vcs_amc_plan_delete'
    )
  );

-- ── 2. admin_accept_vcs_amc_plan_edit ────────────────────────────────────────
-- Applies the pending edit proposal to the live amc_plans row.

CREATE OR REPLACE FUNCTION public.admin_accept_vcs_amc_plan_edit(p_request_id UUID)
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
    SELECT 1 FROM admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id AND request_type = 'vcs_amc_plan_edit'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'vcs_amc_plan_edit request not found: %', p_request_id;
  END IF;

  v_data    := COALESCE(v_req.request_data, '{}'::JSONB);
  v_plan_id := NULLIF(v_data->>'existing_plan_id', '')::UUID;

  IF v_plan_id IS NULL THEN
    RAISE EXCEPTION 'Missing existing_plan_id in request_data for request: %', p_request_id;
  END IF;

  UPDATE amc_plans SET
    plan_name              = v_data->>'plan_name',
    package_duration       = COALESCE(v_data->>'package_duration', 'yearly'),
    package_duration_value = NULLIF(v_data->>'package_duration_value', '')::INTEGER,
    service_interval       = COALESCE(v_data->>'service_interval', 'monthly'),
    service_interval_value = NULLIF(v_data->>'service_interval_value', '')::INTEGER,
    price_per_visit        = COALESCE((v_data->>'price_per_visit')::NUMERIC, 0),
    discount_type          = COALESCE(v_data->>'discount_type', 'percentage'),
    discount_value         = COALESCE((v_data->>'discount_value')::NUMERIC, 0)
  WHERE id = v_plan_id;

  UPDATE vendor_service_requests
    SET status     = 'completed',
        updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_vcs_amc_plan_edit(UUID) TO authenticated;

-- ── 3. admin_accept_vcs_amc_plan_delete ──────────────────────────────────────
-- Soft-deletes the amc_plans row (is_active = false) and rejects any other
-- pending edit proposals for the same plan to prevent stale edits from landing.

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
    SELECT 1 FROM admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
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
  v_plan_id := NULLIF(v_data->>'existing_plan_id', '')::UUID;

  IF v_plan_id IS NULL THEN
    RAISE EXCEPTION 'Missing existing_plan_id in request_data for request: %', p_request_id;
  END IF;

  -- Soft-delete so vendor app can detect it via is_active = false.
  UPDATE amc_plans
    SET is_active = false
  WHERE id = v_plan_id;

  -- Reject any pending edit proposals for the same plan.
  UPDATE vendor_service_requests
    SET status           = 'rejected',
        rejection_reason = 'Plan was deleted.',
        updated_at       = NOW()
  WHERE request_type = 'vcs_amc_plan_edit'
    AND status       = 'pending'
    AND (request_data->>'existing_plan_id')::UUID = v_plan_id;

  UPDATE vendor_service_requests
    SET status     = 'completed',
        updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_vcs_amc_plan_delete(UUID) TO authenticated;
