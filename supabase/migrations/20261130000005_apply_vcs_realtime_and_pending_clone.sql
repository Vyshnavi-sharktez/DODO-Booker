-- =============================================================================
-- Migration: 20261130000003_vcs_scheduling_and_wallet_realtime.sql
-- Purpose:
--   1. Ensure vendor_global_scheduling, catalog_node_configs, global_scheduling,
--      service_scheduling, calendar_schedules, availability_blocks, slot_locks,
--      vendor_wallets, wallet_transactions, vendors, and settings are in the
--      supabase_realtime publication with REPLICA IDENTITY FULL.
--   2. Allow anon and authenticated SELECT on vendor_global_scheduling so
--      Supabase Realtime emits UPDATE events when status transitions away from
--      'approved' (e.g. 'approved' -> 'pending' or 'rejected').
--   3. Update get_vendor_wallet_cod_allowed(p_vendor_id) to read directly from
--      vendor_wallets.available_balance (falling back to vendors.wallet_balance).
-- =============================================================================

DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'vendor_global_scheduling',
    'catalog_node_configs',
    'global_scheduling',
    'service_scheduling',
    'calendar_schedules',
    'availability_blocks',
    'slot_locks',
    'vendor_wallets',
    'wallet_transactions',
    'vendors',
    'settings'
  ]
  LOOP
    IF EXISTS (
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = tbl
    ) THEN
      IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = tbl
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
      END IF;
      EXECUTE format('ALTER TABLE public.%I REPLICA IDENTITY FULL', tbl);
    END IF;
  END LOOP;
END $$;

-- Allow anon and authenticated SELECT on vendor_global_scheduling so Realtime
-- delivers UPDATE events on status transitions (e.g. approved -> pending/rejected).
-- Customer slot generation explicitly filters .eq('status', 'approved').
DROP POLICY IF EXISTS "vgs_public_read_approved" ON public.vendor_global_scheduling;
CREATE POLICY "vgs_public_read_approved"
  ON public.vendor_global_scheduling FOR SELECT
  TO anon, authenticated
  USING (true);

-- Ensure anon and authenticated can SELECT vendor_wallets and wallet_transactions
-- for Realtime wallet balance change notifications.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'vendor_wallets'
      AND policyname = 'vendor_wallets_realtime_select'
  ) THEN
    CREATE POLICY "vendor_wallets_realtime_select"
      ON public.vendor_wallets FOR SELECT
      TO anon, authenticated
      USING (true);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'wallet_transactions'
      AND policyname = 'wallet_transactions_realtime_select'
  ) THEN
    CREATE POLICY "wallet_transactions_realtime_select"
      ON public.wallet_transactions FOR SELECT
      TO anon, authenticated
      USING (true);
  END IF;
END $$;

-- Update get_vendor_wallet_cod_allowed to read live vendor_wallets.available_balance
-- first, falling back to vendors.wallet_balance.
CREATE OR REPLACE FUNCTION public.get_vendor_wallet_cod_allowed(p_vendor_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_balance NUMERIC;
  v_min_balance NUMERIC;
  v_raw_setting JSONB;
  v_raw_text TEXT;
BEGIN
  IF p_vendor_id IS NULL THEN
    RETURN TRUE;
  END IF;

  SELECT COALESCE(
    (SELECT vw.available_balance FROM public.vendor_wallets vw WHERE vw.vendor_id = p_vendor_id),
    (SELECT v.wallet_balance FROM public.vendors v WHERE v.id = p_vendor_id),
    0
  )
  INTO v_balance;

  SELECT value
  INTO v_raw_setting
  FROM public.settings
  WHERE key = 'wallet_minimum_balance'
  LIMIT 1;

  IF v_raw_setting IS NULL THEN
    v_min_balance := 500;
  ELSE
    v_raw_text := TRIM(BOTH '"' FROM v_raw_setting::TEXT);
    BEGIN
      v_min_balance := v_raw_text::NUMERIC;
    EXCEPTION WHEN OTHERS THEN
      v_min_balance := 500;
    END;
  END IF;

  RETURN COALESCE(v_balance, 0) >= COALESCE(v_min_balance, 500);
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_vendor_wallet_cod_allowed(UUID) TO anon, authenticated, service_role;
-- =============================================================================
-- Migration: 20261130000004_admin_vendor_catalog_parity.sql
-- Purpose:
--   Allow active admin_users (in addition to the vendor owner) to execute
--   vendor catalog hierarchy and Available Services RPCs from the Admin Panel:
--     1. upsert_vendor_catalog_node
--     2. delete_vendor_catalog_node
--     3. find_or_create_vendor_category
--     4. clone_dodo_service_to_vendor
--     5. delete_vendor_service_request
--     6. admin_create_custom_service (add p_vendor_node_id & p_source_catalog_node_id)
-- =============================================================================

-- Helper check: true if auth.uid() owns p_vendor_id OR is an active admin.
DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'vendor_service_requests',
    'vendor_catalog_nodes',
    'vendor_categories',
    'vcs_global_categories',
    'vendor_subscriptions',
    'subscription_plans',
    'catalog_nodes'
  ]
  LOOP
    IF EXISTS (
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = tbl
    ) THEN
      IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = tbl
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
      END IF;
      EXECUTE format('ALTER TABLE public.%I REPLICA IDENTITY FULL', tbl);
    END IF;
  END LOOP;
END $$;

-- Ensure anon and authenticated (logged-in customers) have SELECT access on
-- VCS tables so Supabase Realtime delivers live service/category updates to
-- the customer app.
DROP POLICY IF EXISTS "vsr_public_read_all" ON public.vendor_service_requests;
CREATE POLICY "vsr_public_read_all"
  ON public.vendor_service_requests FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "vc_public_read_all" ON public.vendor_categories;
CREATE POLICY "vc_public_read_all"
  ON public.vendor_categories FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "vcn_public_read_all" ON public.vendor_catalog_nodes;
CREATE POLICY "vcn_public_read_all"
  ON public.vendor_catalog_nodes FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "vgc_public_read_all" ON public.vcs_global_categories;
CREATE POLICY "vgc_public_read_all"
  ON public.vcs_global_categories FOR SELECT
  TO anon, authenticated
  USING (true);

-- Allow active admins to bypass the root-category count trigger when they
-- explicitly confirm overriding a vendor's plan limit in the Admin Panel.
CREATE OR REPLACE FUNCTION public.fn_enforce_max_vcs_root_categories()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_permissions JSONB;
  v_limit       INTEGER;
  v_count       INTEGER;
BEGIN
  IF NEW.parent_id IS NOT NULL THEN
    RETURN NEW;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE (auth_user_id = auth.uid() OR id = auth.uid())
      AND is_active = true
  ) THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(vs.subscription_permissions, sp.permissions)
    INTO v_permissions
    FROM public.vendor_subscriptions vs
    LEFT JOIN public.subscription_plans sp ON sp.id = vs.plan_id
   WHERE vs.vendor_id       = NEW.vendor_id
     AND vs.catalog_node_id IS NULL
     AND vs.status          = 'active'
     AND (vs.expiry_date IS NULL OR vs.expiry_date > NOW())
   ORDER BY vs.created_at DESC
   LIMIT 1;

  IF v_permissions IS NULL THEN
    RETURN NEW;
  END IF;

  IF (v_permissions->'max_custom_services') = 'false'::jsonb THEN
    RAISE EXCEPTION
      'Custom service creation is not included in this subscription plan.'
    USING ERRCODE = 'P0001';
  END IF;

  v_limit := (v_permissions->>'max_custom_services')::INTEGER;

  IF v_limit IS NULL OR v_limit <= 0 THEN
    RETURN NEW;
  END IF;

  SELECT COUNT(*)
    INTO v_count
    FROM public.vendor_catalog_nodes
   WHERE vendor_id = NEW.vendor_id
     AND parent_id IS NULL;

  IF v_count >= v_limit THEN
    RAISE EXCEPTION
      'Root category limit reached: this subscription plan allows at most % '
      'top-level category/categories. Remove an existing category or upgrade your plan.',
      v_limit
    USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.is_vendor_owner_or_admin(p_vendor_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.vendors
    WHERE id = p_vendor_id AND auth_user_id = auth.uid()
  )
  OR EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE (auth_user_id = auth.uid() OR id = auth.uid())
      AND is_active = true
  );
$$;

GRANT EXECUTE ON FUNCTION public.is_vendor_owner_or_admin(UUID) TO authenticated, anon;

-- ── 1. upsert_vendor_catalog_node ────────────────────────────────────────────
DROP FUNCTION IF EXISTS public.upsert_vendor_catalog_node(UUID, TEXT, UUID, UUID, UUID, UUID);

CREATE FUNCTION public.upsert_vendor_catalog_node(
  p_vendor_id          UUID,
  p_name               TEXT,
  p_parent_id          UUID DEFAULT NULL,
  p_id                 UUID DEFAULT NULL,
  p_catalog_parent_id  UUID DEFAULT NULL,
  p_global_category_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id       UUID;
  v_glob_id  UUID;
  v_is_admin BOOLEAN;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  v_is_admin := EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE (auth_user_id = auth.uid() OR id = auth.uid())
      AND is_active = true
  );

  IF p_id IS NOT NULL THEN
    IF NOT v_is_admin AND EXISTS (
      SELECT 1 FROM public.vendor_catalog_nodes
      WHERE id = p_id AND vendor_id = p_vendor_id AND parent_id IS NULL
    ) THEN
      RAISE EXCEPTION
        'Root category names are managed by admin. '
        'Use admin_update_vendor_category to rename root categories.'
      USING ERRCODE = 'P0001';
    END IF;

    UPDATE public.vendor_catalog_nodes
       SET name = trim(p_name)
     WHERE id = p_id AND vendor_id = p_vendor_id
    RETURNING id INTO v_id;
  ELSE
    IF p_parent_id IS NULL THEN
      v_glob_id := COALESCE(
        p_global_category_id,
        public.find_or_create_vcs_global_category(p_name)
      );
      INSERT INTO public.vendor_catalog_nodes
        (vendor_id, name, parent_id, catalog_parent_id, global_category_id)
      VALUES
        (p_vendor_id, trim(p_name), p_parent_id, p_catalog_parent_id, v_glob_id)
      RETURNING id INTO v_id;
    ELSE
      INSERT INTO public.vendor_catalog_nodes
        (vendor_id, name, parent_id, catalog_parent_id)
      VALUES
        (p_vendor_id, trim(p_name), p_parent_id, p_catalog_parent_id)
      RETURNING id INTO v_id;
    END IF;
  END IF;

  RETURN v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.upsert_vendor_catalog_node(UUID, TEXT, UUID, UUID, UUID, UUID) TO authenticated;

-- ── 2. delete_vendor_catalog_node ────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.delete_vendor_catalog_node(
  p_vendor_id UUID,
  p_node_id   UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_node_name   TEXT;
  v_is_root     BOOLEAN;
  v_vendor_name TEXT;
  v_svc_count   INT;
  v_node_ids    UUID[];
  v_svc_ids     UUID[];
  v_title       TEXT;
  v_message     TEXT;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT name, (parent_id IS NULL)
  INTO   v_node_name, v_is_root
  FROM   public.vendor_catalog_nodes
  WHERE  id = p_node_id AND vendor_id = p_vendor_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Node not found or not owned by this vendor' USING ERRCODE = 'P0002';
  END IF;

  WITH RECURSIVE descendants AS (
    SELECT id FROM public.vendor_catalog_nodes
    WHERE  id = p_node_id AND vendor_id = p_vendor_id
    UNION ALL
    SELECT vcn.id FROM public.vendor_catalog_nodes vcn
    JOIN   descendants d ON vcn.parent_id = d.id
    WHERE  vcn.vendor_id = p_vendor_id
  )
  SELECT ARRAY(SELECT id FROM descendants) INTO v_node_ids;

  SELECT ARRAY(
    SELECT id FROM public.vendor_service_requests
    WHERE  vendor_node_id = ANY(v_node_ids)
      AND  vendor_id      = p_vendor_id
      AND  request_type   = 'new_service'
  ) INTO v_svc_ids;

  SELECT COUNT(*)::INT INTO v_svc_count
  FROM   public.vendor_service_requests
  WHERE  vendor_node_id = ANY(v_node_ids)
    AND  vendor_id      = p_vendor_id
    AND  request_type   = 'new_service'
    AND  status NOT IN ('deleted', 'rejected');

  IF array_length(v_svc_ids, 1) > 0 THEN
    DELETE FROM public.vendor_service_requests
    WHERE  parent_request_id = ANY(v_svc_ids) AND vendor_id = p_vendor_id;
  END IF;

  DELETE FROM public.vendor_service_requests
  WHERE  vendor_node_id = ANY(v_node_ids) AND vendor_id = p_vendor_id;

  DELETE FROM public.vendor_catalog_nodes
  WHERE  id = p_node_id AND vendor_id = p_vendor_id;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name FROM public.vendors WHERE id = p_vendor_id;

  v_title   := CASE WHEN v_is_root THEN 'Root Category Deleted' ELSE 'Subcategory Deleted' END;
  v_message := v_vendor_name
    || CASE WHEN v_is_root THEN ' deleted root category "' ELSE ' deleted subcategory "' END
    || v_node_name || '"'
    || CASE WHEN v_svc_count > 0
            THEN ', including ' || v_svc_count
                 || ' service' || CASE WHEN v_svc_count = 1 THEN '' ELSE 's' END
            ELSE '' END
    || '.';

  INSERT INTO public.notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES ('admin', NULL, v_title, v_message,
    'vcs_deletion', 'vendor_catalog_node', p_node_id, FALSE, NOW());
END;
$$;

GRANT EXECUTE ON FUNCTION public.delete_vendor_catalog_node(UUID, UUID) TO authenticated, anon;

-- ── 3. find_or_create_vendor_category ────────────────────────────────────────
DROP FUNCTION IF EXISTS public.find_or_create_vendor_category(UUID, TEXT, TEXT, BOOLEAN);

CREATE FUNCTION public.find_or_create_vendor_category(
  p_vendor_id      UUID,
  p_name           TEXT,
  p_icon_url       TEXT    DEFAULT NULL,
  p_is_placeholder BOOLEAN DEFAULT false
)
RETURNS TABLE (category_id UUID)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_global_id     UUID;
  v_vendor_cat_id UUID;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  v_global_id := public.find_or_create_vcs_global_category(p_name, p_icon_url);

  SELECT id INTO v_vendor_cat_id
  FROM   public.vendor_categories
  WHERE  vendor_id = p_vendor_id AND global_category_id = v_global_id;

  IF v_vendor_cat_id IS NULL THEN
    INSERT INTO public.vendor_categories
      (vendor_id, name, icon_url, global_category_id, is_placeholder)
    SELECT
      p_vendor_id,
      gc.name,
      COALESCE(p_icon_url, gc.icon_url),
      gc.id,
      p_is_placeholder
    FROM   public.vcs_global_categories gc WHERE gc.id = v_global_id
    ON CONFLICT (vendor_id, global_category_id) DO NOTHING
    RETURNING id INTO v_vendor_cat_id;

    IF v_vendor_cat_id IS NULL THEN
      SELECT id INTO v_vendor_cat_id
      FROM   public.vendor_categories
      WHERE  vendor_id = p_vendor_id AND global_category_id = v_global_id;
    END IF;
  END IF;

  RETURN QUERY SELECT v_vendor_cat_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.find_or_create_vendor_category(UUID, TEXT, TEXT, BOOLEAN) TO authenticated;

-- ── 4. clone_dodo_service_to_vendor ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.clone_dodo_service_to_vendor(
  p_vendor_id          UUID,
  p_catalog_node_id    UUID,
  p_vendor_category_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_existing_id UUID;
  v_new_id      UUID;
  v_name        TEXT;
  v_description TEXT;
  v_image_url   TEXT;
  v_base_price  NUMERIC;
  v_included    JSONB;
  v_excluded    JSONB;
  v_bap         JSONB;
  v_warranty    BOOLEAN;
  v_wdays       INT;
  v_wcovers     TEXT;
  v_wexcl       TEXT;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT id INTO v_existing_id
  FROM   public.vendor_service_requests
  WHERE  vendor_id              = p_vendor_id
    AND  source_catalog_node_id = p_catalog_node_id
    AND  request_type           = 'new_service'
    AND  status                 NOT IN ('deleted', 'rejected')
  LIMIT  1;

  IF v_existing_id IS NOT NULL THEN RETURN v_existing_id; END IF;

  SELECT name, description, image_url, base_price,
         included_items, excluded_items, before_after_pairs,
         warranty_enabled, warranty_days, warranty_covers, warranty_exclusions
  INTO   v_name, v_description, v_image_url, v_base_price,
         v_included, v_excluded, v_bap,
         v_warranty, v_wdays, v_wcovers, v_wexcl
  FROM   public.catalog_nodes
  WHERE  id = p_catalog_node_id AND is_active = true AND is_bookable = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Catalog node % not found or not bookable', p_catalog_node_id;
  END IF;

  -- Always insert as 'pending' (is_active = false) so vendor-added services
  -- require Admin approval in Service Requests before going live.
  INSERT INTO public.vendor_service_requests (
    vendor_id, service_name, description, price, active_price,
    image_url, included_items, excluded_items, before_after_pairs,
    warranty_enabled, warranty_days, warranty_covers, warranty_exclusions,
    pricing_type, request_type, status, is_active,
    source_catalog_node_id, vendor_category_id
  ) VALUES (
    p_vendor_id, v_name, v_description, v_base_price, v_base_price,
    v_image_url,
    COALESCE(v_included, '[]'::jsonb),
    COALESCE(v_excluded, '[]'::jsonb),
    COALESCE(v_bap,      '[]'::jsonb),
    COALESCE(v_warranty, false),
    v_wdays, v_wcovers, v_wexcl,
    'fixed', 'new_service', 'pending', false,
    p_catalog_node_id, p_vendor_category_id
  )
  RETURNING id INTO v_new_id;

  RETURN v_new_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.clone_dodo_service_to_vendor(UUID, UUID, UUID) TO authenticated;

-- ── 5. delete_vendor_service_request ─────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.delete_vendor_service_request(
  p_request_id UUID,
  p_vendor_id  UUID
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count       INT;
  v_svc_name    TEXT;
  v_vendor_name TEXT;
  v_is_admin    BOOLEAN;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  v_is_admin := EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE (auth_user_id = auth.uid() OR id = auth.uid())
      AND is_active = true
  );

  IF v_is_admin THEN
    SELECT service_name INTO v_svc_name
    FROM   public.vendor_service_requests
    WHERE  id = p_request_id AND vendor_id = p_vendor_id;

    DELETE FROM public.vendor_service_requests
    WHERE  parent_request_id = p_request_id AND vendor_id = p_vendor_id;

    DELETE FROM public.vendor_service_requests
    WHERE  id = p_request_id AND vendor_id = p_vendor_id;

    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
      RAISE EXCEPTION 'Service request not found for this vendor' USING ERRCODE = 'P0002';
    END IF;
    RETURN;
  END IF;

  SELECT service_name INTO v_svc_name
  FROM   public.vendor_service_requests
  WHERE  id = p_request_id AND vendor_id = p_vendor_id AND status = 'pending';

  DELETE FROM public.vendor_service_requests
  WHERE  id = p_request_id AND vendor_id = p_vendor_id AND status = 'pending';

  GET DIAGNOSTICS v_count = ROW_COUNT;

  IF v_count = 0 THEN
    RAISE EXCEPTION 'No pending request found for this vendor' USING ERRCODE = 'P0002';
  END IF;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name FROM public.vendors WHERE id = p_vendor_id;

  INSERT INTO public.notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES ('admin', NULL,
    'Service Deleted',
    v_vendor_name || ' deleted service "' || COALESCE(v_svc_name, 'Unknown') || '".',
    'vcs_deletion', 'vendor_service_request', p_request_id, FALSE, NOW());
END;
$$;

GRANT EXECUTE ON FUNCTION public.delete_vendor_service_request(UUID, UUID) TO anon, authenticated;

-- ── 6. admin_create_custom_service (extend with optional node placement) ─────
DROP FUNCTION IF EXISTS public.admin_create_custom_service(UUID,TEXT,TEXT,NUMERIC,NUMERIC,TEXT,UUID,TEXT,TEXT,NUMERIC,JSONB,JSONB,BOOLEAN,INT,TEXT,TEXT,JSONB);
DROP FUNCTION IF EXISTS public.admin_create_custom_service(UUID,TEXT,TEXT,NUMERIC,NUMERIC,TEXT,UUID,TEXT,TEXT,NUMERIC,JSONB,JSONB,BOOLEAN,INT,TEXT,TEXT,JSONB,UUID,UUID);

CREATE OR REPLACE FUNCTION public.admin_create_custom_service(
  p_vendor_id              UUID,
  p_service_name           TEXT,
  p_description            TEXT             DEFAULT NULL,
  p_price                  NUMERIC          DEFAULT NULL,
  p_active_price           NUMERIC          DEFAULT NULL,
  p_image_url              TEXT             DEFAULT NULL,
  p_vendor_category_id     UUID             DEFAULT NULL,
  p_pricing_type           TEXT             DEFAULT 'fixed',
  p_discount_type          TEXT             DEFAULT 'none',
  p_discount_value         NUMERIC          DEFAULT 0,
  p_included_items         JSONB            DEFAULT '[]',
  p_excluded_items         JSONB            DEFAULT '[]',
  p_warranty_enabled       BOOLEAN          DEFAULT false,
  p_warranty_days          INT              DEFAULT NULL,
  p_warranty_covers        TEXT             DEFAULT NULL,
  p_warranty_exclusions    TEXT             DEFAULT NULL,
  p_duration_options       JSONB            DEFAULT '[]',
  p_vendor_node_id         UUID             DEFAULT NULL,
  p_source_catalog_node_id UUID             DEFAULT NULL
) RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_new_id   UUID;
  v_opt      JSONB;
  v_attr_id  UUID;
  v_h        INT;
  v_m        INT;
  v_label    TEXT;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE (auth_user_id = auth.uid() OR id = auth.uid()) AND is_active = true
  ) THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  INSERT INTO public.vendor_service_requests (
    vendor_id, service_name, description,
    price, active_price, image_url,
    vendor_category_id, vendor_node_id, source_catalog_node_id,
    pricing_type, discount_type, discount_value,
    included_items, excluded_items,
    warranty_enabled, warranty_days, warranty_covers, warranty_exclusions,
    request_type, status, is_active
  ) VALUES (
    p_vendor_id, p_service_name, p_description,
    p_price, p_active_price, p_image_url,
    p_vendor_category_id, p_vendor_node_id, p_source_catalog_node_id,
    p_pricing_type, p_discount_type, p_discount_value,
    COALESCE(p_included_items, '[]'::jsonb),
    COALESCE(p_excluded_items, '[]'::jsonb),
    p_warranty_enabled, p_warranty_days, p_warranty_covers, p_warranty_exclusions,
    'new_service', 'completed', true
  )
  RETURNING id INTO v_new_id;

  FOR v_opt IN SELECT * FROM jsonb_array_elements(p_duration_options)
  LOOP
    v_h := (v_opt->>'duration_minutes')::int / 60;
    v_m := (v_opt->>'duration_minutes')::int % 60;
    v_label := CASE
      WHEN v_h = 0 THEN v_m || ' min'
      WHEN v_m = 0 THEN v_h || ' hr'
      ELSE v_h || ' hr ' || v_m || ' min'
    END;

    INSERT INTO public.service_attributes (custom_service_id, name, field_type, is_required)
    VALUES (v_new_id, v_label, 'dropdown', false)
    RETURNING id INTO v_attr_id;

    INSERT INTO public.service_attribute_options (
      attribute_id, option_name, price_adjustment, sort_order,
      discount_type, discount_value
    ) VALUES (
      v_attr_id, v_label,
      (v_opt->>'price')::numeric, 0,
      COALESCE(v_opt->>'discount_type', 'none'),
      COALESCE((v_opt->>'discount_value')::numeric, 0)
    );
  END LOOP;

  RETURN v_new_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_create_custom_service(UUID,TEXT,TEXT,NUMERIC,NUMERIC,TEXT,UUID,TEXT,TEXT,NUMERIC,JSONB,JSONB,BOOLEAN,INT,TEXT,TEXT,JSONB,UUID,UUID) TO authenticated;
