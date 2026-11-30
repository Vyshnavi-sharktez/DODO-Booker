-- Migration: 20261126000007_vcs_extended_features.sql
--
-- Adds 5 new features to Vendor Custom Services (VCS):
--   1. availability_status  — vendor can mark services temporarily unavailable / hidden
--   2. minimum_order_amount — per-service minimum cart amount (admin approval via edit_service)
--   3. vcs_showcase_photos  — vendor-uploaded gallery photos (approved by admin)
--   4. vcs_amc_plan_links   — vendor links existing AMC plans to their service (admin approval)
--   5. Extended admin_accept_config_change RPC to handle modules:
--      'faqs', 'showcase', 'amc_plans'
--   6. Rebuilds get_vendor_vcs RPC to include new columns
--   7. RPCs: get_vcs_amc_plans, get_vcs_showcase_photos (customer-facing)

-- ── 1. availability_status + minimum_order_amount on vendor_service_requests ───

ALTER TABLE vendor_service_requests
  ADD COLUMN IF NOT EXISTS availability_status TEXT NOT NULL DEFAULT 'active'
    CHECK (availability_status IN ('active', 'temporarily_unavailable', 'hidden')),
  ADD COLUMN IF NOT EXISTS minimum_order_amount NUMERIC;

-- ── 2. vcs_showcase_photos ────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS vcs_showcase_photos (
  id               UUID        DEFAULT gen_random_uuid() PRIMARY KEY,
  custom_service_id UUID       NOT NULL
    REFERENCES vendor_service_requests(id) ON DELETE CASCADE,
  image_url        TEXT        NOT NULL,
  sort_order       INTEGER     NOT NULL DEFAULT 0,
  created_at       TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_vcs_showcase_photos_service
  ON vcs_showcase_photos (custom_service_id, sort_order);

ALTER TABLE vcs_showcase_photos ENABLE ROW LEVEL SECURITY;

-- Public (anon + authenticated) can read showcase photos.
DROP POLICY IF EXISTS "vcs_showcase_public_read" ON vcs_showcase_photos;
CREATE POLICY "vcs_showcase_public_read"
  ON vcs_showcase_photos FOR SELECT USING (true);

-- Admins can do everything.
DROP POLICY IF EXISTS "vcs_showcase_admin_all" ON vcs_showcase_photos;
CREATE POLICY "vcs_showcase_admin_all"
  ON vcs_showcase_photos FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM admin_users
      WHERE auth_user_id = auth.uid() AND is_active = TRUE
    )
  );

-- ── 3. vcs_amc_plan_links ─────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS vcs_amc_plan_links (
  id               UUID        DEFAULT gen_random_uuid() PRIMARY KEY,
  custom_service_id UUID       NOT NULL
    REFERENCES vendor_service_requests(id) ON DELETE CASCADE,
  amc_plan_id      UUID        NOT NULL
    REFERENCES amc_plans(id) ON DELETE CASCADE,
  sort_order       INTEGER     NOT NULL DEFAULT 0,
  created_at       TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(custom_service_id, amc_plan_id)
);

CREATE INDEX IF NOT EXISTS idx_vcs_amc_plan_links_service
  ON vcs_amc_plan_links (custom_service_id, sort_order);

ALTER TABLE vcs_amc_plan_links ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "vcs_amc_links_public_read" ON vcs_amc_plan_links;
CREATE POLICY "vcs_amc_links_public_read"
  ON vcs_amc_plan_links FOR SELECT USING (true);

DROP POLICY IF EXISTS "vcs_amc_links_admin_all" ON vcs_amc_plan_links;
CREATE POLICY "vcs_amc_links_admin_all"
  ON vcs_amc_plan_links FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM admin_users
      WHERE auth_user_id = auth.uid() AND is_active = TRUE
    )
  );

-- ── 4. Rebuild get_vendor_vcs to include availability_status + minimum_order_amount ─

DROP FUNCTION IF EXISTS get_vendor_vcs(UUID, UUID);

CREATE FUNCTION get_vendor_vcs(
  p_vendor_id   UUID,
  p_category_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id                        UUID,
  service_name              TEXT,
  description               TEXT,
  price                     NUMERIC,
  active_price              NUMERIC,
  discount_type             TEXT,
  discount_value            NUMERIC,
  image_url                 TEXT,
  pricing_type              TEXT,
  price_per_minute          NUMERIC,
  duration_minutes          INTEGER,
  vendor_category_id        UUID,
  vendor_node_id            UUID,
  vendor_node_path          TEXT,
  category_name             TEXT,
  vendor_root_category_name TEXT,
  category_icon_key         TEXT,
  rating                    NUMERIC,
  review_count              INTEGER,
  included_items            JSONB,
  excluded_items            JSONB,
  before_after_pairs        JSONB,
  vendor_id                 UUID,
  vendor_name               TEXT,
  warranty_enabled          BOOLEAN,
  warranty_days             INTEGER,
  warranty_covers           TEXT,
  warranty_exclusions       TEXT,
  options_count             INTEGER,
  source_catalog_node_id    UUID,
  loyalty_config            JSONB,
  availability_status       TEXT,
  minimum_order_amount      NUMERIC
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    vsr.id,
    vsr.service_name,
    vsr.description,
    vsr.price,
    vsr.active_price,
    vsr.discount_type,
    vsr.discount_value,
    vsr.image_url,
    vsr.pricing_type,
    vsr.price_per_minute,
    vsr.duration_minutes,
    vsr.vendor_category_id,
    vsr.vendor_node_id,
    vcn.name                            AS vendor_node_path,
    COALESCE(vcn.name, vc.name)         AS category_name,
    vc.name                             AS vendor_root_category_name,
    vc.icon_url                         AS category_icon_key,
    vsr.rating,
    vsr.review_count,
    vsr.included_items,
    vsr.excluded_items,
    vsr.before_after_pairs,
    vsr.vendor_id,
    v.business_name                     AS vendor_name,
    vsr.warranty_enabled,
    vsr.warranty_days,
    vsr.warranty_covers,
    vsr.warranty_exclusions,
    (
      SELECT COALESCE(COUNT(sao.id), 0)::INTEGER
      FROM   service_attributes         sa
      JOIN   service_attribute_options  sao ON sao.attribute_id = sa.id
      WHERE  sa.custom_service_id = vsr.id
    )                                   AS options_count,
    vsr.source_catalog_node_id,
    (
      SELECT cnc.config
      FROM   catalog_node_configs cnc
      WHERE  cnc.custom_service_id = vsr.id
        AND  cnc.module            = 'loyalty'
        AND  cnc.is_enabled        = TRUE
        AND  (cnc.config->>'earn_enabled')::BOOLEAN = TRUE
      LIMIT 1
    )                                   AS loyalty_config,
    vsr.availability_status,
    vsr.minimum_order_amount
  FROM vendor_service_requests vsr
  LEFT JOIN vendor_catalog_nodes vcn ON vcn.id = vsr.vendor_node_id
  LEFT JOIN vendor_categories    vc  ON vc.id  = vsr.vendor_category_id
  JOIN  vendors v ON v.id = vsr.vendor_id
  WHERE vsr.vendor_id    = p_vendor_id
    AND vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND vsr.availability_status <> 'hidden'
    AND (
      p_category_id IS NULL
      OR vsr.vendor_category_id = p_category_id
      OR vsr.vendor_node_id     = p_category_id
    )
  ORDER BY vc.name ASC NULLS LAST, vsr.service_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vendor_vcs(UUID, UUID) TO anon, authenticated;

-- ── 5. get_vcs_amc_plans — customer-facing AMC plans for a VCS service ────────

CREATE OR REPLACE FUNCTION get_vcs_amc_plans(p_custom_service_id UUID)
RETURNS TABLE (
  id                   UUID,
  plan_name            TEXT,
  package_duration     TEXT,
  package_duration_value INTEGER,
  service_interval     TEXT,
  service_interval_value INTEGER,
  price_per_visit      NUMERIC,
  discount_type        TEXT,
  discount_value       NUMERIC,
  is_active            BOOLEAN,
  sort_order           INTEGER
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    ap.id,
    ap.plan_name,
    ap.package_duration,
    ap.package_duration_value,
    ap.service_interval,
    ap.service_interval_value,
    ap.price_per_visit,
    ap.discount_type,
    ap.discount_value,
    ap.is_active,
    val.sort_order
  FROM vcs_amc_plan_links val
  JOIN amc_plans ap ON ap.id = val.amc_plan_id
  WHERE val.custom_service_id = p_custom_service_id
    AND ap.is_active = TRUE
  ORDER BY val.sort_order ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_amc_plans(UUID) TO anon, authenticated;

-- ── 6. get_vcs_showcase_photos — customer-facing photos for a VCS service ─────

CREATE OR REPLACE FUNCTION get_vcs_showcase_photos(p_custom_service_id UUID)
RETURNS TABLE (
  id         UUID,
  image_url  TEXT,
  sort_order INTEGER
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT id, image_url, sort_order
  FROM   vcs_showcase_photos
  WHERE  custom_service_id = p_custom_service_id
  ORDER  BY sort_order ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_showcase_photos(UUID) TO anon, authenticated;

-- ── 7. Extend admin_accept_config_change for new modules ──────────────────────
--
-- New modules handled by this RPC:
--   'faqs'       → DELETE + re-INSERT into service_faqs (custom_service_id)
--   'showcase'   → DELETE + re-INSERT into vcs_showcase_photos
--   'amc_plans'  → DELETE + re-INSERT into vcs_amc_plan_links
--
-- Existing modules (loyalty, scheduling, surge, …) continue to write to
-- catalog_node_configs as before.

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
  v_arr    JSONB;
  v_item   JSONB;
  v_idx    INTEGER;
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

  -- ── Handle new VCS-specific modules ────────────────────────────────────────

  IF v_module = 'faqs' THEN
    -- Replace all FAQs for this custom service.
    DELETE FROM service_faqs WHERE custom_service_id = v_req.parent_request_id;
    v_arr := v_data->'faqs';
    IF v_arr IS NOT NULL AND jsonb_array_length(v_arr) > 0 THEN
      FOR v_idx IN 0 .. jsonb_array_length(v_arr) - 1 LOOP
        v_item := v_arr->v_idx;
        INSERT INTO service_faqs (custom_service_id, question, answer, sort_order)
        VALUES (
          v_req.parent_request_id,
          v_item->>'question',
          v_item->>'answer',
          v_idx
        );
      END LOOP;
    END IF;

  ELSIF v_module = 'showcase' THEN
    -- Replace all showcase photos for this custom service.
    DELETE FROM vcs_showcase_photos WHERE custom_service_id = v_req.parent_request_id;
    v_arr := v_data->'photos';
    IF v_arr IS NOT NULL AND jsonb_array_length(v_arr) > 0 THEN
      FOR v_idx IN 0 .. jsonb_array_length(v_arr) - 1 LOOP
        INSERT INTO vcs_showcase_photos (custom_service_id, image_url, sort_order)
        VALUES (
          v_req.parent_request_id,
          v_arr->>v_idx,
          v_idx
        );
      END LOOP;
    END IF;

  ELSIF v_module = 'amc_plans' THEN
    -- Replace all AMC plan links for this custom service.
    DELETE FROM vcs_amc_plan_links WHERE custom_service_id = v_req.parent_request_id;
    v_arr := v_data->'plan_ids';
    IF v_arr IS NOT NULL AND jsonb_array_length(v_arr) > 0 THEN
      FOR v_idx IN 0 .. jsonb_array_length(v_arr) - 1 LOOP
        INSERT INTO vcs_amc_plan_links (custom_service_id, amc_plan_id, sort_order)
        VALUES (
          v_req.parent_request_id,
          (v_arr->>v_idx)::UUID,
          v_idx
        )
        ON CONFLICT (custom_service_id, amc_plan_id) DO UPDATE
          SET sort_order = EXCLUDED.sort_order;
      END LOOP;
    END IF;

  ELSE
    -- Existing modules: loyalty, scheduling, surge, preferred_vendors, etc.
    -- Write to catalog_node_configs as before.
    INSERT INTO catalog_node_configs (module, custom_service_id, config, is_enabled)
    VALUES (v_module, v_req.parent_request_id, v_config, true)
    ON CONFLICT (custom_service_id, module) WHERE custom_service_id IS NOT NULL
    DO UPDATE SET config = EXCLUDED.config, is_enabled = true;
  END IF;

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_config_change(UUID) TO authenticated;

-- ── 8. RLS policy: vendors can update availability_status on their own services ─

-- Allow vendors to directly update availability_status (operational toggle,
-- no admin approval needed — same as is_active).
DROP POLICY IF EXISTS "vsr_vendor_update_availability" ON vendor_service_requests;
CREATE POLICY "vsr_vendor_update_availability"
  ON vendor_service_requests
  FOR UPDATE
  USING (vendor_id = auth.uid())
  WITH CHECK (vendor_id = auth.uid());
