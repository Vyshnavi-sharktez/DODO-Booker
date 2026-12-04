-- ============================================================
-- Restore customer read access on coupons.
-- The original "Customers read active coupons" policy from
-- 20260611000003 is no longer present in the database.
-- Recreating it here, now updated to cover both admin coupons
-- (vendor_id IS NULL) and vendor-owned coupons.
-- ============================================================

DROP POLICY IF EXISTS "Customers read active coupons" ON public.coupons;

CREATE POLICY "Customers read active coupons" ON public.coupons
  FOR SELECT
  TO anon, authenticated
  USING (
    is_active  = TRUE
    AND (valid_from IS NULL OR valid_from <= CURRENT_DATE)
    AND (valid_to   IS NULL OR valid_to   >= CURRENT_DATE)
  );
