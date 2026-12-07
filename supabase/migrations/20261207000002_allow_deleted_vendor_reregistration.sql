-- ─────────────────────────────────────────────────────────────────────────────
-- Migration: 20261207000002_allow_deleted_vendor_reregistration.sql
--
-- Allows a vendor whose profile was permanently deleted by an admin to log in
-- again via phone OTP and start a completely fresh vendor account.
--
-- Changes
-- ═══════
-- 1. ensure_vendor_created — remove P0004 block for deleted vendors.
--    Previously raised ERRCODE P0004 when is_vendor_phone_deleted() returned
--    true, preventing any new vendor row from being created for that phone.
--    Now: if no row exists in vendors (whether the phone was never registered
--    or was previously deleted), a fresh vendor row is inserted with an empty
--    profile.  fn_on_vendor_created fires automatically and creates a matching
--    vendor_wallets (balance = 0) and vendor_settings row.
--
-- 2. fn_clear_deleted_vendor_on_insert — strip phone-based matching from all
--    UPDATE statements and from the deleted_vendors cleanup DELETE.
--
--    WHY the phone-based matching is dangerous
--    ──────────────────────────────────────────
--    When a deleted vendor self-re-registers, ensure_vendor_created inserts a
--    row with a brand-new UUID (gen_random_uuid()).  The old historical records
--    (bookings, booking_assignments, vendor_subscriptions) have vendor_id = NULL
--    and vendor_phone = old_phone.  The phone-based WHERE clauses in the trigger
--    would match those rows and set vendor_id = new_uuid, giving the new account
--    full visibility of the previous vendor's booking history and subscription
--    records via the app's .eq('vendor_id', vendorId) queries.
--
--    admin_reactivate_vendor is unaffected: it re-inserts with the ORIGINAL UUID
--    and pre-links history (via deleted_vendor_id = UUID) BEFORE the INSERT, so
--    all those rows already have vendor_id set when the trigger fires; the
--    WHERE vendor_id IS NULL clauses match nothing and the trigger is a no-op.
--
--    WHY archive cleanup changes to UUID-only
--    ─────────────────────────────────────────
--    The phone-based DELETE FROM deleted_vendors was removing the admin deletion
--    record when a vendor self-re-registered (new UUID).  After this change the
--    archive entry is preserved — admin can still see the deletion history and
--    admin_reactivate_vendor remains callable.  The UUID-only DELETE still fires
--    for admin_reactivate_vendor (same UUID) but that deletion was already done
--    by the reactivation function itself, making it a harmless no-op.
--
-- What is NOT changed
-- ═══════════════════
-- • is_vendor_phone_deleted() — kept intact; still used by admin UI / reporting.
-- • Group B table FKs (wallet_transactions, vendor_settlements, etc.) — already
--   dropped by 20261126000010; old UUID is retained; new vendor never sees them.
-- • service_warranties re-link — already UUID-only; self-registration cannot match.
-- • fn_on_vendor_created — creates vendor_wallets (balance 0) and vendor_settings
--   for every new INSERT; no changes needed.
-- • admin_reactivate_vendor — unaffected; see explanation above.
-- • Existing active vendor login — ensure_vendor_created step 1 (find existing
--   row → UPDATE auth_user_id → return) is unchanged.
-- ─────────────────────────────────────────────────────────────────────────────


-- ── 1. Update ensure_vendor_created ──────────────────────────────────────────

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

  -- Re-link to an existing vendor row (active or deactivated) if one exists.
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

  -- No existing row: create a fresh profile.
  -- Covers both genuinely new and previously-deleted vendors.
  -- fn_on_vendor_created fires automatically and creates vendor_wallets
  -- (available_balance = 0) and vendor_settings.
  -- fn_clear_deleted_vendor_on_insert fires and cleans up the deleted_vendors
  -- archive entry if the same UUID is reused (admin reactivation path only).
  INSERT INTO public.vendors (phone, business_name, is_active, wallet_balance, status, auth_user_id)
  VALUES (p_phone, '', true, 0, 'active', v_auth_id)
  RETURNING id INTO v_vendor_id;

  RETURN v_vendor_id;
END;
$$;

REVOKE ALL ON FUNCTION public.ensure_vendor_created(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ensure_vendor_created(text) TO authenticated;


-- ── 2. Update fn_clear_deleted_vendor_on_insert ───────────────────────────────

CREATE OR REPLACE FUNCTION public.fn_clear_deleted_vendor_on_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Re-link historical records only when the SAME UUID is re-inserted.
  -- This fires as a no-op for admin_reactivate_vendor because that function
  -- already re-links history (via deleted_vendor_id = UUID) before the INSERT,
  -- so vendor_id IS NULL matches nothing by the time the trigger runs.
  --
  -- Phone-based matching has been intentionally removed: it would set
  -- vendor_id = new_uuid on old bookings and subscriptions whenever a
  -- previously-deleted vendor self-registers with a new UUID, exposing the
  -- previous vendor's business history to the new account.

  UPDATE public.bookings
  SET    vendor_id = NEW.id
  WHERE  vendor_id IS NULL
    AND  deleted_vendor_id = NEW.id;

  UPDATE public.booking_assignments
  SET    vendor_id = NEW.id
  WHERE  vendor_id IS NULL
    AND  deleted_vendor_id = NEW.id;

  UPDATE public.service_warranties
  SET    vendor_id = NEW.id
  WHERE  vendor_id IS NULL
    AND  deleted_vendor_id = NEW.id;

  UPDATE public.vendor_subscriptions
  SET    vendor_id = NEW.id
  WHERE  vendor_id IS NULL
    AND  deleted_vendor_id = NEW.id;

  -- Remove archive entry only when the same UUID is reused (admin reactivation).
  -- Self-registration inserts a new UUID so this DELETE matches nothing, and the
  -- deleted_vendors row is preserved for admin history and future reactivation.
  DELETE FROM public.deleted_vendors
  WHERE id = NEW.id;

  RETURN NEW;
END;
$$;
