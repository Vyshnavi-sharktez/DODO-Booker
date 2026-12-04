-- Admin-created services bypass the subscription visibility gate.
--
-- When admin creates services directly for a vendor (no subscription),
-- those services must be visible to customers regardless of subscription status.
--
-- Changes:
--   1. Add is_admin_created to vendor_service_requests (default FALSE)
--   2. Update admin_create_custom_service to stamp is_admin_created = TRUE
--   3. Update all 5 customer-facing RPCs: bypass subscription gate when
--      the vendor has at least one admin-created active service

-- ── 1. Column ─────────────────────────────────────────────────────────────────

ALTER TABLE public.vendor_service_requests
  ADD COLUMN IF NOT EXISTS is_admin_created BOOLEAN NOT NULL DEFAULT FALSE;

-- ── 2. admin_create_custom_service ───────────────────────────────────────────

DROP FUNCTION IF EXISTS public.admin_create_custom_service(UUID,TEXT,TEXT,NUMERIC,NUMERIC,TEXT,UUID,TEXT,TEXT,NUMERIC,JSONB,JSONB,BOOLEAN,INT,TEXT,TEXT,JSONB,UUID,UUID);

CREATE FUNCTION public.admin_create_custom_service(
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
    request_type, status, is_active, is_admin_created
  ) VALUES (
    p_vendor_id, p_service_name, p_description,
    p_price, p_active_price, p_image_url,
    p_vendor_category_id, p_vendor_node_id, p_source_catalog_node_id,
    p_pricing_type, p_discount_type, p_discount_value,
    COALESCE(p_included_items, '[]'::jsonb),
    COALESCE(p_excluded_items, '[]'::jsonb),
    p_warranty_enabled, p_warranty_days, p_warranty_covers, p_warranty_exclusions,
    'new_service', 'completed', true, true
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

-- ── Shared bypass fragment (used in all 5 RPCs below) ────────────────────────
--
-- OR EXISTS (
--   SELECT 1 FROM public.vendor_service_requests
--   WHERE vendor_id = v.id AND is_admin_created = TRUE
--     AND status = 'completed' AND is_active = TRUE
-- )
--
-- Added as the last OR branch inside the unified subscription gate so that
-- vendors with admin-created services are always visible regardless of sub.

-- ── 3a. get_vcs_categories ───────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.get_vcs_categories()
RETURNS TABLE (
  id           UUID,
  name         TEXT,
  slug         TEXT,
  icon_key     TEXT,
  image_url    TEXT,
  sort_order   INTEGER,
  vendor_count BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    vc.id,
    vc.name,
    NULL::TEXT  AS slug,
    NULL::TEXT  AS icon_key,
    vc.icon_url AS image_url,
    0::INTEGER  AS sort_order,
    COUNT(DISTINCT vsr.vendor_id) AS vendor_count
  FROM public.vendor_categories vc
  JOIN public.vendor_service_requests vsr ON vsr.vendor_category_id = vc.id
  JOIN public.vendors v                   ON v.id = vsr.vendor_id
  WHERE vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND (
      COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_enabled'), 'false') <> 'true'
      OR COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_require_active'), 'false') <> 'true'
      OR EXISTS (
        SELECT 1 FROM public.vendor_subscriptions vs
        WHERE vs.vendor_id       = v.id
          AND vs.catalog_node_id IS NULL
          AND vs.status          = 'active'
          AND vs.expiry_date     > NOW() - (
            COALESCE(NULLIF(TRIM(COALESCE(
              (SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_grace_period_days'), '0'
            )), ''), '0')::INT || ' days'
          )::INTERVAL
      )
      OR EXISTS (
        SELECT 1 FROM public.vendor_service_requests asc2
        WHERE asc2.vendor_id       = v.id
          AND asc2.is_admin_created = TRUE
          AND asc2.status          = 'completed'
          AND asc2.is_active       = TRUE
      )
    )
  GROUP BY vc.id, vc.name, vc.icon_url
  HAVING COUNT(DISTINCT vsr.vendor_id) > 0
  ORDER BY vendor_count DESC, vc.name ASC;
$$;

GRANT EXECUTE ON FUNCTION public.get_vcs_categories() TO anon, authenticated;

-- ── 3b. get_vcs_vendors ──────────────────────────────────────────────────────

DROP FUNCTION IF EXISTS public.get_vcs_vendors(UUID, FLOAT8, FLOAT8);

CREATE FUNCTION public.get_vcs_vendors(
  p_category_id UUID   DEFAULT NULL,
  p_lat         FLOAT8 DEFAULT NULL,
  p_lng         FLOAT8 DEFAULT NULL
)
RETURNS TABLE (
  id                UUID,
  business_name     TEXT,
  rating            NUMERIC,
  profile_image_url TEXT,
  is_online         BOOLEAN,
  service_count     BIGINT,
  city              TEXT,
  total_reviews     BIGINT,
  min_service_price NUMERIC
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    v.id,
    v.business_name,
    v.rating::NUMERIC                 AS rating,
    v.profile_image_url,
    v.is_online,
    COUNT(DISTINCT vsr.id)            AS service_count,
    v.city,
    (
      SELECT COALESCE(SUM(r.review_count), 0)
      FROM   public.vendor_service_requests r
      WHERE  r.vendor_id    = v.id
        AND  r.request_type = 'new_service'
        AND  r.status       = 'completed'
        AND  r.is_active    = true
    )::BIGINT                         AS total_reviews,
    MIN(vsr.active_price)             AS min_service_price
  FROM public.vendors v
  JOIN public.vendor_service_requests vsr ON vsr.vendor_id = v.id
  WHERE (p_category_id IS NULL OR vsr.vendor_category_id = p_category_id)
    AND vsr.request_type   = 'new_service'
    AND vsr.status         = 'completed'
    AND vsr.is_active      = true
    AND v.is_active        = true
    AND (
      COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_enabled'), 'false') <> 'true'
      OR COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_require_active'), 'false') <> 'true'
      OR EXISTS (
        SELECT 1 FROM public.vendor_subscriptions vs
        WHERE vs.vendor_id       = v.id
          AND vs.catalog_node_id IS NULL
          AND vs.status          = 'active'
          AND vs.expiry_date     > NOW() - (
            COALESCE(NULLIF(TRIM(COALESCE(
              (SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_grace_period_days'), '0'
            )), ''), '0')::INT || ' days'
          )::INTERVAL
      )
      OR EXISTS (
        SELECT 1 FROM public.vendor_service_requests asc2
        WHERE asc2.vendor_id       = v.id
          AND asc2.is_admin_created = TRUE
          AND asc2.status          = 'completed'
          AND asc2.is_active       = TRUE
      )
    )
    AND (
      p_lat IS NULL OR p_lng IS NULL
      OR EXISTS (
        SELECT 1
        FROM   public.vendor_serving_area_assignments vsaa
        JOIN   public.vendor_serving_areas vsa ON vsa.id = vsaa.serving_area_id
        WHERE  vsaa.vendor_id = v.id
          AND  vsa.is_active  = true
          AND  (
            2.0 * 6371.0 * asin(sqrt(
              power(sin(radians((vsa.latitude  - p_lat) / 2.0)), 2) +
              cos(radians(p_lat)) * cos(radians(vsa.latitude)) *
              power(sin(radians((vsa.longitude - p_lng) / 2.0)), 2)
            ))
          ) <= vsa.radius_km
      )
    )
  GROUP BY v.id, v.business_name, v.rating, v.profile_image_url, v.is_online, v.city
  ORDER BY v.rating DESC NULLS LAST, v.business_name ASC;
$$;

GRANT EXECUTE ON FUNCTION public.get_vcs_vendors(UUID, FLOAT8, FLOAT8) TO anon, authenticated;

-- ── 3c. get_vcs_vendor_service_names ─────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.get_vcs_vendor_service_names(p_category_id UUID)
RETURNS TABLE (
  vendor_id    UUID,
  service_name TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT DISTINCT
    vsr.vendor_id,
    vsr.service_name
  FROM public.vendor_service_requests vsr
  JOIN public.vendors v ON v.id = vsr.vendor_id
  WHERE vsr.vendor_category_id = p_category_id
    AND vsr.request_type       = 'new_service'
    AND vsr.status             = 'completed'
    AND vsr.is_active          = true
    AND v.is_active            = true
    AND (
      COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_enabled'), 'false') <> 'true'
      OR COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_require_active'), 'false') <> 'true'
      OR EXISTS (
        SELECT 1 FROM public.vendor_subscriptions vs
        WHERE vs.vendor_id       = v.id
          AND vs.catalog_node_id IS NULL
          AND vs.status          = 'active'
          AND vs.expiry_date     > NOW() - (
            COALESCE(NULLIF(TRIM(COALESCE(
              (SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_grace_period_days'), '0'
            )), ''), '0')::INT || ' days'
          )::INTERVAL
      )
      OR EXISTS (
        SELECT 1 FROM public.vendor_service_requests asc2
        WHERE asc2.vendor_id       = v.id
          AND asc2.is_admin_created = TRUE
          AND asc2.status          = 'completed'
          AND asc2.is_active       = TRUE
      )
    )
  ORDER BY vsr.service_name;
$$;

GRANT EXECUTE ON FUNCTION public.get_vcs_vendor_service_names(UUID) TO anon, authenticated;

-- ── 3d. search_vendor_custom_services ────────────────────────────────────────

DROP FUNCTION IF EXISTS public.search_vendor_custom_services(TEXT);

CREATE FUNCTION public.search_vendor_custom_services(p_query TEXT)
RETURNS TABLE (
  id                 UUID,
  service_name       TEXT,
  description        TEXT,
  price              NUMERIC,
  active_price       NUMERIC,
  discount_type      TEXT,
  discount_value     NUMERIC,
  image_url          TEXT,
  vendor_id          UUID,
  vendor_name        TEXT,
  rating             NUMERIC,
  review_count       INTEGER,
  included_items     JSONB,
  excluded_items     JSONB,
  before_after_pairs JSONB,
  vendor_category_id UUID,
  pricing_type       TEXT,
  price_per_minute   NUMERIC,
  duration_minutes   INTEGER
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
    vsr.vendor_id,
    v.business_name      AS vendor_name,
    vsr.rating,
    vsr.review_count,
    vsr.included_items,
    vsr.excluded_items,
    vsr.before_after_pairs,
    vsr.vendor_category_id,
    vsr.pricing_type,
    vsr.price_per_minute,
    vsr.duration_minutes
  FROM public.vendor_service_requests vsr
  JOIN public.vendors v ON v.id = vsr.vendor_id
  WHERE vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND (
      COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_enabled'), 'false') <> 'true'
      OR COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_require_active'), 'false') <> 'true'
      OR EXISTS (
        SELECT 1 FROM public.vendor_subscriptions vs
        WHERE vs.vendor_id       = v.id
          AND vs.catalog_node_id IS NULL
          AND vs.status          = 'active'
          AND vs.expiry_date     > NOW() - (
            COALESCE(NULLIF(TRIM(COALESCE(
              (SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_grace_period_days'), '0'
            )), ''), '0')::INT || ' days'
          )::INTERVAL
      )
      OR EXISTS (
        SELECT 1 FROM public.vendor_service_requests asc2
        WHERE asc2.vendor_id       = v.id
          AND asc2.is_admin_created = TRUE
          AND asc2.status          = 'completed'
          AND asc2.is_active       = TRUE
      )
    )
    AND (
      vsr.service_name   ILIKE '%' || p_query || '%'
      OR vsr.description ILIKE '%' || p_query || '%'
    )
  ORDER BY vsr.service_name
  LIMIT 50;
$$;

GRANT EXECUTE ON FUNCTION public.search_vendor_custom_services(TEXT) TO anon, authenticated;

-- ── 3e. get_instahelp_vendors_by_location ────────────────────────────────────

CREATE OR REPLACE FUNCTION public.get_instahelp_vendors_by_location(
  p_lat FLOAT8,
  p_lng FLOAT8
)
RETURNS TABLE (
  id                UUID,
  business_name     TEXT,
  profile_image_url TEXT,
  is_online         BOOLEAN,
  rating            NUMERIC,
  service_count     BIGINT,
  min_service_price NUMERIC,
  city              TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    v.id,
    v.business_name,
    v.profile_image_url,
    v.is_online,
    v.rating::NUMERIC,
    COUNT(DISTINCT vsr.id)      AS service_count,
    MIN(vsr.price)::NUMERIC     AS min_service_price,
    v.city
  FROM public.vendors v
  LEFT JOIN public.vendor_serving_area_assignments vsaa ON vsaa.vendor_id = v.id
  LEFT JOIN public.service_availability_areas saa
         ON saa.id = vsaa.serving_area_id AND saa.is_active = TRUE
  LEFT JOIN public.vendor_service_requests vsr
         ON vsr.vendor_id = v.id AND vsr.status = 'approved' AND vsr.is_active = TRUE
  WHERE v.is_active = TRUE
    AND (
      vsaa.vendor_id IS NULL
      OR (
        (2.0 * 6371.0 * asin(sqrt(
          power(sin(radians((saa.latitude  - p_lat) / 2.0)), 2) +
          cos(radians(p_lat)) * cos(radians(saa.latitude)) *
          power(sin(radians((saa.longitude - p_lng) / 2.0)), 2)
        ))) <= saa.radius_km
      )
    )
    AND (
      COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_enabled'), 'false') <> 'true'
      OR COALESCE((SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_require_active'), 'false') <> 'true'
      OR EXISTS (
        SELECT 1 FROM public.vendor_subscriptions vs
        WHERE vs.vendor_id       = v.id
          AND vs.catalog_node_id IS NULL
          AND vs.status          = 'active'
          AND vs.expiry_date     > NOW() - (
            COALESCE(NULLIF(TRIM(COALESCE(
              (SELECT setting_value FROM public.settings WHERE setting_key = 'subscription_grace_period_days'), '0'
            )), ''), '0')::INT || ' days'
          )::INTERVAL
      )
      OR EXISTS (
        SELECT 1 FROM public.vendor_service_requests asc2
        WHERE asc2.vendor_id       = v.id
          AND asc2.is_admin_created = TRUE
          AND asc2.status          = 'completed'
          AND asc2.is_active       = TRUE
      )
    )
  GROUP BY v.id, v.business_name, v.profile_image_url, v.is_online, v.rating, v.city
  ORDER BY v.is_online DESC NULLS LAST, v.rating DESC NULLS LAST, v.business_name;
$$;

GRANT EXECUTE ON FUNCTION public.get_instahelp_vendors_by_location(FLOAT8, FLOAT8) TO anon, authenticated;
