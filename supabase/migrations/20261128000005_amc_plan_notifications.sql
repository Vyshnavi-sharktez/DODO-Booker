-- AMC plan proposal notifications.
--
-- Problems fixed:
--   1. fn_notify_admin_vendor_service_request had no explicit branch for
--      vcs_amc_plan_new, so admin got a generic "New Service Request" message
--      (or nothing if 20261128000004 was applied before this, since that
--      migration also accidentally dropped the delete_service branch).
--   2. admin_accept/reject_vcs_amc_plan sent no vendor notification.

-- ── 1. Admin INSERT trigger — explicit branches for amc + delete_service ────────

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

  -- vcs_amc_plan_new: vendor proposed an AMC plan for a custom service.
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

-- ── 2. admin_accept_vcs_amc_plan — notify vendor on approval ────────────────────

CREATE OR REPLACE FUNCTION public.admin_accept_vcs_amc_plan(p_request_id UUID)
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
  WHERE id = p_request_id AND request_type = 'vcs_amc_plan_new'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'vcs_amc_plan_new request not found: %', p_request_id;
  END IF;

  IF v_req.parent_request_id IS NULL THEN
    RAISE EXCEPTION 'Missing parent_request_id (custom service ID)';
  END IF;

  v_data := COALESCE(v_req.request_data, '{}'::JSONB);

  INSERT INTO amc_plans (
    plan_name, package_duration, package_duration_value,
    service_interval, service_interval_value,
    price_per_visit, discount_type, discount_value, is_active
  ) VALUES (
    v_data->>'plan_name',
    COALESCE(v_data->>'package_duration', 'yearly'),
    NULLIF(v_data->>'package_duration_value', '')::INTEGER,
    COALESCE(v_data->>'service_interval', 'monthly'),
    NULLIF(v_data->>'service_interval_value', '')::INTEGER,
    COALESCE((v_data->>'price_per_visit')::NUMERIC, 0),
    COALESCE(v_data->>'discount_type', 'percentage'),
    COALESCE((v_data->>'discount_value')::NUMERIC, 0),
    TRUE
  )
  RETURNING id INTO v_plan_id;

  INSERT INTO vcs_amc_plan_links (custom_service_id, amc_plan_id, sort_order)
  VALUES (v_req.parent_request_id, v_plan_id, 0)
  ON CONFLICT (custom_service_id, amc_plan_id) DO NOTHING;

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;

  -- Notify vendor
  INSERT INTO notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES (
    'vendor', v_req.vendor_id,
    'AMC Plan Approved',
    'Your AMC plan proposal for "' || v_req.service_name || '"'
      || CASE WHEN (v_data->>'plan_name') IS NOT NULL
              THEN ' ("' || (v_data->>'plan_name') || '")'
              ELSE '' END
      || ' has been approved and is now active.',
    'vendor_service_request', 'vendor_service_request', p_request_id, FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_vcs_amc_plan(UUID) TO authenticated;

-- ── 3. admin_reject_vcs_amc_plan — notify vendor on rejection ───────────────────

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
  WHERE id = p_request_id AND request_type = 'vcs_amc_plan_new';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'vcs_amc_plan_new request not found: %', p_request_id;
  END IF;

  UPDATE vendor_service_requests
    SET status           = 'rejected',
        rejection_reason = p_reason,
        updated_at       = NOW()
  WHERE id = p_request_id AND request_type = 'vcs_amc_plan_new';

  -- Notify vendor
  INSERT INTO notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES (
    'vendor', v_req.vendor_id,
    'AMC Plan Not Approved',
    'Your AMC plan proposal for "' || v_req.service_name || '" was not approved.'
      || CASE WHEN p_reason IS NOT NULL AND TRIM(p_reason) <> ''
              THEN ' Reason: ' || TRIM(p_reason)
              ELSE '' END,
    'vendor_service_request', 'vendor_service_request', p_request_id, FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_reject_vcs_amc_plan(UUID, TEXT) TO authenticated;
