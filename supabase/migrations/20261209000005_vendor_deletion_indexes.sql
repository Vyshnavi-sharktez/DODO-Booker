-- =============================================================================
-- Migration: 20261209000005_vendor_deletion_indexes.sql
-- Purpose:
--   Add missing indexes that make admin_delete_vendor slow for vendors with
--   large booking/wallet histories, and fix a type-cast bug in the
--   auth.refresh_tokens deletion step of _archive_and_delete_vendor.
--
--   1. idx_bookings_vendor_id          — eliminates full table scan +
--      per-row trigger overhead when NULLing vendor_id on all bookings.
--   2. idx_wallet_txn_vendor_id        — eliminates full scan on
--      wallet_transactions snapshot UPDATE.
--   3. idx_booking_items_custom_svc_id — eliminates scan in the
--      booking_items.service_name backfill step.
--   4. Fix _archive_and_delete_vendor: remove ::text cast on v_uid when
--      deleting auth.refresh_tokens (prevents index skip on UUID column).
-- =============================================================================

-- ── 1. bookings.vendor_id ─────────────────────────────────────────────────────
CREATE INDEX IF NOT EXISTS idx_bookings_vendor_id
  ON public.bookings (vendor_id)
  WHERE vendor_id IS NOT NULL;

-- ── 2. wallet_transactions.vendor_id ─────────────────────────────────────────
CREATE INDEX IF NOT EXISTS idx_wallet_txn_vendor_id
  ON public.wallet_transactions (vendor_id)
  WHERE vendor_id IS NOT NULL;

-- ── 3. booking_items.custom_service_id ───────────────────────────────────────
CREATE INDEX IF NOT EXISTS idx_booking_items_custom_service_id
  ON public.booking_items (custom_service_id)
  WHERE custom_service_id IS NOT NULL;

-- ── 4. Fix _archive_and_delete_vendor: UUID cast in refresh_tokens DELETE ─────
-- auth.refresh_tokens.user_id is UUID; the previous v_uid::text cast bypassed
-- the index. Remove the cast so Postgres uses the primary key / index directly.

CREATE OR REPLACE FUNCTION public._archive_and_delete_vendor(
  p_vendor_id  UUID,
  p_deleted_by UUID DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_vendor         public.vendors%ROWTYPE;
  v_wallet_balance NUMERIC(12,2) := 0;
  v_display_name   TEXT;
  v_uid            UUID;
BEGIN
  SELECT * INTO v_vendor
  FROM   public.vendors
  WHERE  id = p_vendor_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Vendor % not found', p_vendor_id
      USING ERRCODE = 'P0002';
  END IF;

  v_display_name := COALESCE(NULLIF(TRIM(v_vendor.business_name), ''), v_vendor.phone, 'Deleted Vendor');

  SELECT COALESCE(available_balance, v_vendor.wallet_balance, 0)
  INTO   v_wallet_balance
  FROM   public.vendor_wallets
  WHERE  vendor_id = p_vendor_id;

  IF NOT FOUND THEN
    v_wallet_balance := COALESCE(v_vendor.wallet_balance, 0);
  END IF;

  -- 1. Archive the vendor row.
  DELETE FROM public.deleted_vendors
  WHERE (phone = v_vendor.phone OR ltrim(phone, '+') = ltrim(v_vendor.phone, '+'))
    AND id <> p_vendor_id;

  INSERT INTO public.deleted_vendors (
    id, vendor_number, business_name, owner_name, phone, email, city, address,
    auth_user_id, wallet_balance, vendor_data, deleted_at, deleted_by
  ) VALUES (
    v_vendor.id, v_vendor.vendor_number, COALESCE(v_vendor.business_name, ''),
    v_vendor.owner_name, v_vendor.phone, v_vendor.email, v_vendor.city, v_vendor.address,
    v_vendor.auth_user_id, v_wallet_balance, to_jsonb(v_vendor), now(), p_deleted_by
  )
  ON CONFLICT (id) DO UPDATE SET
    vendor_number  = EXCLUDED.vendor_number,
    business_name  = EXCLUDED.business_name,
    owner_name     = EXCLUDED.owner_name,
    phone          = EXCLUDED.phone,
    email          = EXCLUDED.email,
    city           = EXCLUDED.city,
    address        = EXCLUDED.address,
    auth_user_id   = EXCLUDED.auth_user_id,
    wallet_balance = EXCLUDED.wallet_balance,
    vendor_data    = EXCLUDED.vendor_data,
    deleted_at     = EXCLUDED.deleted_at,
    deleted_by     = EXCLUDED.deleted_by;

  -- 2. Backfill booking_items.service_name for custom services before deletion.
  UPDATE public.booking_items bi
  SET    service_name = vsr.service_name
  FROM   public.vendor_service_requests vsr
  WHERE  bi.custom_service_id = vsr.id
    AND  vsr.vendor_id = p_vendor_id
    AND  (bi.service_name IS NULL OR TRIM(bi.service_name) = '');

  -- 3. Snapshot vendor identity onto historical tables.
  UPDATE public.bookings
  SET    deleted_vendor_id = p_vendor_id,
         vendor_name       = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name),
         vendor_phone      = COALESCE(NULLIF(TRIM(vendor_phone), ''), v_vendor.phone),
         vendor_number     = COALESCE(NULLIF(TRIM(vendor_number), ''), v_vendor.vendor_number),
         vendor_id         = NULL
  WHERE  vendor_id = p_vendor_id;

  UPDATE public.booking_assignments
  SET    deleted_vendor_id = p_vendor_id,
         vendor_name       = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name),
         vendor_phone      = COALESCE(NULLIF(TRIM(vendor_phone), ''), v_vendor.phone),
         vendor_number     = COALESCE(NULLIF(TRIM(vendor_number), ''), v_vendor.vendor_number),
         vendor_id         = NULL
  WHERE  vendor_id = p_vendor_id;

  UPDATE public.service_warranties
  SET    deleted_vendor_id = p_vendor_id,
         vendor_name       = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name),
         vendor_id         = NULL
  WHERE  vendor_id = p_vendor_id;

  UPDATE public.vendor_subscriptions
  SET    deleted_vendor_id = p_vendor_id,
         vendor_name       = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name),
         vendor_phone      = COALESCE(NULLIF(TRIM(vendor_phone), ''), v_vendor.phone),
         vendor_number     = COALESCE(NULLIF(TRIM(vendor_number), ''), v_vendor.vendor_number),
         status            = CASE
                               WHEN status IN ('active', 'pending', 'pending_payment', 'pending_approval')
                               THEN 'cancelled'
                               ELSE status
                             END,
         vendor_id         = NULL
  WHERE  vendor_id = p_vendor_id;

  UPDATE public.vendor_subscription_payments
  SET    vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name)
  WHERE  vendor_id = p_vendor_id;

  UPDATE public.wallet_transactions
  SET    vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name)
  WHERE  vendor_id = p_vendor_id;

  UPDATE public.vendor_wallet_topup_attempts
  SET    vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name)
  WHERE  vendor_id = p_vendor_id;

  UPDATE public.customer_reviews
  SET    vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name)
  WHERE  vendor_id = p_vendor_id;

  UPDATE public.vendor_settlements
  SET    vendor_name = v_display_name
  WHERE  vendor_id = p_vendor_id
    AND  (vendor_name IS NULL OR TRIM(vendor_name) = '');

  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'withdrawal_requests'
  ) THEN
    EXECUTE 'UPDATE public.withdrawal_requests SET vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''''), $1) WHERE vendor_id = $2'
      USING v_display_name, p_vendor_id;
  END IF;

  -- 4. Revoke auth sessions — use UUID directly (no ::text cast) for index use.
  BEGIN
    FOR v_uid IN
      SELECT DISTINCT u.id
      FROM   auth.users u
      WHERE  u.id = v_vendor.auth_user_id
         OR  u.phone = v_vendor.phone
         OR  ltrim(COALESCE(u.phone, ''), '+') = ltrim(COALESCE(v_vendor.phone, ''), '+')
    LOOP
      BEGIN
        DELETE FROM auth.refresh_tokens WHERE user_id = v_uid;
      EXCEPTION WHEN OTHERS THEN
        NULL;
      END;
      BEGIN
        DELETE FROM auth.sessions WHERE user_id = v_uid;
      EXCEPTION WHEN OTHERS THEN
        NULL;
      END;
    END LOOP;
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;

  BEGIN
    DELETE FROM public.device_tokens
    WHERE user_type = 'vendor'
      AND user_id::text = p_vendor_id::text;
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;

  -- 5. Remove operational vendor records.
  DELETE FROM public.vendor_documents                WHERE vendor_id = p_vendor_id;
  DELETE FROM public.vendor_service_areas            WHERE vendor_id = p_vendor_id;
  DELETE FROM public.vendor_serving_area_assignments WHERE vendor_id = p_vendor_id;
  DELETE FROM public.vendor_services                 WHERE vendor_id = p_vendor_id;
  DELETE FROM public.vendor_service_requests         WHERE vendor_id = p_vendor_id;
  DELETE FROM public.vendor_catalog_nodes            WHERE vendor_id = p_vendor_id;
  DELETE FROM public.vendor_categories               WHERE vendor_id = p_vendor_id;
  DELETE FROM public.vendor_team_members             WHERE vendor_id = p_vendor_id;
  DELETE FROM public.vendor_global_scheduling        WHERE vendor_id = p_vendor_id;
  DELETE FROM public.availability_blocks             WHERE vendor_id = p_vendor_id;
  DELETE FROM public.slot_locks                      WHERE vendor_id = p_vendor_id;
  DELETE FROM public.instahelp_vendor_subscriptions  WHERE vendor_id = p_vendor_id;
  DELETE FROM public.instahelp_modes                 WHERE vendor_id = p_vendor_id;
  DELETE FROM public.vendor_wallets                  WHERE vendor_id = p_vendor_id;

  -- 6. Permanently delete the vendor row.
  DELETE FROM public.vendors WHERE id = p_vendor_id;
END;
$$;

REVOKE ALL ON FUNCTION public._archive_and_delete_vendor(UUID, UUID) FROM PUBLIC, anon, authenticated;
