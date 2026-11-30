-- Fix: vcs_tax_settings "authenticated_all" policy granted any logged-in user
-- (customers, vendors) full write access to tax settings.
-- Replace with separate read (all authenticated) and write (admin-only) policies.

DROP POLICY IF EXISTS "authenticated_all" ON public.vcs_tax_settings;

-- All authenticated users can read (customers need this for checkout tax calc).
CREATE POLICY "authenticated_read" ON public.vcs_tax_settings
  FOR SELECT TO authenticated USING (true);

-- Only admin users can insert, update, or delete.
CREATE POLICY "admin_write" ON public.vcs_tax_settings
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM admin_users
      WHERE auth_user_id = auth.uid() AND is_active = TRUE
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM admin_users
      WHERE auth_user_id = auth.uid() AND is_active = TRUE
    )
  );
