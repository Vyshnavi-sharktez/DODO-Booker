-- ============================================================
-- Vendor-owned coupons
-- ============================================================
-- Adds vendor_id to coupons table so vendors can create their
-- own coupon codes scoped to their VCS services.
--
-- Admin coupons:  vendor_id IS NULL  — apply to catalog bookings only.
-- Vendor coupons: vendor_id IS NOT NULL — apply to VCS bookings from
--                 that specific vendor only.
--
-- Code uniqueness:
--   Admin coupon codes are globally unique (vendor_id IS NULL).
--   Vendor coupon codes are unique per vendor (code, vendor_id pair).
--   Two different vendors can share the same code without conflict.
-- ============================================================

-- ── 1. Add vendor_id column ───────────────────────────────────────────────────
ALTER TABLE public.coupons
  ADD COLUMN IF NOT EXISTS vendor_id UUID REFERENCES public.vendors(id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS idx_coupons_vendor_id ON public.coupons(vendor_id);

-- ── 2. Fix code uniqueness to allow per-vendor scoping ────────────────────────
-- Drop the global UNIQUE constraint on code (created as coupons_code_key)
ALTER TABLE public.coupons DROP CONSTRAINT IF EXISTS coupons_code_key;

-- Admin coupons: globally unique codes (vendor_id IS NULL)
CREATE UNIQUE INDEX IF NOT EXISTS idx_coupons_code_admin
  ON public.coupons (code) WHERE vendor_id IS NULL;

-- Vendor coupons: unique code per vendor
CREATE UNIQUE INDEX IF NOT EXISTS idx_coupons_code_vendor
  ON public.coupons (UPPER(code), vendor_id) WHERE vendor_id IS NOT NULL;

-- ── 3. RPCs for vendor coupon management ─────────────────────────────────────

-- fetch_vendor_coupons: vendor retrieves their own coupons
CREATE OR REPLACE FUNCTION public.fetch_vendor_coupons()
RETURNS SETOF public.coupons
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
  RETURN QUERY
    SELECT * FROM coupons
    WHERE vendor_id = v_vendor_id
    ORDER BY created_at DESC;
END;
$$;

GRANT EXECUTE ON FUNCTION public.fetch_vendor_coupons() TO authenticated;

-- create_vendor_coupon
CREATE OR REPLACE FUNCTION public.create_vendor_coupon(
  p_code               TEXT,
  p_discount_type      TEXT,
  p_discount_value     NUMERIC,
  p_description        TEXT      DEFAULT NULL,
  p_min_order_amount   NUMERIC   DEFAULT NULL,
  p_max_discount_amount NUMERIC  DEFAULT NULL,
  p_usage_limit        INTEGER   DEFAULT NULL,
  p_valid_from         DATE      DEFAULT NULL,
  p_valid_to           DATE      DEFAULT NULL,
  p_is_active          BOOLEAN   DEFAULT TRUE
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
    applicability_type, applicable_node_ids
  ) VALUES (
    UPPER(TRIM(p_code)), p_description, p_discount_type, p_discount_value,
    p_min_order_amount, p_max_discount_amount, p_usage_limit,
    p_valid_from, p_valid_to, p_is_active, v_vendor_id,
    'all', '{}'
  )
  RETURNING id INTO v_coupon_id;

  RETURN v_coupon_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_vendor_coupon(TEXT, TEXT, NUMERIC, TEXT, NUMERIC, NUMERIC, INTEGER, DATE, DATE, BOOLEAN) TO authenticated;

-- update_vendor_coupon
CREATE OR REPLACE FUNCTION public.update_vendor_coupon(
  p_coupon_id          UUID,
  p_code               TEXT,
  p_discount_type      TEXT,
  p_discount_value     NUMERIC,
  p_description        TEXT      DEFAULT NULL,
  p_min_order_amount   NUMERIC   DEFAULT NULL,
  p_max_discount_amount NUMERIC  DEFAULT NULL,
  p_usage_limit        INTEGER   DEFAULT NULL,
  p_valid_from         DATE      DEFAULT NULL,
  p_valid_to           DATE      DEFAULT NULL,
  p_is_active          BOOLEAN   DEFAULT TRUE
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
    code                = UPPER(TRIM(p_code)),
    description         = p_description,
    discount_type       = p_discount_type,
    discount_value      = p_discount_value,
    min_order_amount    = p_min_order_amount,
    max_discount_amount = p_max_discount_amount,
    usage_limit         = p_usage_limit,
    valid_from          = p_valid_from,
    valid_to            = p_valid_to,
    is_active           = p_is_active
  WHERE id = p_coupon_id
    AND vendor_id = v_vendor_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Coupon not found or not owned by this vendor';
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_vendor_coupon(UUID, TEXT, TEXT, NUMERIC, TEXT, NUMERIC, NUMERIC, INTEGER, DATE, DATE, BOOLEAN) TO authenticated;

-- delete_vendor_coupon
CREATE OR REPLACE FUNCTION public.delete_vendor_coupon(p_coupon_id UUID)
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

  DELETE FROM coupons
  WHERE id = p_coupon_id
    AND vendor_id = v_vendor_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Coupon not found or not owned by this vendor';
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.delete_vendor_coupon(UUID) TO authenticated;

-- ── 4. Update validate_coupon to handle vendor coupons ────────────────────────
-- New optional p_vendor_id parameter.
-- If the coupon has vendor_id set: p_vendor_id must match and node checks are skipped.
-- If the coupon is an admin coupon (vendor_id IS NULL): normal flow, p_vendor_id ignored.

DROP FUNCTION IF EXISTS validate_coupon(TEXT, NUMERIC, UUID[], UUID);

CREATE OR REPLACE FUNCTION public.validate_coupon(
  p_code          TEXT,
  p_subtotal      NUMERIC,
  p_cart_node_ids UUID[],
  p_customer_id   UUID    DEFAULT NULL,
  p_vendor_id     UUID    DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_coupon              coupons%ROWTYPE;
  v_applicable          BOOLEAN;
  v_applicable_names    TEXT[];
  v_discount            NUMERIC;
  v_customer_order_count INTEGER;
BEGIN
  -- ── Find the coupon ────────────────────────────────────────────────────────
  SELECT * INTO v_coupon
  FROM coupons
  WHERE UPPER(code) = UPPER(p_code)
    AND is_active = TRUE
    AND (
      -- Admin coupon: match when no vendor context
      (vendor_id IS NULL AND p_vendor_id IS NULL)
      -- Vendor coupon: match the specific vendor
      OR (vendor_id IS NOT NULL AND vendor_id = p_vendor_id)
    );

  IF NOT FOUND THEN
    RETURN jsonb_build_object('valid', false, 'error', 'Coupon not found or not applicable here.');
  END IF;

  -- ── Date validity ──────────────────────────────────────────────────────────
  IF v_coupon.valid_from IS NOT NULL AND CURRENT_DATE < v_coupon.valid_from THEN
    RETURN jsonb_build_object('valid', false, 'error', 'This coupon is not active yet.');
  END IF;

  IF v_coupon.valid_to IS NOT NULL AND CURRENT_DATE > v_coupon.valid_to THEN
    RETURN jsonb_build_object('valid', false, 'error', 'This coupon has expired.');
  END IF;

  -- ── Global usage limit ─────────────────────────────────────────────────────
  IF v_coupon.usage_limit IS NOT NULL AND v_coupon.used_count >= v_coupon.usage_limit THEN
    RETURN jsonb_build_object('valid', false, 'error', 'This coupon has reached its usage limit.');
  END IF;

  -- ── Customer eligibility ───────────────────────────────────────────────────
  IF v_coupon.customer_eligibility = 'selected' THEN
    IF p_customer_id IS NULL THEN
      RETURN jsonb_build_object('valid', false, 'error', 'This coupon is restricted to selected customers.');
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM coupon_customer_restrictions
      WHERE coupon_id   = v_coupon.id
        AND customer_id = p_customer_id
    ) THEN
      RETURN jsonb_build_object('valid', false, 'error', 'This coupon is not available for your account.');
    END IF;
  END IF;

  -- ── Max Order Wise: minimum total-order threshold ──────────────────────────
  IF v_coupon.customer_eligibility = 'all'
     AND v_coupon.max_order_wise_limit IS NOT NULL THEN

    IF p_customer_id IS NULL THEN
      RETURN jsonb_build_object('valid', false, 'error', 'Please sign in to use this coupon.');
    END IF;

    SELECT COUNT(*)::INTEGER INTO v_customer_order_count
    FROM bookings
    WHERE customer_id = p_customer_id
      AND status NOT IN ('cancelled', 'rejected');

    IF v_customer_order_count < v_coupon.max_order_wise_limit THEN
      RETURN jsonb_build_object(
        'valid', false,
        'error', format(
          'This coupon requires a minimum of %s completed orders. You currently have %s.',
          v_coupon.max_order_wise_limit,
          v_customer_order_count
        )
      );
    END IF;
  END IF;

  -- ── Minimum order amount ───────────────────────────────────────────────────
  IF v_coupon.min_order_amount IS NOT NULL AND p_subtotal < v_coupon.min_order_amount THEN
    RETURN jsonb_build_object(
      'valid', false,
      'error', format('Minimum order amount is ₹%s.', v_coupon.min_order_amount::INTEGER)
    );
  END IF;

  -- ── Applicability check (admin coupons only; vendor coupons skip this) ─────
  IF v_coupon.vendor_id IS NULL THEN
    IF v_coupon.applicability_type = 'all' OR array_length(v_coupon.applicable_node_ids, 1) IS NULL THEN
      v_applicable := TRUE;

    ELSIF v_coupon.applicability_type = 'services' THEN
      SELECT EXISTS (
        SELECT 1 FROM unnest(p_cart_node_ids) AS t(id)
        WHERE t.id = ANY(v_coupon.applicable_node_ids)
      ) INTO v_applicable;

    ELSIF v_coupon.applicability_type = 'categories' THEN
      SELECT EXISTS (
        WITH RECURSIVE ancestors AS (
          SELECT t.id AS node_id FROM unnest(p_cart_node_ids) AS t(id)
          UNION
          SELECT cnr.parent_id
          FROM catalog_node_relationships cnr
          INNER JOIN ancestors a ON cnr.child_id = a.node_id
        )
        SELECT 1 FROM ancestors
        WHERE node_id = ANY(v_coupon.applicable_node_ids)
      ) INTO v_applicable;

    ELSE
      v_applicable := FALSE;
    END IF;

    IF NOT v_applicable THEN
      SELECT ARRAY_AGG(name ORDER BY name) INTO v_applicable_names
      FROM catalog_nodes
      WHERE id = ANY(v_coupon.applicable_node_ids);

      RETURN jsonb_build_object(
        'valid', false,
        'error', CASE
          WHEN v_applicable_names IS NOT NULL AND array_length(v_applicable_names, 1) > 0
          THEN format('This coupon is valid only on: %s.', array_to_string(v_applicable_names, ', '))
          ELSE 'This coupon is not valid for items in your cart.'
        END
      );
    END IF;
  END IF;

  -- ── Discount calculation ───────────────────────────────────────────────────
  IF v_coupon.discount_type = 'percentage' THEN
    v_discount := p_subtotal * (v_coupon.discount_value / 100.0);
    IF v_coupon.max_discount_amount IS NOT NULL THEN
      v_discount := LEAST(v_discount, v_coupon.max_discount_amount);
    END IF;
  ELSE
    v_discount := v_coupon.discount_value;
  END IF;
  v_discount := LEAST(v_discount, p_subtotal);

  RETURN jsonb_build_object(
    'valid',     true,
    'coupon_id', v_coupon.id,
    'discount',  v_discount
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.validate_coupon(TEXT, NUMERIC, UUID[], UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.validate_coupon(TEXT, NUMERIC, UUID[], UUID, UUID) TO anon;
