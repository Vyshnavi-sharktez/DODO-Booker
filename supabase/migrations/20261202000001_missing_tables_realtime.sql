-- =============================================================================
-- Migration: 20261202000001_missing_tables_realtime.sql
-- Purpose:
--   Add tables introduced since the last bulk realtime migration to the
--   supabase_realtime publication and set REPLICA IDENTITY FULL so that all
--   three apps (customer, vendor, admin) can subscribe to live changes.
--
--   Tables added:
--     instahelp_modes            — vendor InstaHelp service modes
--     instahelp_durations        — per-mode booking durations
--     instahelp_slot_config      — per-mode slot configuration
--     instahelp_date_overrides   — per-mode date availability overrides
--     instahelp_included_activities — activities included in a mode
--     instahelp_excluded_activities — activities excluded from a mode
--     cancellation_policies      — admin cancellation fee policies
--     cancellation_policy_slabs  — time-based fee slabs per policy
--     vendor_service_addons      — per-vendor custom service add-ons (VCS)
--     vcs_tax_settings           — VCS-global tax configuration
-- =============================================================================

DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'instahelp_modes',
    'instahelp_durations',
    'instahelp_slot_config',
    'instahelp_date_overrides',
    'instahelp_included_activities',
    'instahelp_excluded_activities',
    'cancellation_policies',
    'cancellation_policy_slabs',
    'vendor_service_addons',
    'vcs_tax_settings'
  ]
  LOOP
    IF EXISTS (
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = tbl
    ) THEN
      IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = tbl
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
      END IF;
      EXECUTE format('ALTER TABLE public.%I REPLICA IDENTITY FULL', tbl);
    END IF;
  END LOOP;
END $$;

-- Ensure anon and authenticated can SELECT these tables so Supabase Realtime
-- delivers events under the anon key (required since Realtime v2.9+).

DO $$
DECLARE
  tbl TEXT;
  pol TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'instahelp_modes',
    'instahelp_durations',
    'instahelp_slot_config',
    'instahelp_date_overrides',
    'instahelp_included_activities',
    'instahelp_excluded_activities',
    'cancellation_policies',
    'cancellation_policy_slabs',
    'vendor_service_addons',
    'vcs_tax_settings'
  ]
  LOOP
    IF EXISTS (
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = tbl
    ) THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
      pol := tbl || '_realtime_select';
      IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = tbl
          AND policyname = pol
      ) THEN
        EXECUTE format(
          'CREATE POLICY %I ON public.%I FOR SELECT TO anon, authenticated USING (true)',
          pol, tbl
        );
      END IF;
    END IF;
  END LOOP;
END $$;
