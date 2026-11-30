-- Fix find_or_create_vendor_category for the global vendor_categories schema.
-- Since migration 20261104000001, vendor_categories is a global shared pool:
--  • The per-vendor UNIQUE(vendor_id, name) constraint was dropped
--  • A global expression index on normalized name was added instead
-- The original function used ON CONFLICT (vendor_id, name) which no longer exists.

CREATE OR REPLACE FUNCTION find_or_create_vendor_category(
  p_vendor_id UUID,
  p_name      TEXT
)
RETURNS TABLE (category_id UUID)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id   UUID;
  v_norm TEXT;
BEGIN
  v_norm := LOWER(TRIM(REGEXP_REPLACE(p_name, '\s+', ' ', 'g')));

  -- Search globally (categories are shared across all vendors)
  SELECT id INTO v_id
  FROM   vendor_categories
  WHERE  LOWER(TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g'))) = v_norm
  LIMIT  1;

  IF v_id IS NULL THEN
    INSERT INTO vendor_categories (vendor_id, name)
    VALUES (p_vendor_id, p_name)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_id;

    -- If a concurrent INSERT won the race, fetch the winner
    IF v_id IS NULL THEN
      SELECT id INTO v_id
      FROM   vendor_categories
      WHERE  LOWER(TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g'))) = v_norm
      LIMIT  1;
    END IF;
  END IF;

  RETURN QUERY SELECT v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION find_or_create_vendor_category(UUID, TEXT) TO authenticated;
