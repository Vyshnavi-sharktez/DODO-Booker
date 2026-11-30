-- Replace soft-delete logic with always-hard-delete.
-- Vendor + all related data is wiped; auth.users row is preserved so the
-- phone number still works — the next OTP login creates a fresh vendor record.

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

  -- 1. Records that RESTRICT-block booking deletion — delete them first.
  DELETE FROM vendor_settlement_bookings
  WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = p_vendor_id);

  DELETE FROM refund_requests
  WHERE  booking_id IN (SELECT id FROM bookings WHERE vendor_id = p_vendor_id);

  -- 2. Direct vendor_id references that are not CASCADE.
  DELETE FROM booking_assignments WHERE vendor_id = p_vendor_id;
  DELETE FROM customer_reviews    WHERE vendor_id = p_vendor_id;
  DELETE FROM withdrawal_requests WHERE vendor_id = p_vendor_id;
  DELETE FROM vendor_documents    WHERE vendor_id = p_vendor_id;
  DELETE FROM vendor_services     WHERE vendor_id = p_vendor_id;
  DELETE FROM vendor_team_members WHERE vendor_id = p_vendor_id;

  -- 3. Bookings (booking_addons, booking_images, booking_payments,
  --    vendor_location_logs, etc. all CASCADE from bookings).
  DELETE FROM bookings WHERE vendor_id = p_vendor_id;

  -- 4. Vendor row — CASCADE removes: vendor_service_requests, wallet_transactions,
  --    vendor_subscriptions, vendor_subscription_payments, vendor_wallet_topup_attempts,
  --    vendor_categories, vendor_service_areas, availability_blocks, instahelp data, etc.
  DELETE FROM vendors WHERE id = p_vendor_id;

  RETURN jsonb_build_object('action', 'deleted');
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_delete_vendor(UUID) TO authenticated;
