-- Fix vendor_global_scheduling admin visibility and add submission notification.
--
-- Bugs fixed:
--   1. vgs_admin_all RLS policy used `admin_users WHERE id = auth.uid()` but
--      admin_users.id is a surrogate PK, not the auth UID. Admin reads returned
--      empty rows, so pending requests never appeared on the approvals page.
--   2. submit_vendor_global_scheduling sent no notification to admin, so the
--      admin had no way to know a request was waiting.

-- ── 1. Fix admin RLS policy ──────────────────────────────────────────────────

DROP POLICY IF EXISTS "vgs_admin_all" ON public.vendor_global_scheduling;

CREATE POLICY "vgs_admin_all" ON public.vendor_global_scheduling
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.admin_users
      WHERE auth_user_id = auth.uid() AND is_active = TRUE
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.admin_users
      WHERE auth_user_id = auth.uid() AND is_active = TRUE
    )
  );

-- ── 2. Update submit RPC to notify admin ────────────────────────────────────

CREATE OR REPLACE FUNCTION submit_vendor_global_scheduling(
  p_vendor_id             UUID,
  p_is_enabled            BOOLEAN,
  p_working_days          INTEGER[],
  p_max_bookings_per_slot INTEGER,
  p_slots                 TEXT[],
  p_slot_start_time       TEXT,
  p_slot_end_time         TEXT,
  p_slot_interval_hours   INTEGER,
  p_slot_interval_minutes INTEGER
)
RETURNS public.vendor_global_scheduling
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row          public.vendor_global_scheduling;
  v_vendor_name  TEXT;
BEGIN
  INSERT INTO public.vendor_global_scheduling (
    vendor_id, is_enabled, working_days, max_bookings_per_slot,
    slots, slot_start_time, slot_end_time, slot_interval_hours, slot_interval_minutes,
    status, updated_at
  ) VALUES (
    p_vendor_id, p_is_enabled, p_working_days, p_max_bookings_per_slot,
    p_slots, p_slot_start_time, p_slot_end_time, p_slot_interval_hours, p_slot_interval_minutes,
    'pending', now()
  )
  ON CONFLICT (vendor_id) DO UPDATE SET
    is_enabled            = EXCLUDED.is_enabled,
    working_days          = EXCLUDED.working_days,
    max_bookings_per_slot = EXCLUDED.max_bookings_per_slot,
    slots                 = EXCLUDED.slots,
    slot_start_time       = EXCLUDED.slot_start_time,
    slot_end_time         = EXCLUDED.slot_end_time,
    slot_interval_hours   = EXCLUDED.slot_interval_hours,
    slot_interval_minutes = EXCLUDED.slot_interval_minutes,
    status                = 'pending',
    rejection_reason      = NULL,
    reviewed_by           = NULL,
    reviewed_at           = NULL,
    updated_at            = now()
  RETURNING * INTO v_row;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO v_vendor_name FROM public.vendors WHERE id = p_vendor_id;

  INSERT INTO public.notifications (
    user_type, user_id, title, message,
    notification_type, entity_type, entity_id,
    is_read, created_at
  ) VALUES (
    'admin', NULL,
    'Global Scheduling Request',
    COALESCE(v_vendor_name, 'A vendor') || ' submitted a global scheduling configuration for review.',
    'vendor_global_scheduling', 'vendor_global_scheduling', v_row.id,
    FALSE, NOW()
  );

  RETURN v_row;
END;
$$;

-- ── 3. Also fix approve/reject to notify vendor ──────────────────────────────

CREATE OR REPLACE FUNCTION admin_approve_vendor_global_scheduling(p_vendor_id UUID)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.vendor_global_scheduling;
BEGIN
  UPDATE public.vendor_global_scheduling
  SET status           = 'approved',
      rejection_reason = NULL,
      reviewed_by      = auth.uid(),
      reviewed_at      = now(),
      updated_at       = now()
  WHERE vendor_id = p_vendor_id
  RETURNING * INTO v_row;

  IF FOUND THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id,
      is_read, created_at
    ) VALUES (
      'vendor', p_vendor_id,
      'Global Scheduling Approved',
      'Your global scheduling configuration has been approved and is now active.',
      'vendor_global_scheduling', 'vendor_global_scheduling', v_row.id,
      FALSE, NOW()
    );
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION admin_reject_vendor_global_scheduling(
  p_vendor_id UUID,
  p_reason    TEXT DEFAULT ''
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.vendor_global_scheduling;
BEGIN
  UPDATE public.vendor_global_scheduling
  SET status           = 'rejected',
      rejection_reason = p_reason,
      reviewed_by      = auth.uid(),
      reviewed_at      = now(),
      updated_at       = now()
  WHERE vendor_id = p_vendor_id
  RETURNING * INTO v_row;

  IF FOUND THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id,
      is_read, created_at
    ) VALUES (
      'vendor', p_vendor_id,
      'Global Scheduling Not Approved',
      'Your global scheduling configuration was not approved.'
        || CASE WHEN p_reason IS NOT NULL AND TRIM(p_reason) <> ''
                THEN ' Reason: ' || TRIM(p_reason)
                ELSE '' END,
      'vendor_global_scheduling', 'vendor_global_scheduling', v_row.id,
      FALSE, NOW()
    );
  END IF;
END;
$$;
