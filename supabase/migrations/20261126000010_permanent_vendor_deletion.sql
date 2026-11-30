-- ─────────────────────────────────────────────────────────────────────────────
-- Migration: 20261126000010_permanent_vendor_deletion.sql
--
-- Permanent Vendor Deletion with Complete Historical Data Preservation,
-- Session Revocation, and Re-registration Prevention.
--
-- What this migration does:
--   1. Creates `public.deleted_vendors` archive table to store deleted vendor
--      identity/details and block unauthorized re-registration or login.
--   2. Adds vendor snapshot columns (`deleted_vendor_id`, `vendor_name`,
--      `vendor_phone`, `vendor_number`) to historical tables (`bookings`,
--      `booking_assignments`, `service_warranties`, `vendor_subscriptions`,
--      `vendor_subscription_payments`, `wallet_transactions`,
--      `vendor_wallet_topup_attempts`, `customer_reviews`,
--      `withdrawal_requests`).
--   3. Safely reconfigures foreign keys referencing `public.vendors(id)`:
--      • PostgREST-joined historical tables (`bookings`, `booking_assignments`,
--        `service_warranties`, `vendor_subscriptions`, `amc_contracts`,
--        `customer_questions`) use `ON DELETE SET NULL` (with nullable
--        `vendor_id`) so PostgREST `vendors(...)` embedded joins continue to
--        work without cascading deletion.
--      • Pure historical/financial ledger tables (`wallet_transactions`,
--        `vendor_wallet_topup_attempts`, `vendor_settlements`,
--        `vendor_subscription_payments`, `customer_reviews`,
--        `withdrawal_requests`, `vendor_location_logs`,
--        `gps_cancellation_audits`) drop their direct FK to `public.vendors(id)`
--        so rows are never cascade-deleted and keep their original `vendor_id`.
--      • Operational vendor tables use `ON DELETE CASCADE`.
--   4. Replaces `admin_delete_vendor(p_vendor_id)`:
--      • Snapshots vendor name/phone/number/id onto all historical records.
--      • Archives the vendor into `public.deleted_vendors`.
--      • Revokes the vendor's active Supabase Auth sessions & refresh tokens
--        and removes their FCM device tokens.
--      • Permanently removes the vendor row from `public.vendors`.
--   5. Updates `ensure_vendor_created(p_phone)` and adds
--      `is_vendor_phone_deleted(p_phone)` to block deleted vendors from
--      automatically recreating an account or re-registering via OTP unless an
--      admin explicitly reactivates them.
--   6. Adds `admin_reactivate_vendor(p_vendor_id)` and
--      `admin_fetch_deleted_vendors()`, plus an `AFTER INSERT ON vendors`
--      trigger so admin reactivation restores access and re-links history.
-- ─────────────────────────────────────────────────────────────────────────────

-- ── 1. Archive table: public.deleted_vendors ──────────────────────────────────

CREATE TABLE IF NOT EXISTS public.deleted_vendors (
  id                UUID          PRIMARY KEY,
  vendor_number     TEXT,
  business_name     TEXT          NOT NULL DEFAULT '',
  owner_name        TEXT,
  phone             TEXT          NOT NULL,
  email             TEXT,
  city              TEXT,
  address           TEXT,
  auth_user_id      UUID,
  wallet_balance    NUMERIC(12,2) NOT NULL DEFAULT 0,
  vendor_data       JSONB         NOT NULL DEFAULT '{}',
  deleted_at        TIMESTAMPTZ   NOT NULL DEFAULT now(),
  deleted_by        UUID          REFERENCES auth.users(id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS idx_deleted_vendors_phone
  ON public.deleted_vendors (phone);

CREATE INDEX IF NOT EXISTS idx_deleted_vendors_deleted_at
  ON public.deleted_vendors (deleted_at DESC);

ALTER TABLE public.deleted_vendors ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "service_role_all_deleted_vendors" ON public.deleted_vendors;
CREATE POLICY "service_role_all_deleted_vendors"
  ON public.deleted_vendors FOR ALL
  TO service_role
  USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "admin_select_deleted_vendors" ON public.deleted_vendors;
CREATE POLICY "admin_select_deleted_vendors"
  ON public.deleted_vendors FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.admin_users
      WHERE auth_user_id = auth.uid()
        AND is_active = TRUE
    )
  );

-- ── 2. Snapshot columns on historical tables ──────────────────────────────────

ALTER TABLE public.bookings
  ADD COLUMN IF NOT EXISTS deleted_vendor_id UUID,
  ADD COLUMN IF NOT EXISTS vendor_name       TEXT,
  ADD COLUMN IF NOT EXISTS vendor_phone      TEXT,
  ADD COLUMN IF NOT EXISTS vendor_number     TEXT;

CREATE INDEX IF NOT EXISTS idx_bookings_deleted_vendor_id
  ON public.bookings (deleted_vendor_id)
  WHERE deleted_vendor_id IS NOT NULL;

ALTER TABLE public.booking_assignments
  ADD COLUMN IF NOT EXISTS deleted_vendor_id UUID,
  ADD COLUMN IF NOT EXISTS vendor_name       TEXT,
  ADD COLUMN IF NOT EXISTS vendor_phone      TEXT,
  ADD COLUMN IF NOT EXISTS vendor_number     TEXT;

ALTER TABLE public.service_warranties
  ADD COLUMN IF NOT EXISTS deleted_vendor_id UUID,
  ADD COLUMN IF NOT EXISTS vendor_name       TEXT;

ALTER TABLE public.vendor_subscriptions
  ADD COLUMN IF NOT EXISTS deleted_vendor_id UUID,
  ADD COLUMN IF NOT EXISTS vendor_name       TEXT,
  ADD COLUMN IF NOT EXISTS vendor_phone      TEXT,
  ADD COLUMN IF NOT EXISTS vendor_number     TEXT;

ALTER TABLE public.vendor_subscription_payments
  ADD COLUMN IF NOT EXISTS vendor_name       TEXT;

ALTER TABLE public.wallet_transactions
  ADD COLUMN IF NOT EXISTS vendor_name       TEXT;

ALTER TABLE public.vendor_wallet_topup_attempts
  ADD COLUMN IF NOT EXISTS vendor_name       TEXT;

ALTER TABLE public.customer_reviews
  ADD COLUMN IF NOT EXISTS vendor_name       TEXT;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'withdrawal_requests'
  ) THEN
    ALTER TABLE public.withdrawal_requests
      ADD COLUMN IF NOT EXISTS vendor_name TEXT;
  END IF;
END $$;

-- ── 3. Reconfigure Foreign Keys referencing public.vendors(id) ────────────────
--
-- Group A (PostgREST-joined historical tables):
--   bookings, booking_assignments, service_warranties, vendor_subscriptions,
--   amc_contracts, customer_questions
--   → Ensure referencing column is nullable and FK is ON DELETE SET NULL.
--
-- Group B (Pure historical/ledger tables — no PostgREST embedded vendors join):
--   customer_reviews, wallet_transactions, vendor_wallet_topup_attempts,
--   vendor_settlements, vendor_subscription_payments, withdrawal_requests,
--   vendor_location_logs, gps_cancellation_audits, call_sessions,
--   refund_requests, refund_transactions
--   → Drop FK to public.vendors(id) so vendor_id stays populated with the
--     vendor's UUID and rows are never cascade-deleted or blocked.
--
-- Group C (Operational vendor tables):
--   Any other table referencing public.vendors(id)
--   → Ensure FK is ON DELETE CASCADE so deleting the vendor row never hits
--     a NO ACTION / RESTRICT constraint.

DO $$
DECLARE
  r RECORD;
BEGIN
  -- First, ensure nullable vendor_id on Group A tables.
  ALTER TABLE public.bookings             ALTER COLUMN vendor_id DROP NOT NULL;
  ALTER TABLE public.booking_assignments  ALTER COLUMN vendor_id DROP NOT NULL;
  ALTER TABLE public.service_warranties   ALTER COLUMN vendor_id DROP NOT NULL;
  ALTER TABLE public.vendor_subscriptions ALTER COLUMN vendor_id DROP NOT NULL;

  FOR r IN
    SELECT
      c.conname                                     AS constraint_name,
      cls.relname                                   AS table_name,
      att.attname                                   AS column_name,
      c.confdeltype                                 AS delete_type
    FROM pg_constraint c
    JOIN pg_class cls      ON cls.oid = c.conrelid
    JOIN pg_namespace nsp  ON nsp.oid = cls.relnamespace
    JOIN pg_attribute att  ON att.attrelid = c.conrelid
                          AND att.attnum = ANY(c.conkey)
    WHERE c.contype = 'f'
      AND nsp.nspname = 'public'
      AND c.confrelid = 'public.vendors'::regclass
  LOOP
    IF r.table_name IN (
      'bookings',
      'booking_assignments',
      'service_warranties',
      'vendor_subscriptions',
      'amc_contracts',
      'customer_questions'
    ) THEN
      -- Make sure column is nullable
      EXECUTE format(
        'ALTER TABLE public.%I ALTER COLUMN %I DROP NOT NULL',
        r.table_name, r.column_name
      );
      -- Convert to ON DELETE SET NULL ('n') if not already
      IF r.delete_type IS DISTINCT FROM 'n' THEN
        EXECUTE format(
          'ALTER TABLE public.%I DROP CONSTRAINT %I',
          r.table_name, r.constraint_name
        );
        EXECUTE format(
          'ALTER TABLE public.%I ADD CONSTRAINT %I FOREIGN KEY (%I) REFERENCES public.vendors(id) ON DELETE SET NULL',
          r.table_name, r.constraint_name, r.column_name
        );
      END IF;

    ELSIF r.table_name IN (
      'customer_reviews',
      'wallet_transactions',
      'vendor_wallet_topup_attempts',
      'vendor_settlements',
      'vendor_subscription_payments',
      'withdrawal_requests',
      'vendor_location_logs',
      'gps_cancellation_audits',
      'call_sessions',
      'refund_requests',
      'refund_transactions'
    ) THEN
      -- Drop FK so historical ledger rows keep their vendor_id UUID intact
      EXECUTE format(
        'ALTER TABLE public.%I DROP CONSTRAINT %I',
        r.table_name, r.constraint_name
      );

    ELSE
      -- Operational vendor tables: ensure ON DELETE CASCADE ('c')
      IF r.delete_type IS DISTINCT FROM 'c' AND r.delete_type IS DISTINCT FROM 'n' THEN
        EXECUTE format(
          'ALTER TABLE public.%I DROP CONSTRAINT %I',
          r.table_name, r.constraint_name
        );
        EXECUTE format(
          'ALTER TABLE public.%I ADD CONSTRAINT %I FOREIGN KEY (%I) REFERENCES public.vendors(id) ON DELETE CASCADE',
          r.table_name, r.constraint_name, r.column_name
        );
      END IF;
    END IF;
  END LOOP;
END $$;

-- ── 4. Allow active admins in fn_check_vendor_active_on_booking_update ────────

CREATE OR REPLACE FUNCTION public.fn_check_vendor_active_on_booking_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Allow service_role and active admins unconditionally.
  IF current_setting('role', true) = 'service_role' THEN
    RETURN NEW;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE auth_user_id = auth.uid()
      AND is_active = TRUE
  ) THEN
    RETURN NEW;
  END IF;

  -- Only check when a vendor is assigned.
  IF NEW.vendor_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.vendors
    WHERE id = NEW.vendor_id
      AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Your account has been deactivated. Please contact DODO support.'
      USING ERRCODE = 'P0003';
  END IF;

  RETURN NEW;
END;
$$;

-- ── 5. Remove dangerous _hard_delete_vendor that wiped history ────────────────

DROP FUNCTION IF EXISTS public._hard_delete_vendor(UUID);

-- ── 6. Check if a phone belongs to a deleted vendor ───────────────────────────

CREATE OR REPLACE FUNCTION public.is_vendor_phone_deleted(p_phone text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.deleted_vendors dv
    WHERE dv.phone = p_phone
       OR ltrim(dv.phone, '+') = ltrim(p_phone, '+')
  )
  AND NOT EXISTS (
    SELECT 1 FROM public.vendors v
    WHERE v.phone = p_phone
       OR ltrim(v.phone, '+') = ltrim(p_phone, '+')
  )
  AND NOT EXISTS (
    SELECT 1 FROM public.dodo_teams dt
    WHERE dt.phone = p_phone
       OR ltrim(dt.phone, '+') = ltrim(p_phone, '+')
  );
$$;

REVOKE ALL ON FUNCTION public.is_vendor_phone_deleted(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_vendor_phone_deleted(text) TO anon, authenticated;

-- ── 7. Updated ensure_vendor_created (blocks deleted vendors) ─────────────────

CREATE OR REPLACE FUNCTION public.ensure_vendor_created(p_phone text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_auth_id   uuid;
  v_vendor_id uuid;
BEGIN
  v_auth_id := auth.uid();
  IF v_auth_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  -- 1. If an active or deactivated vendor row exists in vendors, re-link and return.
  SELECT id INTO v_vendor_id
  FROM   public.vendors
  WHERE  phone = p_phone
     OR  ltrim(phone, '+') = ltrim(p_phone, '+')
  LIMIT 1;

  IF v_vendor_id IS NOT NULL THEN
    UPDATE public.vendors
    SET    auth_user_id = v_auth_id
    WHERE  id = v_vendor_id;
    RETURN v_vendor_id;
  END IF;

  -- 2. Block deleted vendors from automatically recreating an account or re-registering.
  IF public.is_vendor_phone_deleted(p_phone) THEN
    RAISE EXCEPTION 'Your vendor account has been deleted. Please contact DODO support.'
      USING ERRCODE = 'P0004';
  END IF;

  -- 3. Genuinely new registrant: create a minimal vendor record.
  INSERT INTO public.vendors (phone, business_name, is_active, wallet_balance, status, auth_user_id)
  VALUES (p_phone, '', true, 0, 'active', v_auth_id)
  RETURNING id INTO v_vendor_id;

  RETURN v_vendor_id;
END;
$$;

REVOKE ALL ON FUNCTION public.ensure_vendor_created(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ensure_vendor_created(text) TO authenticated;

-- ── 8. Core archive + permanent delete helper ─────────────────────────────────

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

  -- Read current wallet balance before operational vendor_wallets row is removed.
  SELECT COALESCE(available_balance, v_vendor.wallet_balance, 0)
  INTO   v_wallet_balance
  FROM   public.vendor_wallets
  WHERE  vendor_id = p_vendor_id;

  IF NOT FOUND THEN
    v_wallet_balance := COALESCE(v_vendor.wallet_balance, 0);
  END IF;

  -- 1. Archive the vendor row in public.deleted_vendors.
  DELETE FROM public.deleted_vendors
  WHERE (phone = v_vendor.phone OR ltrim(phone, '+') = ltrim(v_vendor.phone, '+'))
    AND id <> p_vendor_id;

  INSERT INTO public.deleted_vendors (
    id,
    vendor_number,
    business_name,
    owner_name,
    phone,
    email,
    city,
    address,
    auth_user_id,
    wallet_balance,
    vendor_data,
    deleted_at,
    deleted_by
  ) VALUES (
    v_vendor.id,
    v_vendor.vendor_number,
    COALESCE(v_vendor.business_name, ''),
    v_vendor.owner_name,
    v_vendor.phone,
    v_vendor.email,
    v_vendor.city,
    v_vendor.address,
    v_vendor.auth_user_id,
    v_wallet_balance,
    to_jsonb(v_vendor),
    now(),
    p_deleted_by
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

  -- 2. Backfill booking_items.service_name for any custom services owned by this
  --    vendor before vendor_service_requests are removed.
  UPDATE public.booking_items bi
  SET    service_name = vsr.service_name
  FROM   public.vendor_service_requests vsr
  WHERE  bi.custom_service_id = vsr.id
    AND  vsr.vendor_id = p_vendor_id
    AND  (bi.service_name IS NULL OR TRIM(bi.service_name) = '');

  -- 3. Snapshot vendor identity/details onto all historical tables.

  -- 3a. bookings
  UPDATE public.bookings
  SET    deleted_vendor_id = p_vendor_id,
         vendor_name       = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name),
         vendor_phone      = COALESCE(NULLIF(TRIM(vendor_phone), ''), v_vendor.phone),
         vendor_number     = COALESCE(NULLIF(TRIM(vendor_number), ''), v_vendor.vendor_number),
         vendor_id         = NULL
  WHERE  vendor_id = p_vendor_id;

  -- 3b. booking_assignments
  UPDATE public.booking_assignments
  SET    deleted_vendor_id = p_vendor_id,
         vendor_name       = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name),
         vendor_phone      = COALESCE(NULLIF(TRIM(vendor_phone), ''), v_vendor.phone),
         vendor_number     = COALESCE(NULLIF(TRIM(vendor_number), ''), v_vendor.vendor_number),
         vendor_id         = NULL
  WHERE  vendor_id = p_vendor_id;

  -- 3c. service_warranties
  UPDATE public.service_warranties
  SET    deleted_vendor_id = p_vendor_id,
         vendor_name       = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name),
         vendor_id         = NULL
  WHERE  vendor_id = p_vendor_id;

  -- 3d. vendor_subscriptions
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

  -- 3e. vendor_subscription_payments (keeps vendor_id UUID intact)
  UPDATE public.vendor_subscription_payments
  SET    vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name)
  WHERE  vendor_id = p_vendor_id;

  -- 3f. wallet_transactions (keeps vendor_id UUID intact)
  UPDATE public.wallet_transactions
  SET    vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name)
  WHERE  vendor_id = p_vendor_id;

  -- 3g. vendor_wallet_topup_attempts (keeps vendor_id UUID intact)
  UPDATE public.vendor_wallet_topup_attempts
  SET    vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name)
  WHERE  vendor_id = p_vendor_id;

  -- 3h. customer_reviews (keeps vendor_id UUID intact)
  UPDATE public.customer_reviews
  SET    vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''), v_display_name)
  WHERE  vendor_id = p_vendor_id;

  -- 3i. vendor_settlements (keeps vendor_id UUID intact, ensures vendor_name is non-empty)
  UPDATE public.vendor_settlements
  SET    vendor_name = v_display_name
  WHERE  vendor_id = p_vendor_id
    AND  (vendor_name IS NULL OR TRIM(vendor_name) = '');

  -- 3j. withdrawal_requests (if present)
  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'withdrawal_requests'
  ) THEN
    EXECUTE 'UPDATE public.withdrawal_requests SET vendor_name = COALESCE(NULLIF(TRIM(vendor_name), ''''), $1) WHERE vendor_id = $2'
      USING v_display_name, p_vendor_id;
  END IF;

  -- 4. Revoke active Supabase Auth sessions & push device tokens.
  BEGIN
    FOR v_uid IN
      SELECT DISTINCT u.id
      FROM   auth.users u
      WHERE  u.id = v_vendor.auth_user_id
         OR  u.phone = v_vendor.phone
         OR  ltrim(COALESCE(u.phone, ''), '+') = ltrim(COALESCE(v_vendor.phone, ''), '+')
    LOOP
      BEGIN
        DELETE FROM auth.refresh_tokens WHERE user_id = v_uid::text;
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

  -- 5. Remove operational vendor records (history is already detached/preserved).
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

  -- 6. Permanently delete the vendor row from public.vendors.
  DELETE FROM public.vendors WHERE id = p_vendor_id;
END;
$$;

REVOKE ALL ON FUNCTION public._archive_and_delete_vendor(UUID, UUID) FROM PUBLIC, anon, authenticated;

-- ── 9. Public RPC: admin_delete_vendor ────────────────────────────────────────

DROP FUNCTION IF EXISTS public.admin_delete_vendor(UUID);

CREATE OR REPLACE FUNCTION public.admin_delete_vendor(p_vendor_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM fn_assert_active_admin();

  PERFORM public._archive_and_delete_vendor(p_vendor_id, auth.uid());

  RETURN jsonb_build_object(
    'action',    'deleted',
    'vendor_id', p_vendor_id
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_delete_vendor(UUID) TO authenticated;

-- ── 10. Public RPCs: admin_fetch_deleted_vendors & admin_reactivate_vendor ────

CREATE OR REPLACE FUNCTION public.admin_fetch_deleted_vendors()
RETURNS SETOF public.deleted_vendors
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM fn_assert_active_admin();

  RETURN QUERY
  SELECT *
  FROM   public.deleted_vendors
  ORDER  BY deleted_at DESC;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_fetch_deleted_vendors() TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_reactivate_vendor(p_vendor_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_del  public.deleted_vendors%ROWTYPE;
  v_data JSONB;
BEGIN
  PERFORM fn_assert_active_admin();

  SELECT * INTO v_del
  FROM   public.deleted_vendors
  WHERE  id = p_vendor_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Deleted vendor % not found', p_vendor_id
      USING ERRCODE = 'P0002';
  END IF;

  v_data := COALESCE(v_del.vendor_data, '{}'::jsonb);

  -- Re-insert vendor into public.vendors with active status.
  INSERT INTO public.vendors (
    id,
    vendor_number,
    business_name,
    owner_name,
    phone,
    email,
    city,
    address,
    status,
    is_active,
    rating,
    wallet_balance,
    profile_image_url,
    latitude,
    longitude,
    commission_rate,
    is_preferred_vendor,
    preferred_vendor_fee,
    is_online,
    tier_id
  ) VALUES (
    v_del.id,
    v_del.vendor_number,
    COALESCE(v_del.business_name, ''),
    v_del.owner_name,
    v_del.phone,
    COALESCE(v_del.email, ''),
    COALESCE(v_del.city, ''),
    v_del.address,
    'active',
    TRUE,
    (v_data->>'rating')::NUMERIC,
    COALESCE(v_del.wallet_balance, 0),
    v_data->>'profile_image_url',
    (v_data->>'latitude')::DOUBLE PRECISION,
    (v_data->>'longitude')::DOUBLE PRECISION,
    COALESCE((v_data->>'commission_rate')::NUMERIC, 0),
    COALESCE((v_data->>'is_preferred_vendor')::BOOLEAN, FALSE),
    COALESCE((v_data->>'preferred_vendor_fee')::NUMERIC, 0),
    TRUE,
    CASE
      WHEN (v_data->>'tier_id') IS NOT NULL
       AND EXISTS (SELECT 1 FROM public.vendor_tiers WHERE id = (v_data->>'tier_id')::UUID)
      THEN (v_data->>'tier_id')::UUID
      ELSE NULL
    END
  )
  ON CONFLICT (id) DO UPDATE SET
    is_active  = TRUE,
    status     = 'active',
    deleted_at = NULL;

  -- Restore wallet balance in vendor_wallets (created by fn_on_vendor_created trigger).
  INSERT INTO public.vendor_wallets (vendor_id, available_balance)
  VALUES (v_del.id, COALESCE(v_del.wallet_balance, 0))
  ON CONFLICT (vendor_id) DO UPDATE SET
    available_balance = EXCLUDED.available_balance,
    updated_at        = now();

  -- Re-link historical records back to the reactivated vendor row.
  UPDATE public.bookings
  SET    vendor_id = v_del.id
  WHERE  deleted_vendor_id = v_del.id
    AND  vendor_id IS NULL;

  UPDATE public.booking_assignments
  SET    vendor_id = v_del.id
  WHERE  deleted_vendor_id = v_del.id
    AND  vendor_id IS NULL;

  UPDATE public.service_warranties
  SET    vendor_id = v_del.id
  WHERE  deleted_vendor_id = v_del.id
    AND  vendor_id IS NULL;

  UPDATE public.vendor_subscriptions
  SET    vendor_id = v_del.id
  WHERE  deleted_vendor_id = v_del.id
    AND  vendor_id IS NULL;

  -- Remove from deleted_vendors archive so the vendor can log in again.
  DELETE FROM public.deleted_vendors
  WHERE id = v_del.id
     OR phone = v_del.phone
     OR ltrim(phone, '+') = ltrim(v_del.phone, '+');

  RETURN jsonb_build_object(
    'action',    'reactivated',
    'vendor_id', v_del.id
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_reactivate_vendor(UUID) TO authenticated;

-- ── 11. Trigger: unblock deleted_vendors when admin inserts a vendor ──────────

CREATE OR REPLACE FUNCTION public.fn_clear_deleted_vendor_on_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Re-link any orphaned history matching this phone or ID
  UPDATE public.bookings
  SET    vendor_id = NEW.id
  WHERE  vendor_id IS NULL
    AND  (deleted_vendor_id = NEW.id
          OR vendor_phone = NEW.phone
          OR ltrim(COALESCE(vendor_phone, ''), '+') = ltrim(COALESCE(NEW.phone, ''), '+'));

  UPDATE public.booking_assignments
  SET    vendor_id = NEW.id
  WHERE  vendor_id IS NULL
    AND  (deleted_vendor_id = NEW.id
          OR vendor_phone = NEW.phone
          OR ltrim(COALESCE(vendor_phone, ''), '+') = ltrim(COALESCE(NEW.phone, ''), '+'));

  UPDATE public.service_warranties
  SET    vendor_id = NEW.id
  WHERE  vendor_id IS NULL
    AND  deleted_vendor_id = NEW.id;

  UPDATE public.vendor_subscriptions
  SET    vendor_id = NEW.id
  WHERE  vendor_id IS NULL
    AND  (deleted_vendor_id = NEW.id
          OR vendor_phone = NEW.phone
          OR ltrim(COALESCE(vendor_phone, ''), '+') = ltrim(COALESCE(NEW.phone, ''), '+'));

  -- Remove from deleted_vendors archive so the vendor can authenticate
  DELETE FROM public.deleted_vendors
  WHERE id = NEW.id
     OR phone = NEW.phone
     OR ltrim(phone, '+') = ltrim(NEW.phone, '+');

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_vendors_clear_deleted_on_insert ON public.vendors;
CREATE TRIGGER trg_vendors_clear_deleted_on_insert
  AFTER INSERT ON public.vendors
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_clear_deleted_vendor_on_insert();

-- ── 12. Migrate any existing soft-deleted vendors (deleted_at IS NOT NULL) ────

DO $$
DECLARE
  v_id UUID;
BEGIN
  FOR v_id IN SELECT id FROM public.vendors WHERE deleted_at IS NOT NULL LOOP
    PERFORM public._archive_and_delete_vendor(v_id, NULL);
  END LOOP;
END $$;
