-- Fix instahelp_bookings FKs so vendor deletion doesn't block.
-- mode_id and duration_id become nullable + SET NULL so bookings survive
-- when vendor-owned modes/durations are cascade-deleted.

ALTER TABLE public.instahelp_bookings
  ALTER COLUMN mode_id     DROP NOT NULL,
  ALTER COLUMN duration_id DROP NOT NULL;

ALTER TABLE public.instahelp_bookings
  DROP CONSTRAINT IF EXISTS instahelp_bookings_mode_id_fkey;

ALTER TABLE public.instahelp_bookings
  DROP CONSTRAINT IF EXISTS instahelp_bookings_duration_id_fkey;

ALTER TABLE public.instahelp_bookings
  ADD CONSTRAINT instahelp_bookings_mode_id_fkey
    FOREIGN KEY (mode_id) REFERENCES public.instahelp_modes(id) ON DELETE SET NULL;

ALTER TABLE public.instahelp_bookings
  ADD CONSTRAINT instahelp_bookings_duration_id_fkey
    FOREIGN KEY (duration_id) REFERENCES public.instahelp_durations(id) ON DELETE SET NULL;
