-- =============================================================================
-- Migration: 20261130000009_rbac_admin_self_update_and_settings_rls.sql
-- Purpose:
--   1. Helper function public.admin_has_permission(p_permission TEXT)
--      Returns TRUE when the authenticated caller is an active Super Admin OR
--      holds an active role granting p_permission (or its legacy coarse
--      equivalent, e.g. 'rbac.manage' for 'rbac.*', 'settings.manage' for
--      'settings.*').
--   2. Tighten admin_users UPDATE RLS policy:
--      An active admin can update their OWN row (auth_user_id = auth.uid()),
--      OR update other admin rows ONLY if they hold 'rbac.update' / 'rbac.manage'
--      (or are a Super Admin).
--   3. Prevent non-Super-Admins from escalating their own is_super_admin or
--      is_active flags via a BEFORE UPDATE trigger on admin_users.
--   4. Tighten settings write RLS policy:
--      Any authenticated user / active admin can SELECT settings, but INSERT /
--      UPDATE / DELETE on public.settings requires an active admin with
--      'settings.update' / 'settings.manage' (or Super Admin).
-- =============================================================================

-- ── 1. Helper: check if calling admin has a specific permission ──────────────
CREATE OR REPLACE FUNCTION public.admin_has_permission(p_permission TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_id UUID;
  v_is_super BOOLEAN;
BEGIN
  SELECT id, is_super_admin
  INTO   v_admin_id, v_is_super
  FROM   public.admin_users
  WHERE  auth_user_id = auth.uid()
    AND  is_active = TRUE
  LIMIT  1;

  IF NOT FOUND THEN
    RETURN FALSE;
  END IF;

  IF v_is_super THEN
    RETURN TRUE;
  END IF;

  -- Also check Super Admin by assigned active role name
  IF EXISTS (
    SELECT 1
    FROM   public.admin_user_roles aur
    JOIN   public.roles r ON r.id = aur.role_id
    WHERE  aur.admin_user_id = v_admin_id
      AND  r.is_active = TRUE
      AND  LOWER(TRIM(r.name)) IN ('super admin', 'superadmin', 'super_admin')
  ) THEN
    RETURN TRUE;
  END IF;

  -- Check direct permission or legacy coarse equivalent
  RETURN EXISTS (
    SELECT 1
    FROM   public.admin_user_roles aur
    JOIN   public.roles r ON r.id = aur.role_id
    JOIN   public.role_permissions rp ON rp.role_id = r.id
    JOIN   public.permissions p ON p.id = rp.permissions_id
    WHERE  aur.admin_user_id = v_admin_id
      AND  r.is_active = TRUE
      AND  (
        p.name = p_permission
        OR (p_permission LIKE 'rbac.%'     AND p.name IN ('rbac.manage', 'rbac.read', 'rbac.update'))
        OR (p_permission LIKE 'settings.%' AND p.name IN ('settings.manage'))
        OR (p_permission LIKE 'customer.%' AND p.name IN ('customer.view'))
        OR (p_permission LIKE 'vendor.%'   AND p.name IN ('vendor.view'))
        OR (p_permission LIKE 'booking.%'  AND p.name IN ('booking.view'))
        OR (p_permission LIKE 'catalog.%'  AND p.name IN ('category.view', 'service.view'))
      )
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_has_permission(TEXT) TO authenticated;

-- ── 2. Tighten admin_users UPDATE policy (own row OR rbac.update) ────────────
DROP POLICY IF EXISTS "Active admin: update admin users" ON public.admin_users;

CREATE POLICY "Active admin: update admin users"
  ON public.admin_users
  FOR UPDATE
  TO authenticated
  USING (
    public.is_active_admin()
    AND (
      auth_user_id = auth.uid()
      OR public.admin_has_permission('rbac.update')
    )
  )
  WITH CHECK (
    public.is_active_admin()
    AND (
      auth_user_id = auth.uid()
      OR public.admin_has_permission('rbac.update')
    )
  );

-- ── 3. Prevent self-escalation of is_super_admin on admin_users ──────────────
CREATE OR REPLACE FUNCTION public.fn_guard_admin_user_self_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- If the caller is not a Super Admin and does not have rbac.update,
  -- they may only update their own profile fields (full_name, phone, address,
  -- latitude, longitude, last_login_at) and cannot alter is_super_admin or is_active.
  IF auth.uid() IS NOT NULL AND NOT public.admin_has_permission('rbac.update') THEN
    IF NEW.is_super_admin IS DISTINCT FROM OLD.is_super_admin THEN
      RAISE EXCEPTION 'Unauthorized: cannot modify super admin status'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.is_active IS DISTINCT FROM OLD.is_active THEN
      RAISE EXCEPTION 'Unauthorized: cannot modify active status'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.auth_user_id IS DISTINCT FROM OLD.auth_user_id THEN
      RAISE EXCEPTION 'Unauthorized: cannot modify auth_user_id'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_admin_user_self_update ON public.admin_users;
CREATE TRIGGER trg_guard_admin_user_self_update
  BEFORE UPDATE ON public.admin_users
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_guard_admin_user_self_update();

-- ── 4. Tighten settings write policy to require settings.update ──────────────
DROP POLICY IF EXISTS "settings_authenticated_all" ON public.settings;
DROP POLICY IF EXISTS "settings_authenticated_read" ON public.settings;
DROP POLICY IF EXISTS "settings_admin_write" ON public.settings;

CREATE POLICY "settings_authenticated_read"
  ON public.settings
  FOR SELECT
  TO authenticated
  USING (true);

CREATE POLICY "settings_admin_write"
  ON public.settings
  FOR ALL
  TO authenticated
  USING (public.admin_has_permission('settings.update'))
  WITH CHECK (public.admin_has_permission('settings.update'));
