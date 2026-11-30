-- Fix: submit_vendor_global_scheduling sent one notification per active admin user.
-- Change to a single broadcast row (user_id = NULL) matching all other admin notification patterns.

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
  VALUES (
    'admin', NULL,
    'Global Scheduling Pending Review',
    COALESCE(v_vendor_name, 'A vendor') || ' has submitted a global scheduling configuration for review.',
    'vendor_scheduling_pending',
    FALSE, NOW()
  );

  RETURN v_row;
END;
$$;
