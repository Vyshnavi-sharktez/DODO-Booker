-- Fix fetch_vendor_coupons return type mismatch.
-- The coupons.valid_from and valid_to columns are TIMESTAMPTZ in the DB
-- but the function declared them as DATE, causing error 42804.

DROP FUNCTION IF EXISTS public.fetch_vendor_coupons();

CREATE FUNCTION public.fetch_vendor_coupons()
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
  valid_from           TIMESTAMPTZ,
  valid_to             TIMESTAMPTZ,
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
