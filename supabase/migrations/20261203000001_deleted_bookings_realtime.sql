-- Enable Realtime on deleted_bookings so the admin Restore Bin page
-- updates live when any admin archives, restores, or purges a booking.

ALTER TABLE public.deleted_bookings REPLICA IDENTITY FULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'deleted_bookings'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.deleted_bookings;
  END IF;
END $$;

-- Admin panel reads this table via SECURITY DEFINER RPCs, but Supabase
-- Realtime v2.9+ requires a SELECT policy on the table itself to deliver
-- events under the authenticated key.
ALTER TABLE public.deleted_bookings ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename  = 'deleted_bookings'
      AND policyname = 'deleted_bookings_realtime_select'
  ) THEN
    CREATE POLICY "deleted_bookings_realtime_select"
      ON public.deleted_bookings
      FOR SELECT
      TO authenticated
      USING (
        EXISTS (
          SELECT 1 FROM admin_users
          WHERE admin_users.auth_user_id = auth.uid()
            AND admin_users.is_active = TRUE
        )
      );
  END IF;
END $$;
