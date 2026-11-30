-- Fix vendor_service_addons RLS
--
-- The original policy used `vendor_id = auth.uid()` which is wrong.
-- vendor_service_requests.vendor_id = vendors.id (not auth.uid()).
-- The correct linkage is vendors.auth_user_id = auth.uid(), matching
-- the pattern established in 20261030000001_vsr_authenticated_policies.sql.
--
-- Without this fix, authenticated vendors get:
--   PostgresException: new row violates row-level security policy
--   for table "vendor_service_addons", code: 42501

DROP POLICY IF EXISTS "vendor_service_addons_vendor_own" ON vendor_service_addons;
CREATE POLICY "vendor_service_addons_vendor_own"
  ON vendor_service_addons
  FOR ALL TO authenticated
  USING (
    custom_service_id IN (
      SELECT vsr.id
        FROM vendor_service_requests vsr
        JOIN vendors v ON v.id = vsr.vendor_id
       WHERE v.auth_user_id = auth.uid()
    )
  )
  WITH CHECK (
    custom_service_id IN (
      SELECT vsr.id
        FROM vendor_service_requests vsr
        JOIN vendors v ON v.id = vsr.vendor_id
       WHERE v.auth_user_id = auth.uid()
    )
  );

-- Also add an anon policy so vendor-app clients that pre-date phone auth
-- (anon role) continue to work, matching the vsr_vendor_insert_anon pattern.
DROP POLICY IF EXISTS "vendor_service_addons_vendor_anon" ON vendor_service_addons;
CREATE POLICY "vendor_service_addons_vendor_anon"
  ON vendor_service_addons
  FOR ALL TO anon
  USING (true)
  WITH CHECK (true);
