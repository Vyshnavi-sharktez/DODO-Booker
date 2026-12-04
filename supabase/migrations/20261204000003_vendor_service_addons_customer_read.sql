-- Allow authenticated customers to read active addons for approved VCS services.
-- Currently only anon, vendors, and admins have policies; logged-in customers
-- are blocked, so VCS addons never appear on the customer side.

DROP POLICY IF EXISTS "vendor_service_addons_customer_read" ON public.vendor_service_addons;

CREATE POLICY "vendor_service_addons_customer_read"
  ON public.vendor_service_addons
  FOR SELECT
  TO authenticated
  USING (
    is_active = TRUE
    AND custom_service_id IN (
      SELECT id FROM public.vendor_service_requests
      WHERE request_type = 'new_service'
        AND status       = 'completed'
        AND is_active    = TRUE
    )
  );
