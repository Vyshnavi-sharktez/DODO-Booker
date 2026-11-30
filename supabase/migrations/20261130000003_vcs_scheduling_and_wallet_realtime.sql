-- =============================================================================
-- Migration: 20261130000003_vcs_scheduling_and_wallet_realtime.sql
-- Purpose:
--   1. Ensure vendor_global_scheduling, catalog_node_configs, global_scheduling,
--      service_scheduling, calendar_schedules, availability_blocks, slot_locks,
--      vendor_wallets, wallet_transactions, vendors, and settings are in the
--      supabase_realtime publication with REPLICA IDENTITY FULL.
--   2. Allow anon and authenticated SELECT on vendor_global_scheduling so
--      Supabase Realtime emits UPDATE events when status transitions away from
--      'approved' (e.g. 'approved' -> 'pending' or 'rejected').
--   3. Update get_vendor_wallet_cod_allowed(p_vendor_id) to read directly from
--      vendor_wallets.available_balance (falling back to vendors.wallet_balance).
-- =============================================================================

DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'vendor_global_scheduling',
    'catalog_node_configs',
    'global_scheduling',
    'service_scheduling',
    'calendar_schedules',
    'availability_blocks',
    'slot_locks',
    'vendor_wallets',
    'wallet_transactions',
    'vendors',
    'settings'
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

-- Allow anon and authenticated SELECT on vendor_global_scheduling so Realtime
-- delivers UPDATE events on status transitions (e.g. approved -> pending/rejected).
-- Customer slot generation explicitly filters .eq('status', 'approved').
DROP POLICY IF EXISTS "vgs_public_read_approved" ON public.vendor_global_scheduling;
CREATE POLICY "vgs_public_read_approved"
  ON public.vendor_global_scheduling FOR SELECT
  TO anon, authenticated
  USING (true);

-- Ensure anon and authenticated can SELECT vendor_wallets and wallet_transactions
-- for Realtime wallet balance change notifications.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'vendor_wallets'
      AND policyname = 'vendor_wallets_realtime_select'
  ) THEN
    CREATE POLICY "vendor_wallets_realtime_select"
      ON public.vendor_wallets FOR SELECT
      TO anon, authenticated
      USING (true);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'wallet_transactions'
      AND policyname = 'wallet_transactions_realtime_select'
  ) THEN
    CREATE POLICY "wallet_transactions_realtime_select"
      ON public.wallet_transactions FOR SELECT
      TO anon, authenticated
      USING (true);
  END IF;
END $$;

-- Update get_vendor_wallet_cod_allowed to read live vendor_wallets.available_balance
-- first, falling back to vendors.wallet_balance.
CREATE OR REPLACE FUNCTION public.get_vendor_wallet_cod_allowed(p_vendor_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_balance NUMERIC;
  v_min_balance NUMERIC;
  v_raw_setting JSONB;
  v_raw_text TEXT;
BEGIN
  IF p_vendor_id IS NULL THEN
    RETURN TRUE;
  END IF;

  SELECT COALESCE(
    (SELECT vw.available_balance FROM public.vendor_wallets vw WHERE vw.vendor_id = p_vendor_id),
    (SELECT v.wallet_balance FROM public.vendors v WHERE v.id = p_vendor_id),
    0
  )
  INTO v_balance;

  SELECT value
  INTO v_raw_setting
  FROM public.settings
  WHERE key = 'wallet_minimum_balance'
  LIMIT 1;

  IF v_raw_setting IS NULL THEN
    v_min_balance := 500;
  ELSE
    v_raw_text := TRIM(BOTH '"' FROM v_raw_setting::TEXT);
    BEGIN
      v_min_balance := v_raw_text::NUMERIC;
    EXCEPTION WHEN OTHERS THEN
      v_min_balance := 500;
    END;
  END IF;

  RETURN COALESCE(v_balance, 0) >= COALESCE(v_min_balance, 500);
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_vendor_wallet_cod_allowed(UUID) TO anon, authenticated, service_role;
