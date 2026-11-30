-- Single consolidated admin notification when a vendor adds DODO clone services.
-- Previously the INSERT trigger fired once per cloned row → N notifications.
-- Fix:
--   1. Suppress trigger for DODO clones (source_catalog_node_id IS NOT NULL).
--   2. New RPC notify_admin_service_submission called by Dart after the batch
--      completes — sends exactly ONE notification summarising the whole operation.

-- ── 1. Admin INSERT trigger — skip DODO clones ───────────────────────────────

CREATE OR REPLACE FUNCTION fn_notify_admin_vendor_service_request()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_vendor_name TEXT;
  v_root_name   TEXT;
  v_root_id     UUID;
BEGIN
  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO v_vendor_name FROM vendors WHERE id = NEW.vendor_id;

  IF NEW.request_type = 'price_change' THEN
    INSERT INTO notifications (user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at)
    VALUES ('admin', NULL, 'Price Change Request',
      COALESCE(v_vendor_name, 'A vendor')
        || ' requested a price change for "' || NEW.service_name || '".',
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

-- ── 2. Summary notification RPC called by Dart once per clone batch ───────────

CREATE OR REPLACE FUNCTION notify_admin_service_submission(
  p_vendor_id     UUID,
  p_category_name TEXT,
  p_service_names TEXT[]
)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_vendor_name TEXT;
  v_count       INT;
  v_preview     TEXT;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM vendors WHERE id = p_vendor_id AND auth_user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO v_vendor_name FROM vendors WHERE id = p_vendor_id;

  v_count := COALESCE(array_length(p_service_names, 1), 0);
  IF v_count = 0 THEN RETURN; END IF;

  IF v_count <= 3 THEN
    v_preview := array_to_string(p_service_names, ', ');
  ELSE
    v_preview := p_service_names[1] || ', ' || p_service_names[2]
      || ', ' || p_service_names[3] || ' and ' || (v_count - 3) || ' more';
  END IF;

  INSERT INTO notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES (
    'admin', NULL,
    'New Services Added',
    v_vendor_name || ' added ' || v_count || ' service'
      || CASE WHEN v_count = 1 THEN '' ELSE 's' END
      || ' under "' || p_category_name || '": ' || v_preview || '.',
    'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION notify_admin_service_submission(UUID, TEXT, TEXT[]) TO authenticated;
