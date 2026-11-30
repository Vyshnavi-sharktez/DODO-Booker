-- Complete hard-delete fix:
--  • _hard_delete_vendor: add booking_items + booking_images before bookings
--    (FK RESTRICT constraints fk_booking_items_booking, fk_booking_images_booking)
--  • ensure_vendor_created: detect soft-deleted rows and hard-delete before recreating
--  • admin_delete_vendor: delegate to _hard_delete_vendor
--  • Cleanup DO block: inlined (no function call) to avoid versioning race

-- ── 1. _hard_delete_vendor ────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION _hard_delete_vendor(p_vendor_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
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

  DELETE FROM booking_assignments WHERE vendor_id = p_vendor_id;
  DELETE FROM customer_reviews    WHERE vendor_id = p_vendor_id;
  DELETE FROM withdrawal_requests WHERE vendor_id = p_vendor_id;
  DELETE FROM vendor_documents    WHERE vendor_id = p_vendor_id;
  DELETE FROM vendor_services     WHERE vendor_id = p_vendor_id;
  DELETE FROM vendor_team_members WHERE vendor_id = p_vendor_id;

  DELETE FROM bookings WHERE vendor_id = p_vendor_id;

  -- Vendor row; CASCADE removes vendor_service_requests, wallet_transactions,
  -- vendor_subscriptions, vendor_subscription_payments, vendor_wallet_topup_attempts,
  -- vendor_categories, vendor_service_areas, availability_blocks, etc.
  DELETE FROM vendors WHERE id = p_vendor_id;
END;
$$;

-- ── 2. ensure_vendor_created ──────────────────────────────────────────────────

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
      PERFORM _hard_delete_vendor(v_vendor_id);
      v_vendor_id := NULL;
    ELSE
      UPDATE vendors SET auth_user_id = v_auth_id WHERE id = v_vendor_id;
      RETURN v_vendor_id;
    END IF;
  END IF;

  INSERT INTO vendors (phone, business_name, is_active, wallet_balance, status, auth_user_id)
  VALUES (p_phone, '', true, 0, 'active', v_auth_id)
  RETURNING id INTO v_vendor_id;

  RETURN v_vendor_id;
END;
$$;

REVOKE ALL ON FUNCTION public.ensure_vendor_created(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ensure_vendor_created(text) TO authenticated;

-- ── 3. admin_delete_vendor ────────────────────────────────────────────────────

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

-- ── 4. Clean up existing soft-deleted vendor rows (inlined, no function call) ─

DO $$
DECLARE
  v_id UUID;
BEGIN
  FOR v_id IN SELECT id FROM vendors WHERE deleted_at IS NOT NULL LOOP
    DELETE FROM vendor_settlement_bookings
    WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = v_id);
    DELETE FROM refund_requests
    WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = v_id);
    DELETE FROM booking_items
    WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = v_id);
    DELETE FROM booking_images
    WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = v_id);
    DELETE FROM booking_addons
    WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = v_id);
    DELETE FROM booking_payments
    WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = v_id);
    DELETE FROM invoices
    WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = v_id);
    DELETE FROM booking_assignments WHERE vendor_id = v_id;
    DELETE FROM customer_reviews    WHERE vendor_id = v_id;
    DELETE FROM withdrawal_requests WHERE vendor_id = v_id;
    DELETE FROM vendor_documents    WHERE vendor_id = v_id;
    DELETE FROM vendor_services     WHERE vendor_id = v_id;
    DELETE FROM vendor_team_members WHERE vendor_id = v_id;
    DELETE FROM bookings            WHERE vendor_id = v_id;
    DELETE FROM vendors             WHERE id = v_id;
  END LOOP;
END $$;
