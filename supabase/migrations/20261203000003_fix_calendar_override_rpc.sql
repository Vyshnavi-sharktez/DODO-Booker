-- Fix admin_accept_calendar_override RPC:
--   1. Respect is_available flag — if vendor requested to mark available,
--      do NOT insert a block (force-open has no effect on the blocks table).
--   2. Always create a full-day block (blocked_slots = NULL) since the
--      vendor form does not collect partial-day slot labels.

CREATE OR REPLACE FUNCTION public.admin_accept_calendar_override(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req         vendor_service_requests%ROWTYPE;
  v_data        JSONB;
  v_is_available BOOLEAN;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized: caller is not an active admin'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id
    AND request_type = 'calendar_override'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'calendar_override request not found: %', p_request_id;
  END IF;

  v_data        := COALESCE(v_req.request_data, '{}'::JSONB);
  v_is_available := COALESCE((v_data->>'is_available')::BOOLEAN, FALSE);

  -- Only create a block when the vendor wants to mark the period unavailable.
  -- is_available = true means force-open — approve without adding a block.
  IF NOT v_is_available THEN
    INSERT INTO availability_blocks (
      scope, vendor_id, start_date, end_date,
      blocked_slots, reason, is_enabled, created_at, updated_at
    )
    VALUES (
      'vendor',
      v_req.vendor_id,
      (v_data->>'start_date')::DATE,
      (v_data->>'end_date')::DATE,
      NULL,                        -- NULL = full-day block
      v_data->>'reason',
      true,
      NOW(),
      NOW()
    );
  END IF;

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_calendar_override(UUID) TO authenticated;
