-- =============================================================================
-- Migration: 20261130000010_rbac_admin_notification_visibility.sql
-- Purpose:
--   Enforce RBAC role and permission-based notification visibility for
--   Admin Panel notifications (user_type = 'admin') at the database / RLS level.
--
--   1. public.fn_admin_notification_required_modules(p_notification_type TEXT, p_entity_type TEXT)
--      Dynamically maps an admin notification's entity_type / notification_type
--      to the required RBAC module prefix(es):
--        - Customer notifications  -> {'customer'}
--        - Vendor notifications    -> {'vendor'}
--        - Finance notifications   -> {'refund', 'finance'} or {'vendor', 'finance', 'refund'}
--        - Support notifications   -> {'support'}
--        - Booking / AMC / Dispatch-> {'booking'}
--        - Catalog / FAQ questions -> {'catalog'}
--        - Scheduling              -> {'scheduling'}
--        - Coupons                 -> {'coupon'}
--        - DODO Teams              -> {'dodo_team'}
--        - RBAC                    -> {'rbac'}
--        - Settings                -> {'settings'}
--        - Notifications           -> {'notification'}
--        - Future custom modules   -> derived dynamically from entity_type / notification_type prefix
--
--   2. public.fn_admin_can_view_notification_for_user(
--        p_admin_user_id UUID, p_user_type TEXT, p_user_id UUID,
--        p_notification_type TEXT, p_entity_type TEXT
--      )
--      and public.fn_admin_can_view_notification(
--        p_user_type TEXT, p_user_id UUID,
--        p_notification_type TEXT, p_entity_type TEXT
--      )
--      - Super Admin (is_super_admin = TRUE or active Super Admin role) sees ALL
--        admin notifications.
--      - Every other active admin sees ONLY notifications whose required module(s)
--        match at least one permission granted to their active role(s) (including
--        legacy coarse equivalents like customer.view, vendor.view, refund.view,
--        booking.view, category.view, service.view, coupon.view, dodo_team.view,
--        rbac.manage, settings.manage).
--      - If a notification has a non-null user_id targeting a specific admin,
--        only that admin (provided they are authorized) or a Super Admin sees it.
--      - Unmapped / unrelated notifications are hidden from non-Super-Admins.
--
--   3. RLS Policies on public.notifications (SELECT, UPDATE, DELETE):
--      - Customer and Vendor notifications (user_type IN ('customer', 'vendor'))
--        remain 100% unchanged.
--      - Admin notifications (user_type = 'admin') require
--        public.fn_admin_can_view_notification(user_type, user_id, notification_type, entity_type)
--        for SELECT, UPDATE, and DELETE.
--      - Because Supabase PostgREST queries and Supabase Realtime (postgres_changes)
--        both evaluate the table's SELECT RLS policy against the caller's JWT,
--        unauthorized admin notifications are filtered out at the database level
--        for both initial fetches and live realtime streams.
--
--   4. Fix fn_notify_subscription_activated() to insert a single broadcast admin
--      notification row (user_id = NULL, entity_type = 'vendor_subscription')
--      instead of duplicating rows per admin user. Also deduplicate any existing
--      per-admin duplicate rows for subscription_purchased / vendor_scheduling_pending.
-- =============================================================================

-- ── 1. Helper: Map notification (notification_type, entity_type) to RBAC module(s) ─
CREATE OR REPLACE FUNCTION public.fn_admin_notification_required_modules(
  p_notification_type TEXT,
  p_entity_type       TEXT
)
RETURNS TEXT[]
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_nt     TEXT := LOWER(TRIM(COALESCE(p_notification_type, '')));
  v_et     TEXT := LOWER(TRIM(COALESCE(p_entity_type, '')));
  v_prefix TEXT;
BEGIN
  -- 1. Customer operations
  IF v_et IN ('customer', 'customers', 'abandoned_cart', 'customer_address', 'customer_loyalty')
     OR v_nt IN ('new_customer', 'customer_registered', 'customer_created', 'customer_updated', 'customer_deleted', 'abandoned_cart')
     OR (v_nt LIKE 'customer_%' AND v_nt <> 'customer_question')
  THEN
    RETURN ARRAY['customer'];
  END IF;

  -- 2. Support operations
  IF v_et IN ('support_conversation', 'support_message', 'support_ticket', 'support')
     OR v_nt IN ('new_support_message', 'support_reminder', 'support_reply')
     OR v_nt LIKE 'support%'
  THEN
    RETURN ARRAY['support'];
  END IF;

  -- 3. Finance: Refund operations
  IF v_et IN ('refund_request', 'refund', 'refunds')
     OR v_nt LIKE 'refund%'
  THEN
    RETURN ARRAY['refund', 'finance'];
  END IF;

  -- 4. Finance: Payouts, settlements, wallet transactions, payments, subscriptions, penalties
  IF v_et IN ('vendor_settlement', 'settlement', 'payout', 'vendor_payout', 'wallet_transaction', 'vendor_wallet', 'payment', 'vendor_subscription', 'subscription', 'finance')
     OR v_nt IN (
       'subscription_purchased', 'subscription_activated', 'subscription_expired',
       'subscription_payment_paid', 'subscription_payment_failed',
       'wallet_topup', 'wallet_alert', 'wallet_penalty',
       'vendor_settlement', 'payout_processed', 'manual_penalty', 'automatic_penalty'
     )
     OR v_nt LIKE 'finance%'
     OR v_nt LIKE 'payout%'
     OR v_nt LIKE 'settlement%'
  THEN
    RETURN ARRAY['vendor', 'finance', 'refund'];
  END IF;

  -- 5. Vendor operations (service requests, custom services, documents, onboarding, vendor scheduling)
  IF v_et IN (
       'vendor', 'vendors', 'vendor_document', 'vendor_service_request',
       'vendor_catalog_node', 'custom_service_question', 'vendor_global_scheduling',
       'vendor_tier', 'vendor_serving_area', 'vendor_instahelp'
     )
     OR v_nt IN (
       'vendor_service_request', 'vendor_tree_service_request', 'vcs_deletion',
       'vendor_document_submitted', 'vendor_document', 'vendor_scheduling_pending',
       'vendor_scheduling_approved', 'vendor_scheduling_rejected',
       'vendor_global_scheduling', 'vendor_onboarding', 'vendor_registered',
       'preferred_vendor_status'
     )
     OR (v_nt LIKE 'vendor_%' AND v_nt NOT IN ('vendor_accepted', 'vendor_rejected', 'vendor_assigned'))
  THEN
    RETURN ARRAY['vendor'];
  END IF;

  -- 6. Booking, Warranty, AMC, Dispatch, Call Sessions, Reviews
  IF v_et IN (
       'booking', 'bookings', 'service_warranty', 'warranty_claim',
       'amc_scheduling_request', 'amc_resume_request', 'amc_pause_request',
       'amc_contract', 'call_session', 'dispatch'
     )
     OR v_nt IN (
       'new_booking', 'booking_created', 'booking_cancelled', 'booking_completed',
       'booking_rejected', 'booking_rescheduled', 'new_review',
       'vendor_accepted', 'vendor_rejected', 'vendor_assigned',
       'dispatch_timeout', 'dispatch_failed', 'dispatch_alert', 'dispatch_exhausted',
       'amc_scheduling_request', 'amc_cancel_request', 'amc_resume_request',
       'amc_pause_requested', 'amc_contract_created', 'warranty_claim'
     )
     OR v_nt LIKE 'booking%'
     OR v_nt LIKE 'dispatch%'
     OR v_nt LIKE 'warranty%'
  THEN
    RETURN ARRAY['booking'];
  END IF;

  -- 7. Catalog & Customer FAQ Questions
  IF v_et IN ('customer_question', 'catalog_node', 'catalog', 'category', 'service', 'amc_plan')
     OR v_nt IN ('customer_question', 'question_answered', 'catalog_update')
     OR v_nt LIKE 'catalog%'
  THEN
    RETURN ARRAY['catalog'];
  END IF;

  -- 8. Global Scheduling
  IF v_et IN ('global_scheduling', 'availability_block', 'scheduling')
     OR v_nt LIKE 'scheduling%'
  THEN
    RETURN ARRAY['scheduling'];
  END IF;

  -- 9. Coupons
  IF v_et IN ('coupon', 'coupons')
     OR v_nt LIKE 'coupon%'
  THEN
    RETURN ARRAY['coupon'];
  END IF;

  -- 10. DODO Teams
  IF v_et IN ('dodo_team', 'dodo_teams')
     OR v_nt LIKE 'dodo_team%'
  THEN
    RETURN ARRAY['dodo_team'];
  END IF;

  -- 11. RBAC
  IF v_et IN ('rbac', 'role', 'roles', 'admin_user', 'admin_users', 'permission')
     OR v_nt LIKE 'rbac%'
  THEN
    RETURN ARRAY['rbac'];
  END IF;

  -- 12. Settings
  IF v_et IN ('setting', 'settings')
     OR v_nt LIKE 'setting%'
  THEN
    RETURN ARRAY['settings'];
  END IF;

  -- 13. Broadcast / Notification module
  IF v_et IN ('notification', 'broadcast_notification')
     OR v_nt LIKE 'broadcast%'
  THEN
    RETURN ARRAY['notification'];
  END IF;

  -- 14. Dynamic fallback for future custom modules:
  --     Extract the leading module token from entity_type (or notification_type)
  --     so future permissions like '<module>.read' automatically match
  --     entity_type = '<module>' or '<module>_*'.
  IF v_et <> '' THEN
    v_prefix := SPLIT_PART(v_et, '_', 1);
    RETURN ARRAY[v_et, v_prefix];
  END IF;

  IF v_nt <> '' THEN
    v_prefix := SPLIT_PART(v_nt, '_', 1);
    RETURN ARRAY[v_nt, v_prefix];
  END IF;

  -- Unclassified notification with no entity_type or notification_type:
  -- visible only to Super Admin (returns empty array).
  RETURN ARRAY[]::TEXT[];
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_admin_notification_required_modules(TEXT, TEXT)
  TO anon, authenticated, service_role;

-- ── 2. Core RBAC Evaluator for a Specific Admin User ID ──────────────────────
CREATE OR REPLACE FUNCTION public.fn_admin_can_view_notification_for_user(
  p_admin_user_id     UUID,
  p_user_type         TEXT,
  p_user_id           UUID,
  p_notification_type TEXT,
  p_entity_type       TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_id      UUID;
  v_auth_uid      UUID;
  v_is_super      BOOLEAN;
  v_req_modules   TEXT[];
BEGIN
  IF p_user_type IS DISTINCT FROM 'admin' THEN
    RETURN FALSE;
  END IF;

  IF p_admin_user_id IS NULL THEN
    RETURN FALSE;
  END IF;

  -- Resolve active admin record by either admin_users.id or admin_users.auth_user_id
  SELECT au.id, au.auth_user_id, au.is_super_admin
  INTO   v_admin_id, v_auth_uid, v_is_super
  FROM   public.admin_users au
  WHERE  (au.id = p_admin_user_id OR au.auth_user_id = p_admin_user_id)
    AND  au.is_active = TRUE
  LIMIT  1;

  IF NOT FOUND THEN
    RETURN FALSE;
  END IF;

  -- 1. Super Admin flag on admin_users -> full visibility across all admin notifications
  IF v_is_super IS TRUE THEN
    RETURN TRUE;
  END IF;

  -- 2. Super Admin via active assigned role name -> full visibility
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

  -- 3. If the notification was explicitly addressed to a different admin user,
  --    hide it from this non-Super-Admin.
  IF p_user_id IS NOT NULL
     AND p_user_id <> v_admin_id
     AND (v_auth_uid IS NULL OR p_user_id <> v_auth_uid)
  THEN
    RETURN FALSE;
  END IF;

  -- 4. Determine required RBAC module(s) for this notification
  v_req_modules := public.fn_admin_notification_required_modules(
    p_notification_type,
    p_entity_type
  );

  IF COALESCE(array_length(v_req_modules, 1), 0) = 0 THEN
    RETURN FALSE;
  END IF;

  -- 5. Dynamic RBAC permission check against the admin's active roles:
  --    Checks both granular permissions (<module>.read, <module>.create, etc.)
  --    and legacy coarse equivalents (customer.view, vendor.view, refund.view, etc.).
  RETURN EXISTS (
    SELECT 1
    FROM   public.admin_user_roles aur
    JOIN   public.roles r            ON r.id = aur.role_id
    JOIN   public.role_permissions rp ON rp.role_id = r.id
    JOIN   public.permissions p       ON p.id = rp.permissions_id
    WHERE  aur.admin_user_id = v_admin_id
      AND  r.is_active = TRUE
      AND  (
        -- Direct dynamic module prefix match (e.g. 'customer.read' -> 'customer',
        -- 'vendor.update' -> 'vendor', 'refund.view' -> 'refund',
        -- 'support.read' -> 'support', 'finance.read' -> 'finance',
        -- or any future custom '<module>.<action>' permission)
        SPLIT_PART(LOWER(TRIM(p.name)), '.', 1) = ANY(v_req_modules)
        OR LOWER(TRIM(p.name)) = ANY(v_req_modules)
        -- Legacy coarse permission mappings
        OR ('catalog'      = ANY(v_req_modules) AND LOWER(TRIM(p.name)) IN ('category.view', 'service.view'))
        OR ('scheduling'   = ANY(v_req_modules) AND LOWER(TRIM(p.name)) IN ('settings.manage'))
        OR ('support'      = ANY(v_req_modules) AND LOWER(TRIM(p.name)) IN ('settings.manage'))
        OR ('notification' = ANY(v_req_modules) AND LOWER(TRIM(p.name)) IN ('settings.manage'))
      )
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_admin_can_view_notification_for_user(UUID, TEXT, UUID, TEXT, TEXT)
  TO authenticated, service_role;

-- ── 3. Session-Scoped Wrapper Using auth.uid() for RLS Policies ──────────────
CREATE OR REPLACE FUNCTION public.fn_admin_can_view_notification(
  p_user_type         TEXT,
  p_user_id           UUID,
  p_notification_type TEXT,
  p_entity_type       TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.fn_admin_can_view_notification_for_user(
    auth.uid(),
    p_user_type,
    p_user_id,
    p_notification_type,
    p_entity_type
  );
$$;

GRANT EXECUTE ON FUNCTION public.fn_admin_can_view_notification(TEXT, UUID, TEXT, TEXT)
  TO anon, authenticated, service_role;

-- ── 4. Enforce RBAC Notification Visibility in RLS Policies on notifications ─
-- Customer ('customer') and Vendor ('vendor') rows remain accessible to their
-- existing flows, while Admin ('admin') rows are strictly gated by
-- public.fn_admin_can_view_notification(...) at the database level.

DROP POLICY IF EXISTS "Allow all select notifications" ON public.notifications;
CREATE POLICY "Allow all select notifications"
  ON public.notifications
  FOR SELECT
  TO anon, authenticated, service_role
  USING (
    CASE
      WHEN user_type = 'admin' THEN
        public.fn_admin_can_view_notification(user_type, user_id, notification_type, entity_type)
      ELSE
        TRUE
    END
  );

DROP POLICY IF EXISTS "Allow all update notifications" ON public.notifications;
CREATE POLICY "Allow all update notifications"
  ON public.notifications
  FOR UPDATE
  TO anon, authenticated, service_role
  USING (
    CASE
      WHEN user_type = 'admin' THEN
        public.fn_admin_can_view_notification(user_type, user_id, notification_type, entity_type)
      ELSE
        TRUE
    END
  )
  WITH CHECK (
    CASE
      WHEN user_type = 'admin' THEN
        public.fn_admin_can_view_notification(user_type, user_id, notification_type, entity_type)
      ELSE
        TRUE
    END
  );

DROP POLICY IF EXISTS "Allow all delete notifications" ON public.notifications;
CREATE POLICY "Allow all delete notifications"
  ON public.notifications
  FOR DELETE
  TO anon, authenticated, service_role
  USING (
    CASE
      WHEN user_type = 'admin' THEN
        public.fn_admin_can_view_notification(user_type, user_id, notification_type, entity_type)
      ELSE
        TRUE
    END
  );

-- ── 5. Fix fn_notify_subscription_activated & fn_notify_subscription_purchased ─
-- Ensure subscription purchase notifications insert a single broadcast row
-- (user_id = NULL, entity_type = 'vendor_subscription') instead of N duplicate
-- rows across all active admins.

CREATE OR REPLACE FUNCTION public.fn_notify_subscription_activated()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_vendor_name TEXT;
BEGIN
  IF OLD.status IS NOT DISTINCT FROM NEW.status THEN
    RETURN NEW;
  END IF;
  IF NEW.status <> 'active' THEN
    RETURN NEW;
  END IF;

  -- Vendor notification
  INSERT INTO public.notifications (
    user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at
  ) VALUES (
    'vendor', NEW.vendor_id,
    'Subscription Activated',
    'Your subscription is now active. Enjoy your plan benefits!',
    'subscription_activated', 'vendor_subscription', NEW.id,
    FALSE, NOW()
  );

  -- Single admin broadcast notification (visibility controlled by RBAC RLS)
  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'Unknown Vendor')
  INTO   v_vendor_name
  FROM   public.vendors
  WHERE  id = NEW.vendor_id;

  INSERT INTO public.notifications (
    user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at
  ) VALUES (
    'admin', NULL,
    'New Subscription Purchase',
    COALESCE(v_vendor_name, 'A vendor') || ' has purchased a subscription.',
    'subscription_purchased', 'vendor_subscription', NEW.id,
    FALSE, NOW()
  );

  RETURN NEW;
END;
$$;

-- Also update submit_vendor_global_scheduling to include entity_type = 'vendor_global_scheduling'
CREATE OR REPLACE FUNCTION public.submit_vendor_global_scheduling(
  p_vendor_id             UUID,
  p_is_enabled            BOOLEAN,
  p_working_days          INTEGER[],
  p_max_bookings_per_slot INTEGER,
  p_slots                 TEXT[],
  p_slot_start_time       TEXT,
  p_slot_end_time         TEXT,
  p_slot_interval_hours   INTEGER,
  p_slot_interval_minutes INTEGER
)
RETURNS public.vendor_global_scheduling
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row         public.vendor_global_scheduling;
  v_vendor_name TEXT;
BEGIN
  INSERT INTO public.vendor_global_scheduling (
    vendor_id, is_enabled, working_days, max_bookings_per_slot,
    slots, slot_start_time, slot_end_time, slot_interval_hours, slot_interval_minutes,
    status, updated_at
  ) VALUES (
    p_vendor_id, p_is_enabled, p_working_days, p_max_bookings_per_slot,
    p_slots, p_slot_start_time, p_slot_end_time, p_slot_interval_hours, p_slot_interval_minutes,
    'pending', now()
  )
  ON CONFLICT (vendor_id) DO UPDATE SET
    is_enabled            = EXCLUDED.is_enabled,
    working_days          = EXCLUDED.working_days,
    max_bookings_per_slot = EXCLUDED.max_bookings_per_slot,
    slots                 = EXCLUDED.slots,
    slot_start_time       = EXCLUDED.slot_start_time,
    slot_end_time         = EXCLUDED.slot_end_time,
    slot_interval_hours   = EXCLUDED.slot_interval_hours,
    slot_interval_minutes = EXCLUDED.slot_interval_minutes,
    status                = 'pending',
    rejection_reason      = NULL,
    reviewed_by           = NULL,
    reviewed_at           = NULL,
    updated_at            = now()
  RETURNING * INTO v_row;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name
  FROM   public.vendors
  WHERE  id = p_vendor_id;

  INSERT INTO public.notifications (
    user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at
  ) VALUES (
    'admin', NULL,
    'Global Scheduling Pending Review',
    COALESCE(v_vendor_name, 'A vendor') || ' has submitted a global scheduling configuration for review.',
    'vendor_scheduling_pending', 'vendor_global_scheduling', p_vendor_id,
    FALSE, NOW()
  );

  RETURN v_row;
END;
$$;

-- Clean up any historical duplicate per-admin rows for subscription_purchased
-- or vendor_scheduling_pending so Super Admin does not see N duplicate entries
-- from older triggers that inserted one row per active admin user:
WITH ranked_dups AS (
  SELECT id,
         ROW_NUMBER() OVER (
           PARTITION BY notification_type, title, message, DATE_TRUNC('second', created_at)
           ORDER BY is_read DESC, id ASC
         ) AS rn
  FROM   public.notifications
  WHERE  user_type = 'admin'
    AND  user_id IS NOT NULL
    AND  notification_type IN ('subscription_purchased', 'vendor_scheduling_pending')
)
DELETE FROM public.notifications n
USING ranked_dups r
WHERE n.id = r.id
  AND r.rn > 1;

UPDATE public.notifications
SET    user_id = NULL,
       entity_type = COALESCE(
         entity_type,
         CASE
           WHEN notification_type = 'subscription_purchased' THEN 'vendor_subscription'
           WHEN notification_type = 'vendor_scheduling_pending' THEN 'vendor_global_scheduling'
           ELSE entity_type
         END
       )
WHERE  user_type = 'admin'
  AND  user_id IS NOT NULL
  AND  notification_type IN ('subscription_purchased', 'vendor_scheduling_pending');
