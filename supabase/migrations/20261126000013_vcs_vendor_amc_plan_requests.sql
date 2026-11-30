-- vcs_vendor_amc_plan_requests
--
-- Vendors now propose their own AMC plans (instead of selecting from admin-created ones).
-- A "vcs_amc_plan_new" request carries the full plan spec in request_data.
-- Admin accepts → creates amc_plans row + vcs_amc_plan_links row.
-- Admin rejects → marks request rejected.

-- ── 1. Extend vsr_request_type_check to include vcs_amc_plan_new ─────────────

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
      'vcs_amc_plan_new'
    )
  );

-- ── 2. RLS: vendors can INSERT vcs_amc_plan_new requests ─────────────────────

-- vendor_service_requests already has an insert policy for vendors; the existing
-- "vsr_vendor_insert" or similar policy allows any insert where vendor_id = auth.uid().
-- No new policy needed — the existing vendor insert policy covers this.

-- ── 2. RLS: vendors can DELETE their own pending vcs_amc_plan_new requests ────

DROP POLICY IF EXISTS "vsr_vendor_delete_pending_amc" ON vendor_service_requests;
CREATE POLICY "vsr_vendor_delete_pending_amc"
  ON vendor_service_requests
  FOR DELETE
  USING (
    vendor_id      = auth.uid()
    AND request_type = 'vcs_amc_plan_new'
    AND status       = 'pending'
  );

-- ── 3. admin_accept_vcs_amc_plan ─────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.admin_accept_vcs_amc_plan(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req  vendor_service_requests%ROWTYPE;
  v_data JSONB;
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
  WHERE id = p_request_id AND request_type = 'vcs_amc_plan_new'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'vcs_amc_plan_new request not found: %', p_request_id;
  END IF;

  IF v_req.parent_request_id IS NULL THEN
    RAISE EXCEPTION 'Missing parent_request_id (custom service ID)';
  END IF;

  v_data := COALESCE(v_req.request_data, '{}'::JSONB);

  -- Create the amc_plans row.
  INSERT INTO amc_plans (
    plan_name,
    package_duration,
    package_duration_value,
    service_interval,
    service_interval_value,
    price_per_visit,
    discount_type,
    discount_value,
    is_active
  )
  VALUES (
    v_data->>'plan_name',
    COALESCE(v_data->>'package_duration', 'yearly'),
    NULLIF(v_data->>'package_duration_value', '')::INTEGER,
    COALESCE(v_data->>'service_interval', 'monthly'),
    NULLIF(v_data->>'service_interval_value', '')::INTEGER,
    COALESCE((v_data->>'price_per_visit')::NUMERIC, 0),
    COALESCE(v_data->>'discount_type', 'percentage'),
    COALESCE((v_data->>'discount_value')::NUMERIC, 0),
    TRUE
  )
  RETURNING id INTO v_plan_id;

  -- Link the plan to the vendor's custom service.
  INSERT INTO vcs_amc_plan_links (custom_service_id, amc_plan_id, sort_order)
  VALUES (v_req.parent_request_id, v_plan_id, 0)
  ON CONFLICT (custom_service_id, amc_plan_id) DO NOTHING;

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_vcs_amc_plan(UUID) TO authenticated;

-- ── 4. admin_reject_vcs_amc_plan ─────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.admin_reject_vcs_amc_plan(
  p_request_id UUID,
  p_reason     TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  UPDATE vendor_service_requests
    SET status           = 'rejected',
        rejection_reason = p_reason,
        updated_at       = NOW()
  WHERE id = p_request_id AND request_type = 'vcs_amc_plan_new';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'vcs_amc_plan_new request not found: %', p_request_id;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_reject_vcs_amc_plan(UUID, TEXT) TO authenticated;
