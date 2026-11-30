-- Fix ensure_vendor_created: when a soft-deleted vendor row (deleted_at IS NOT NULL)
-- is found for the same phone, hard-delete it first so the vendor gets a completely
-- fresh account instead of seeing "Account Deactivated".
--
-- Also cleans up all existing soft-deleted vendor rows left by the old soft-delete flow.

-- ── Helper: hard-delete a vendor and all related data ────────────────────────

CREATE OR REPLACE FUNCTION _hard_delete_vendor(p_vendor_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Clear all child tables of bookings for this vendor (explicit, regardless of CASCADE).
  DELETE FROM vendor_settlement_bookings
  WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = p_vendor_id);
  DELETE FROM refund_requests
  WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = p_vendor_id);
  DELETE FROM booking_items
  WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = p_vendor_id);
  DELETE FROM booking_images
  WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = p_vendor_id);
  DELETE FROM booking_addons
  WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = p_vendor_id);
  DELETE FROM booking_payments
  WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = p_vendor_id);
  DELETE FROM invoices
  WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = p_vendor_id);

  -- Direct vendor_id references that are not ON DELETE CASCADE from vendors.
  DELETE FROM booking_assignments WHERE vendor_id = p_vendor_id;
  DELETE FROM customer_reviews    WHERE vendor_id = p_vendor_id;
  DELETE FROM withdrawal_requests WHERE vendor_id = p_vendor_id;
  DELETE FROM vendor_documents    WHERE vendor_id = p_vendor_id;
  DELETE FROM vendor_services     WHERE vendor_id = p_vendor_id;
  DELETE FROM vendor_team_members WHERE vendor_id = p_vendor_id;

  DELETE FROM bookings WHERE vendor_id = p_vendor_id;

  -- Vendor row (cascade removes vendor_service_requests, wallet_transactions,
  -- vendor_subscriptions, vendor_subscription_payments, vendor_wallet_topup_attempts,
  -- vendor_categories, vendor_service_areas, availability_blocks, etc.)
  DELETE FROM vendors WHERE id = p_vendor_id;
END;
$$;

-- ── 1. Updated ensure_vendor_created ─────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.ensure_vendor_created(p_phone text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_auth_id    uuid;
  v_vendor_id  uuid;
  v_deleted_at timestamptz;
BEGIN
  v_auth_id := auth.uid();
  IF v_auth_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT id, deleted_at INTO v_vendor_id, v_deleted_at
  FROM   vendors WHERE phone = p_phone LIMIT 1;

  IF v_vendor_id IS NOT NULL THEN
    IF v_deleted_at IS NOT NULL THEN
      -- Soft-deleted row: hard-delete it so the vendor gets a fresh account.
      PERFORM _hard_delete_vendor(v_vendor_id);
      v_vendor_id := NULL;
    ELSE
      -- Active or admin-deactivated (not deleted): re-link and return.
      UPDATE vendors SET auth_user_id = v_auth_id WHERE id = v_vendor_id;
      RETURN v_vendor_id;
    END IF;
  END IF;

  -- No row (or just cleared a soft-deleted one): create fresh vendor.
  INSERT INTO vendors (phone, business_name, is_active, wallet_balance, status, auth_user_id)
  VALUES (p_phone, '', true, 0, 'active', v_auth_id)
  RETURNING id INTO v_vendor_id;

  RETURN v_vendor_id;
END;
$$;

REVOKE ALL ON FUNCTION public.ensure_vendor_created(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ensure_vendor_created(text) TO authenticated;

-- ── 2. Update admin_delete_vendor to use the same helper ─────────────────────

CREATE OR REPLACE FUNCTION public.admin_delete_vendor(p_vendor_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM fn_assert_active_admin();

  IF NOT EXISTS (SELECT 1 FROM vendors WHERE id = p_vendor_id) THEN
    RAISE EXCEPTION 'Vendor % not found', p_vendor_id
      USING ERRCODE = 'P0002';
  END IF;

  PERFORM _hard_delete_vendor(p_vendor_id);

  RETURN jsonb_build_object('action', 'deleted');
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_delete_vendor(UUID) TO authenticated;

-- ── 3. Clean up existing soft-deleted vendor rows ─────────────────────────────

DO $$
DECLARE
  v_vendor_id UUID;
BEGIN
  FOR v_vendor_id IN SELECT id FROM vendors WHERE deleted_at IS NOT NULL LOOP
    PERFORM _hard_delete_vendor(v_vendor_id);
  END LOOP;
END $$;
