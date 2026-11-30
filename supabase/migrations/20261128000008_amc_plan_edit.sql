-- AMC plan edit support.
--
-- New request_type 'vcs_amc_plan_edit' submitted when a vendor edits an
-- existing (accepted) AMC plan. Admin approving this updates the existing
-- amc_plans row rather than inserting a new one.

-- ── 1. Accept an AMC plan edit ───────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.admin_accept_vcs_amc_plan_edit(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req     vendor_service_requests%ROWTYPE;
  v_data    JSONB;
  v_plan_id UUID;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM admin_users WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id AND request_type = 'vcs_amc_plan_edit'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'vcs_amc_plan_edit request not found: %', p_request_id;
  END IF;

  v_data    := COALESCE(v_req.request_data, '{}'::JSONB);
  v_plan_id := (v_data->>'existing_plan_id')::UUID;

  IF v_plan_id IS NULL THEN
    RAISE EXCEPTION 'Missing existing_plan_id in request_data';
  END IF;

  UPDATE amc_plans
  SET
    plan_name              = v_data->>'plan_name',
    package_duration       = COALESCE(v_data->>'package_duration', package_duration),
    package_duration_value = COALESCE(NULLIF(v_data->>'package_duration_value', '')::INTEGER, package_duration_value),
    service_interval       = COALESCE(v_data->>'service_interval', service_interval),
    service_interval_value = COALESCE(NULLIF(v_data->>'service_interval_value', '')::INTEGER, service_interval_value),
    price_per_visit        = COALESCE((v_data->>'price_per_visit')::NUMERIC, price_per_visit),
    discount_type          = COALESCE(v_data->>'discount_type', discount_type),
    discount_value         = COALESCE((v_data->>'discount_value')::NUMERIC, discount_value),
    updated_at             = NOW()
  WHERE id = v_plan_id;

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;

  -- Notify vendor
  INSERT INTO notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES (
    'vendor', v_req.vendor_id,
    'AMC Plan Update Approved',
    'Your edit to the AMC plan for "' || v_req.service_name || '"'
      || CASE WHEN (v_data->>'plan_name') IS NOT NULL
              THEN ' ("' || (v_data->>'plan_name') || '")'
              ELSE '' END
      || ' has been approved.',
    'vendor_service_request', 'vendor_service_request', p_request_id, FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_vcs_amc_plan_edit(UUID) TO authenticated;

-- ── 2. Reject — handle both new and edit types ───────────────────────────────

CREATE OR REPLACE FUNCTION public.admin_reject_vcs_amc_plan(
  p_request_id UUID,
  p_reason     TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req vendor_service_requests%ROWTYPE;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM admin_users WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id
    AND request_type IN ('vcs_amc_plan_new', 'vcs_amc_plan_edit');

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AMC plan request not found: %', p_request_id;
  END IF;

  UPDATE vendor_service_requests
    SET status           = 'rejected',
        rejection_reason = p_reason,
        updated_at       = NOW()
  WHERE id = p_request_id;

  INSERT INTO notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES (
    'vendor', v_req.vendor_id,
    CASE v_req.request_type
      WHEN 'vcs_amc_plan_edit' THEN 'AMC Plan Update Not Approved'
      ELSE 'AMC Plan Not Approved'
    END,
    CASE v_req.request_type
      WHEN 'vcs_amc_plan_edit'
        THEN 'Your edit to the AMC plan for "' || v_req.service_name || '" was not approved.'
      ELSE 'Your AMC plan proposal for "' || v_req.service_name || '" was not approved.'
    END
      || CASE WHEN p_reason IS NOT NULL AND TRIM(p_reason) <> ''
              THEN ' Reason: ' || TRIM(p_reason)
              ELSE '' END,
    'vendor_service_request', 'vendor_service_request', p_request_id, FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_reject_vcs_amc_plan(UUID, TEXT) TO authenticated;

-- ── 3. Admin INSERT trigger — add vcs_amc_plan_edit branch ──────────────────

CREATE OR REPLACE FUNCTION fn_notify_admin_vendor_service_request()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_vendor_name TEXT;
  v_root_name   TEXT;
  v_root_id     UUID;
  v_plan_name   TEXT;
BEGIN
  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO v_vendor_name FROM vendors WHERE id = NEW.vendor_id;

  -- price_change
  IF NEW.request_type = 'price_change' THEN
    INSERT INTO notifications (user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at)
    VALUES ('admin', NULL, 'Price Change Request',
      COALESCE(v_vendor_name, 'A vendor')
        || ' requested a price change for "' || NEW.service_name || '".',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW());
    RETURN NEW;
  END IF;

  -- delete_service
  IF NEW.request_type = 'delete_service' THEN
    INSERT INTO notifications (user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at)
    VALUES ('admin', NULL, 'Service Deletion Request',
      COALESCE(v_vendor_name, 'A vendor')
        || ' requested deletion of "' || NEW.service_name || '".',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW());
    RETURN NEW;
  END IF;

  -- vcs_amc_plan_new
  IF NEW.request_type = 'vcs_amc_plan_new' THEN
    v_plan_name := NEW.request_data->>'plan_name';
    INSERT INTO notifications (user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at)
    VALUES ('admin', NULL, 'New AMC Plan Proposal',
      COALESCE(v_vendor_name, 'A vendor')
        || ' proposed an AMC plan for "' || NEW.service_name || '"'
        || CASE WHEN v_plan_name IS NOT NULL AND TRIM(v_plan_name) <> ''
                THEN ': "' || TRIM(v_plan_name) || '"'
                ELSE '' END || '.',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW());
    RETURN NEW;
  END IF;

  -- vcs_amc_plan_edit
  IF NEW.request_type = 'vcs_amc_plan_edit' THEN
    v_plan_name := NEW.request_data->>'plan_name';
    INSERT INTO notifications (user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at)
    VALUES ('admin', NULL, 'AMC Plan Edit Request',
      COALESCE(v_vendor_name, 'A vendor')
        || ' submitted an edit to an AMC plan for "' || NEW.service_name || '"'
        || CASE WHEN v_plan_name IS NOT NULL AND TRIM(v_plan_name) <> ''
                THEN ': "' || TRIM(v_plan_name) || '"'
                ELSE '' END || '.',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW());
    RETURN NEW;
  END IF;

  -- DODO clones: single summary notification sent by Dart after batch completes.
  IF NEW.source_catalog_node_id IS NOT NULL THEN RETURN NEW; END IF;

  -- new_service inside a vendor-catalog tree: batch per root per 60 seconds.
  IF NEW.request_type = 'new_service' AND NEW.vendor_node_id IS NOT NULL THEN
    WITH RECURSIVE vcn_path AS (
      SELECT id, name, parent_id FROM vendor_catalog_nodes WHERE id = NEW.vendor_node_id
      UNION ALL
      SELECT vcn.id, vcn.name, vcn.parent_id FROM vendor_catalog_nodes vcn
      JOIN vcn_path vp ON vcn.id = vp.parent_id
    )
    SELECT id, name INTO v_root_id, v_root_name FROM vcn_path WHERE parent_id IS NULL LIMIT 1;

    IF NOT EXISTS (
      SELECT 1 FROM notifications
      WHERE user_type = 'admin' AND user_id IS NULL
        AND notification_type = 'vendor_tree_service_request'
        AND entity_id = v_root_id
        AND created_at > NOW() - INTERVAL '60 seconds'
    ) THEN
      INSERT INTO notifications (user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at)
      VALUES ('admin', NULL, 'New Tree Services',
        COALESCE(v_vendor_name, 'A vendor') || ' submitted services under "'
          || COALESCE(v_root_name, 'their catalog') || '".',
        'vendor_tree_service_request', 'vendor_catalog_node', v_root_id, FALSE, NOW());
    END IF;
    RETURN NEW;
  END IF;

  -- Default: non-tree custom service.
  INSERT INTO notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES ('admin', NULL, 'New Service Request',
    COALESCE(v_vendor_name, 'A vendor')
      || ' requested a new service: "' || NEW.service_name || '".',
    'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW());
  RETURN NEW;
END;
$$;
