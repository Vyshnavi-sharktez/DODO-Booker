-- Migration: 20261125000007_vcs_full_approval.sql
--
-- Extends the VCS approval system:
--   1. New request types: config_change, disable_request, calendar_override
--   2. vendor_service_addons table (vendor-owned per-service add-ons)
--   3. admin_accept_config_change RPC
--   4. admin_accept_disable_request RPC
--   5. admin_accept_calendar_override RPC
--   6. Update admin_accept_service_request to also move vendor_service_addons on edit_service

-- ── 1. Extend request_type CHECK constraint ───────────────────────────────────

DO $$
DECLARE
  cname TEXT;
BEGIN
  SELECT tc.constraint_name INTO cname
  FROM information_schema.table_constraints tc
  WHERE tc.table_name = 'vendor_service_requests'
    AND tc.constraint_type = 'CHECK'
    AND tc.constraint_name ILIKE '%request_type%'
  LIMIT 1;
  IF cname IS NOT NULL THEN
    EXECUTE format('ALTER TABLE vendor_service_requests DROP CONSTRAINT %I', cname);
  END IF;
END $$;

ALTER TABLE vendor_service_requests
  ADD CONSTRAINT vsr_request_type_check CHECK (
    request_type IN (
      'new_service', 'price_change', 'delete_service', 'edit_service',
      'slot_config',
      'config_change',
      'disable_request',
      'calendar_override',
      'instahelp_new_duration', 'instahelp_edit_duration', 'instahelp_delete_duration',
      'instahelp_new_activity', 'instahelp_edit_activity', 'instahelp_delete_activity',
      'instahelp_slot_config', 'instahelp_delete_slot_config', 'instahelp_financial_config'
    )
  );

-- ── 2. vendor_service_addons table ────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS vendor_service_addons (
  id            UUID        DEFAULT gen_random_uuid() PRIMARY KEY,
  custom_service_id UUID    NOT NULL REFERENCES vendor_service_requests(id) ON DELETE CASCADE,
  name          TEXT        NOT NULL CHECK (length(trim(name)) > 0),
  description   TEXT,
  price         NUMERIC(10, 2) NOT NULL DEFAULT 0,
  discount_type TEXT        NOT NULL DEFAULT 'none'
                CHECK (discount_type IN ('none', 'percentage', 'fixed')),
  discount_value NUMERIC(10, 2) NOT NULL DEFAULT 0,
  is_active     BOOLEAN     NOT NULL DEFAULT true,
  sort_order    INTEGER     NOT NULL DEFAULT 0,
  created_at    TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_vendor_service_addons_service
  ON vendor_service_addons (custom_service_id);

ALTER TABLE vendor_service_addons ENABLE ROW LEVEL SECURITY;

-- Vendors manage their own service addons.
DROP POLICY IF EXISTS "vendor_service_addons_vendor_own" ON vendor_service_addons;
CREATE POLICY "vendor_service_addons_vendor_own"
  ON vendor_service_addons
  FOR ALL
  USING (
    custom_service_id IN (
      SELECT id FROM vendor_service_requests
      WHERE vendor_id = auth.uid()
    )
  );

-- Admins can read all.
DROP POLICY IF EXISTS "vendor_service_addons_admin_read" ON vendor_service_addons;
CREATE POLICY "vendor_service_addons_admin_read"
  ON vendor_service_addons
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM admin_users
      WHERE auth_user_id = auth.uid() AND is_active = TRUE
    )
  );

-- ── 3. admin_accept_config_change RPC ─────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.admin_accept_config_change(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req    vendor_service_requests%ROWTYPE;
  v_data   JSONB;
  v_module TEXT;
  v_config JSONB;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized: caller is not an active admin'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id
    AND request_type = 'config_change'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'config_change request not found: %', p_request_id;
  END IF;

  v_data   := COALESCE(v_req.request_data, '{}'::JSONB);
  v_module := v_data ->>'module';
  v_config := v_data ->'config';

  IF v_module IS NULL OR v_req.parent_request_id IS NULL THEN
    RAISE EXCEPTION 'Malformed config_change request: missing module or parent_request_id';
  END IF;

  -- Upsert the catalog_node_config for the parent (live) service.
  -- Use column-list conflict target because the index is a partial index (WHERE custom_service_id IS NOT NULL),
  -- which cannot be referenced via ON CONFLICT ON CONSTRAINT.
  INSERT INTO catalog_node_configs (module, custom_service_id, config, is_enabled)
  VALUES (v_module, v_req.parent_request_id, v_config, true)
  ON CONFLICT (custom_service_id, module) WHERE custom_service_id IS NOT NULL
  DO UPDATE SET config = EXCLUDED.config, is_enabled = true;

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_config_change(UUID) TO authenticated;

-- ── 4. admin_accept_disable_request RPC ──────────────────────────────────────

CREATE OR REPLACE FUNCTION public.admin_accept_disable_request(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req          vendor_service_requests%ROWTYPE;
  v_target_active BOOLEAN;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized: caller is not an active admin'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id
    AND request_type = 'disable_request'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'disable_request not found: %', p_request_id;
  END IF;

  v_target_active := COALESCE(
    (v_req.request_data ->>'target_active')::BOOLEAN,
    FALSE
  );

  UPDATE vendor_service_requests
    SET is_active  = v_target_active,
        updated_at = NOW()
  WHERE id = v_req.parent_request_id;

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_disable_request(UUID) TO authenticated;

-- ── 5. admin_accept_calendar_override RPC ────────────────────────────────────

CREATE OR REPLACE FUNCTION public.admin_accept_calendar_override(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req  vendor_service_requests%ROWTYPE;
  v_data JSONB;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized: caller is not an active admin'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id
    AND request_type = 'calendar_override'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'calendar_override request not found: %', p_request_id;
  END IF;

  v_data := COALESCE(v_req.request_data, '{}'::JSONB);

  INSERT INTO availability_blocks (
    scope, vendor_id, start_date, end_date, reason, is_enabled, created_at, updated_at
  )
  VALUES (
    'vendor',
    v_req.vendor_id,
    (v_data ->>'start_date')::DATE,
    (v_data ->>'end_date')::DATE,
    v_data ->>'reason',
    true,
    NOW(),
    NOW()
  );

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_calendar_override(UUID) TO authenticated;

-- ── 6. Update admin_accept_service_request to also handle vendor_service_addons ─

CREATE OR REPLACE FUNCTION public.admin_accept_service_request(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req          vendor_service_requests%ROWTYPE;
  v_active_price NUMERIC;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized: caller is not an active admin'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Request not found: %', p_request_id;
  END IF;

  -- ── new_service ─────────────────────────────────────────────────────────────
  IF v_req.request_type = 'new_service' THEN

    IF v_req.status = 'pending_deletion' THEN
      UPDATE vendor_service_requests
        SET status = 'deleted', is_active = FALSE, updated_at = NOW()
        WHERE id = p_request_id;
    ELSE
      v_active_price := CASE
        WHEN v_req.discount_type = 'percentage' THEN
          GREATEST(0, v_req.price * (1.0 - v_req.discount_value / 100.0))
        WHEN v_req.discount_type = 'fixed' THEN
          GREATEST(0, v_req.price - v_req.discount_value)
        ELSE
          v_req.price
      END;

      UPDATE vendor_service_requests
        SET status       = 'completed',
            active_price = v_active_price,
            is_active    = EXISTS (
              SELECT 1 FROM public.vendors
              WHERE id = v_req.vendor_id AND is_active = TRUE
            ),
            updated_at   = NOW()
        WHERE id = p_request_id;
    END IF;

  -- ── price_change ────────────────────────────────────────────────────────────
  ELSIF v_req.request_type = 'price_change' THEN

    UPDATE vendor_service_requests
      SET price        = COALESCE(v_req.new_price, price),
          active_price = COALESCE(v_req.new_price, active_price),
          service_name = COALESCE(v_req.new_service_name, service_name),
          updated_at   = NOW()
      WHERE id = v_req.parent_request_id;

    UPDATE vendor_service_requests
      SET status = 'completed', updated_at = NOW()
      WHERE id = p_request_id;

  -- ── delete_service (legacy rows) ────────────────────────────────────────────
  ELSIF v_req.request_type = 'delete_service' THEN

    UPDATE vendor_service_requests
      SET status = 'deleted', updated_at = NOW()
      WHERE id = v_req.parent_request_id;

    UPDATE vendor_service_requests
      SET status = 'completed', updated_at = NOW()
      WHERE id = p_request_id;

  -- ── edit_service ────────────────────────────────────────────────────────────
  ELSIF v_req.request_type = 'edit_service' THEN

    UPDATE vendor_service_requests
      SET included_items      = v_req.included_items,
          excluded_items      = v_req.excluded_items,
          before_after_pairs  = v_req.before_after_pairs,
          warranty_enabled    = v_req.warranty_enabled,
          warranty_days       = v_req.warranty_days,
          warranty_covers     = v_req.warranty_covers,
          warranty_exclusions = v_req.warranty_exclusions,
          updated_at          = NOW()
      WHERE id = v_req.parent_request_id;

    -- Move service_attributes: delete parent's then reassign proposal's.
    DELETE FROM service_attributes
      WHERE custom_service_id = v_req.parent_request_id;

    UPDATE service_attributes
      SET custom_service_id = v_req.parent_request_id
      WHERE custom_service_id = p_request_id;

    -- Move vendor_service_addons: delete parent's then reassign proposal's.
    DELETE FROM vendor_service_addons
      WHERE custom_service_id = v_req.parent_request_id;

    UPDATE vendor_service_addons
      SET custom_service_id = v_req.parent_request_id
      WHERE custom_service_id = p_request_id;

    UPDATE vendor_service_requests
      SET status = 'completed', updated_at = NOW()
      WHERE id = p_request_id;

  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_service_request(UUID) TO authenticated;
