-- max_custom_services: enforce limit on vendor root categories (not individual services)
--
-- This replaces the previous trigger which counted vendor_service_requests rows.
-- The correct unit is vendor_catalog_nodes WHERE parent_id IS NULL — the
-- top-level categories a vendor creates (e.g. "Cleaning", "Plumbing").
--
-- Three states in permissions JSON
-- ──────────────────────────────────
--   Key absent / null  →  feature on, no cap (unlimited root categories)
--   false (boolean)    →  feature disabled (block all root category creation)
--   N (integer > 0)    →  feature on, cap of N root categories
--
-- Count semantics
-- ───────────────
-- Counts vendor_catalog_nodes WHERE vendor_id = ? AND parent_id IS NULL.
-- Subcategories (parent_id IS NOT NULL) and individual services do not count.

-- ── 1. Drop old trigger + function that counted vendor_service_requests ────────

DROP TRIGGER IF EXISTS trg_enforce_max_custom_services ON vendor_service_requests;
DROP FUNCTION IF EXISTS fn_enforce_max_custom_services();

-- ── 2. New trigger function on vendor_catalog_nodes ───────────────────────────

CREATE OR REPLACE FUNCTION fn_enforce_max_vcs_root_categories()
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
  -- Only root-level nodes consume a slot; subcategories do not.
  IF NEW.parent_id IS NOT NULL THEN
    RETURN NEW;
  END IF;

  -- Resolve the vendor's active global subscription plan.
  SELECT sp.permissions
    INTO v_permissions
    FROM vendor_subscriptions vs
    JOIN subscription_plans   sp ON sp.id = vs.plan_id
   WHERE vs.vendor_id       = NEW.vendor_id
     AND vs.catalog_node_id IS NULL
     AND vs.status          = 'active'
     AND vs.expiry_date     > NOW()
   LIMIT 1;

  -- No active subscription → no limit enforced.
  IF v_permissions IS NULL THEN
    RETURN NEW;
  END IF;

  -- false sentinel: feature explicitly disabled — block the insert.
  IF (v_permissions->'max_custom_services') = 'false'::jsonb THEN
    RAISE EXCEPTION
      'Custom service creation is not included in this subscription plan.'
    USING ERRCODE = 'P0001';
  END IF;

  -- Cast to integer (safe: boolean false already handled above).
  v_limit := (v_permissions->>'max_custom_services')::INTEGER;

  -- Absent key, null, or non-positive → unlimited.
  IF v_limit IS NULL OR v_limit <= 0 THEN
    RETURN NEW;
  END IF;

  -- Count existing root categories for this vendor.
  SELECT COUNT(*)
    INTO v_count
    FROM vendor_catalog_nodes
   WHERE vendor_id  = NEW.vendor_id
     AND parent_id  IS NULL;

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

DROP TRIGGER IF EXISTS trg_enforce_max_vcs_root_categories ON vendor_catalog_nodes;
CREATE TRIGGER trg_enforce_max_vcs_root_categories
  BEFORE INSERT ON vendor_catalog_nodes
  FOR EACH ROW EXECUTE FUNCTION fn_enforce_max_vcs_root_categories();
