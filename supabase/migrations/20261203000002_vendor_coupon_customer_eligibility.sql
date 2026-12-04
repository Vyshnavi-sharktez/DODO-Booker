-- ============================================================
-- Vendor coupon customer eligibility + max_order_wise_limit
-- ============================================================
-- Updates create_vendor_coupon and update_vendor_coupon RPCs to
-- accept customer_eligibility, max_order_wise_limit, and
-- selected_customer_ids (written to coupon_customer_restrictions).
-- ============================================================

-- ── create_vendor_coupon ──────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.create_vendor_coupon(
  p_code                  TEXT,
  p_discount_type         TEXT,
  p_discount_value        NUMERIC,
  p_description           TEXT      DEFAULT NULL,
  p_min_order_amount      NUMERIC   DEFAULT NULL,
  p_max_discount_amount   NUMERIC   DEFAULT NULL,
  p_usage_limit           INTEGER   DEFAULT NULL,
  p_valid_from            DATE      DEFAULT NULL,
  p_valid_to              DATE      DEFAULT NULL,
  p_is_active             BOOLEAN   DEFAULT TRUE,
  p_customer_eligibility  TEXT      DEFAULT 'all',
  p_max_order_wise_limit  INTEGER   DEFAULT NULL,
  p_selected_customer_ids UUID[]    DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_vendor_id UUID;
  v_coupon_id UUID;
BEGIN
  SELECT id INTO v_vendor_id FROM vendors WHERE auth_user_id = auth.uid() LIMIT 1;
  IF v_vendor_id IS NULL THEN
    RAISE EXCEPTION 'Vendor not found';
  END IF;

  INSERT INTO coupons (
    code, description, discount_type, discount_value,
    min_order_amount, max_discount_amount, usage_limit,
    valid_from, valid_to, is_active, vendor_id,
    applicability_type, applicable_node_ids,
    customer_eligibility, max_order_wise_limit
  ) VALUES (
    UPPER(TRIM(p_code)), p_description, p_discount_type, p_discount_value,
    p_min_order_amount, p_max_discount_amount, p_usage_limit,
    p_valid_from, p_valid_to, p_is_active, v_vendor_id,
    'all', '{}',
    COALESCE(p_customer_eligibility, 'all'), p_max_order_wise_limit
  )
  RETURNING id INTO v_coupon_id;

  -- Insert selected customer restrictions when eligibility = 'selected'
  IF p_customer_eligibility = 'selected' AND p_selected_customer_ids IS NOT NULL THEN
    INSERT INTO coupon_customer_restrictions (coupon_id, customer_id)
    SELECT v_coupon_id, unnest(p_selected_customer_ids)
    ON CONFLICT DO NOTHING;
  END IF;

  RETURN v_coupon_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_vendor_coupon(TEXT, TEXT, NUMERIC, TEXT, NUMERIC, NUMERIC, INTEGER, DATE, DATE, BOOLEAN, TEXT, INTEGER, UUID[]) TO authenticated;

-- ── update_vendor_coupon ──────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.update_vendor_coupon(
  p_coupon_id             UUID,
  p_code                  TEXT,
  p_discount_type         TEXT,
  p_discount_value        NUMERIC,
  p_description           TEXT      DEFAULT NULL,
  p_min_order_amount      NUMERIC   DEFAULT NULL,
  p_max_discount_amount   NUMERIC   DEFAULT NULL,
  p_usage_limit           INTEGER   DEFAULT NULL,
  p_valid_from            DATE      DEFAULT NULL,
  p_valid_to              DATE      DEFAULT NULL,
  p_is_active             BOOLEAN   DEFAULT TRUE,
  p_customer_eligibility  TEXT      DEFAULT 'all',
  p_max_order_wise_limit  INTEGER   DEFAULT NULL,
  p_selected_customer_ids UUID[]    DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_vendor_id UUID;
BEGIN
  SELECT id INTO v_vendor_id FROM vendors WHERE auth_user_id = auth.uid() LIMIT 1;
  IF v_vendor_id IS NULL THEN
    RAISE EXCEPTION 'Vendor not found';
  END IF;

  UPDATE coupons SET
    code                 = UPPER(TRIM(p_code)),
    description          = p_description,
    discount_type        = p_discount_type,
    discount_value       = p_discount_value,
    min_order_amount     = p_min_order_amount,
    max_discount_amount  = p_max_discount_amount,
    usage_limit          = p_usage_limit,
    valid_from           = p_valid_from,
    valid_to             = p_valid_to,
    is_active            = p_is_active,
    customer_eligibility = COALESCE(p_customer_eligibility, 'all'),
    max_order_wise_limit = p_max_order_wise_limit
  WHERE id = p_coupon_id
    AND vendor_id = v_vendor_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Coupon not found or not owned by this vendor';
  END IF;

  -- Replace customer restrictions
  DELETE FROM coupon_customer_restrictions WHERE coupon_id = p_coupon_id;

  IF p_customer_eligibility = 'selected' AND p_selected_customer_ids IS NOT NULL THEN
    INSERT INTO coupon_customer_restrictions (coupon_id, customer_id)
    SELECT p_coupon_id, unnest(p_selected_customer_ids)
    ON CONFLICT DO NOTHING;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_vendor_coupon(UUID, TEXT, TEXT, NUMERIC, TEXT, NUMERIC, NUMERIC, INTEGER, DATE, DATE, BOOLEAN, TEXT, INTEGER, UUID[]) TO authenticated;

-- ── fetch_vendor_coupons: include selected customer IDs ───────────────────────

DROP FUNCTION IF EXISTS public.fetch_vendor_coupons();

CREATE OR REPLACE FUNCTION public.fetch_vendor_coupons()
RETURNS TABLE (
  id                   UUID,
  code                 TEXT,
  description          TEXT,
  discount_type        TEXT,
  discount_value       NUMERIC,
  min_order_amount     NUMERIC,
  max_discount_amount  NUMERIC,
  usage_limit          INTEGER,
  used_count           INTEGER,
  valid_from           DATE,
  valid_to             DATE,
  is_active            BOOLEAN,
  customer_eligibility TEXT,
  max_order_wise_limit INTEGER,
  selected_customer_ids UUID[],
  created_at           TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_vendor_id UUID;
BEGIN
  SELECT vendors.id INTO v_vendor_id FROM vendors WHERE auth_user_id = auth.uid() LIMIT 1;
  IF v_vendor_id IS NULL THEN
    RAISE EXCEPTION 'Vendor not found';
  END IF;

  RETURN QUERY
  SELECT
    c.id,
    c.code,
    c.description,
    c.discount_type,
    c.discount_value,
    c.min_order_amount,
    c.max_discount_amount,
    c.usage_limit,
    c.used_count,
    c.valid_from,
    c.valid_to,
    c.is_active,
    COALESCE(c.customer_eligibility, 'all') AS customer_eligibility,
    c.max_order_wise_limit,
    ARRAY_REMOVE(ARRAY_AGG(ccr.customer_id), NULL) AS selected_customer_ids,
    c.created_at
  FROM coupons c
  LEFT JOIN coupon_customer_restrictions ccr ON ccr.coupon_id = c.id
  WHERE c.vendor_id = v_vendor_id
  GROUP BY c.id, c.code, c.description, c.discount_type, c.discount_value,
           c.min_order_amount, c.max_discount_amount, c.usage_limit, c.used_count,
           c.valid_from, c.valid_to, c.is_active, c.customer_eligibility,
           c.max_order_wise_limit, c.created_at
  ORDER BY c.created_at DESC;
END;
$$;

GRANT EXECUTE ON FUNCTION public.fetch_vendor_coupons() TO authenticated;
