-- Add notifications to vendor global scheduling RPCs:
--   submit  → notify all active admins (pending review)
--   approve → notify vendor
--   reject  → notify vendor with reason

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
  v_row         public.vendor_global_scheduling;
  v_vendor_name TEXT;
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
    INTO v_vendor_name
    FROM vendors WHERE id = p_vendor_id;

  INSERT INTO notifications (user_type, user_id, title, message, notification_type, is_read, created_at)
  SELECT 'admin', au.id,
    'Global Scheduling Pending Review',
    COALESCE(v_vendor_name, 'A vendor') || ' has submitted a global scheduling configuration for review.',
    'vendor_scheduling_pending',
    FALSE, NOW()
  FROM admin_users au
  WHERE au.is_active = TRUE;

  RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION admin_approve_vendor_global_scheduling(
  p_vendor_id UUID
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.vendor_global_scheduling
  SET status           = 'approved',
      rejection_reason = NULL,
      reviewed_by      = auth.uid(),
      reviewed_at      = now(),
      updated_at       = now()
  WHERE vendor_id = p_vendor_id;

  INSERT INTO notifications (user_type, user_id, title, message, notification_type, is_read, created_at)
  VALUES (
    'vendor', p_vendor_id,
    'Scheduling Approved',
    'Your global scheduling configuration has been approved and is now active.',
    'vendor_scheduling_approved',
    FALSE, NOW()
  );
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
  v_msg TEXT;
BEGIN
  UPDATE public.vendor_global_scheduling
  SET status           = 'rejected',
      rejection_reason = p_reason,
      reviewed_by      = auth.uid(),
      reviewed_at      = now(),
      updated_at       = now()
  WHERE vendor_id = p_vendor_id;

  v_msg := CASE
    WHEN TRIM(p_reason) = '' THEN 'Your global scheduling configuration was not approved.'
    ELSE 'Your global scheduling configuration was not approved. Reason: ' || TRIM(p_reason)
  END;

  INSERT INTO notifications (user_type, user_id, title, message, notification_type, is_read, created_at)
  VALUES (
    'vendor', p_vendor_id,
    'Scheduling Not Approved',
    v_msg,
    'vendor_scheduling_rejected',
    FALSE, NOW()
  );
END;
$$;
