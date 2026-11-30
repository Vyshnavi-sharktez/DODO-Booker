-- vendor_global_scheduling
-- One row per vendor; status lifecycle: pending → approved | rejected.
-- Vendors submit scheduling configs; admin approves/rejects.
-- Customer slot resolution uses ONLY approved rows.

CREATE TABLE IF NOT EXISTS public.vendor_global_scheduling (
  id                    UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  vendor_id             UUID        NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
  is_enabled            BOOLEAN     NOT NULL DEFAULT false,
  working_days          INTEGER[]   NOT NULL DEFAULT '{1,2,3,4,5}',
  max_bookings_per_slot INTEGER     NOT NULL DEFAULT 5 CHECK (max_bookings_per_slot > 0),
  slots                 TEXT[]      NOT NULL DEFAULT '{}',
  slot_start_time       TEXT,
  slot_end_time         TEXT,
  slot_interval_hours   INTEGER     NOT NULL DEFAULT 0,
  slot_interval_minutes INTEGER     NOT NULL DEFAULT 30,
  status                TEXT        NOT NULL DEFAULT 'pending'
                                    CHECK (status IN ('pending', 'approved', 'rejected')),
  rejection_reason      TEXT,
  reviewed_by           UUID,
  reviewed_at           TIMESTAMPTZ,
  created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (vendor_id)
);

CREATE INDEX IF NOT EXISTS idx_vgs_vendor_status
  ON public.vendor_global_scheduling (vendor_id, status);

-- ── RLS ───────────────────────────────────────────────────────────────────────

ALTER TABLE public.vendor_global_scheduling ENABLE ROW LEVEL SECURITY;

-- Admin: full access
CREATE POLICY "vgs_admin_all" ON public.vendor_global_scheduling
  FOR ALL TO authenticated
  USING (EXISTS (SELECT 1 FROM public.admin_users WHERE id = auth.uid()))
  WITH CHECK (EXISTS (SELECT 1 FROM public.admin_users WHERE id = auth.uid()));

-- Vendor: read and write own row only
CREATE POLICY "vgs_vendor_own" ON public.vendor_global_scheduling
  FOR ALL TO authenticated
  USING (
    vendor_id IN (
      SELECT id FROM public.vendors WHERE auth_user_id = auth.uid()
    )
  )
  WITH CHECK (
    vendor_id IN (
      SELECT id FROM public.vendors WHERE auth_user_id = auth.uid()
    )
  );

-- Anon + authenticated customers: read approved rows for slot resolution
CREATE POLICY "vgs_public_read_approved" ON public.vendor_global_scheduling
  FOR SELECT TO anon, authenticated
  USING (status = 'approved');

-- ── RPCs ──────────────────────────────────────────────────────────────────────

-- Vendor submits (upsert → always resets to pending)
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
  v_row public.vendor_global_scheduling;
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
  RETURN v_row;
END;
$$;

-- Admin approves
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
END;
$$;

-- Admin rejects
CREATE OR REPLACE FUNCTION admin_reject_vendor_global_scheduling(
  p_vendor_id UUID,
  p_reason    TEXT DEFAULT ''
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.vendor_global_scheduling
  SET status           = 'rejected',
      rejection_reason = p_reason,
      reviewed_by      = auth.uid(),
      reviewed_at      = now(),
      updated_at       = now()
  WHERE vendor_id = p_vendor_id;
END;
$$;
