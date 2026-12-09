-- =============================================================================
-- Migration: 20261209000004_vendor_registration_notification.sql
-- Purpose:
--   Fire a single broadcast admin notification the first time a vendor
--   completes their profile (business_name changes from empty/NULL to a real
--   value). The notification uses notification_type='vendor_registered' and
--   entity_type='vendor', which the RBAC visibility function maps to the
--   'vendor' module — so only admins with vendor.read (or higher) permission
--   and super admins receive the push.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.fn_notify_vendor_registered()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Only fire on the very first profile completion:
  -- old name was blank/null, new name is a real non-empty string.
  IF COALESCE(TRIM(OLD.business_name), '') <> ''
     OR COALESCE(TRIM(NEW.business_name), '') = ''
  THEN
    RETURN NEW;
  END IF;

  INSERT INTO public.notifications (
    user_type, user_id, title, message,
    notification_type, entity_type, entity_id,
    is_read, created_at
  ) VALUES (
    'admin', NULL,
    'New Vendor Registered',
    TRIM(NEW.business_name) || ' has completed their profile and joined the platform.',
    'vendor_registered', 'vendor', NEW.id,
    FALSE, NOW()
  );

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_vendor_registered ON public.vendors;
CREATE TRIGGER trg_notify_vendor_registered
  AFTER UPDATE OF business_name ON public.vendors
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_notify_vendor_registered();

GRANT EXECUTE ON FUNCTION public.fn_notify_vendor_registered()
  TO authenticated, service_role;
