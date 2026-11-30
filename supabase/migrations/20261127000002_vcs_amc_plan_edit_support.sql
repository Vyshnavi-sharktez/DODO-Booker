-- Extend admin_accept_vcs_amc_plan to support editing live plans.
--
-- When request_data contains 'existing_plan_id', UPDATE that amc_plans row
-- instead of inserting a new one (no new link needed — link already exists).
-- Also stores 'accepted_plan_id' back in request_data so the vendor app can
-- read it for future edit proposals.

CREATE OR REPLACE FUNCTION public.admin_accept_vcs_amc_plan(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req              vendor_service_requests%ROWTYPE;
  v_data             JSONB;
  v_plan_id          UUID;
  v_existing_plan_id UUID;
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

  v_data             := COALESCE(v_req.request_data, '{}'::JSONB);
  v_existing_plan_id := NULLIF(v_data->>'existing_plan_id', '')::UUID;

  IF v_existing_plan_id IS NOT NULL THEN
    -- Edit of a live plan → UPDATE the existing amc_plans row.
    UPDATE amc_plans SET
      plan_name              = v_data->>'plan_name',
      package_duration       = COALESCE(v_data->>'package_duration', 'yearly'),
      package_duration_value = NULLIF(v_data->>'package_duration_value', '')::INTEGER,
      service_interval       = COALESCE(v_data->>'service_interval', 'monthly'),
      service_interval_value = NULLIF(v_data->>'service_interval_value', '')::INTEGER,
      price_per_visit        = COALESCE((v_data->>'price_per_visit')::NUMERIC, 0),
      discount_type          = COALESCE(v_data->>'discount_type', 'percentage'),
      discount_value         = COALESCE((v_data->>'discount_value')::NUMERIC, 0)
    WHERE id = v_existing_plan_id;
    v_plan_id := v_existing_plan_id;

  ELSE
    -- New plan proposal → INSERT new amc_plans row + link.
    IF v_req.parent_request_id IS NULL THEN
      RAISE EXCEPTION 'Missing parent_request_id (custom service ID)';
    END IF;

    INSERT INTO amc_plans (
      plan_name,
      package_duration, package_duration_value,
      service_interval, service_interval_value,
      price_per_visit, discount_type, discount_value, is_active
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

    INSERT INTO vcs_amc_plan_links (custom_service_id, amc_plan_id, sort_order)
    VALUES (v_req.parent_request_id, v_plan_id, 0)
    ON CONFLICT (custom_service_id, amc_plan_id) DO NOTHING;
  END IF;

  -- Mark completed and store accepted_plan_id for future vendor-side lookup.
  UPDATE vendor_service_requests
    SET status       = 'completed',
        request_data = v_data || jsonb_build_object('accepted_plan_id', v_plan_id::TEXT),
        updated_at   = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_vcs_amc_plan(UUID) TO authenticated;
