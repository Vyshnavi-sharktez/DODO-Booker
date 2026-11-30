-- Batch notifications for vendor service requests.
--
-- Problems fixed:
--   1. approve/reject_dodo_clone_category update N rows → trigger fires N times
--      → vendor gets N identical notifications.  Fix: suppress the per-row
--      trigger for DODO clones and send one summary notification in the RPC.
--   2. Custom-service notifications don't mention the category / tree path.
--      Fix: resolve the root node name from vendor_node_id or vendor_category_id.

-- ── 1. Per-row trigger: skip DODO clones, add tree path to custom services ────

CREATE OR REPLACE FUNCTION fn_notify_vendor_service_request_status()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_path     TEXT;
  v_cur_id   UUID;
  v_par_id   UUID;
  v_tmp_name TEXT;
BEGIN
  IF OLD.status = NEW.status THEN RETURN NEW; END IF;

  -- DODO clones: batch notification is sent by approve/reject_dodo_clone_category.
  IF NEW.source_catalog_node_id IS NOT NULL THEN RETURN NEW; END IF;

  -- Resolve a category / tree path label for custom services.
  IF NEW.vendor_node_id IS NOT NULL THEN
    -- Walk up vendor_catalog_nodes to find the root name.
    v_cur_id := NEW.vendor_node_id;
    FOR _ IN 1..20 LOOP
      SELECT name, parent_id INTO v_tmp_name, v_par_id
      FROM vendor_catalog_nodes WHERE id = v_cur_id;
      IF v_par_id IS NULL THEN
        v_path := v_tmp_name;
        EXIT;
      END IF;
      v_cur_id := v_par_id;
    END LOOP;
  ELSIF NEW.vendor_category_id IS NOT NULL THEN
    SELECT name INTO v_path FROM vendor_categories WHERE id = NEW.vendor_category_id;
  END IF;

  IF NEW.request_type = 'price_change' THEN
    IF NEW.status = 'completed' THEN
      INSERT INTO notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Price Change Approved',
        'Your price change request for "' || NEW.service_name || '" has been approved. The new price is now active.',
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    ELSIF NEW.status = 'rejected' THEN
      INSERT INTO notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Price Change Not Approved',
        'Your price change request for "' || NEW.service_name || '" was not approved.'
          || CASE WHEN NEW.rejection_reason IS NOT NULL AND TRIM(NEW.rejection_reason) <> ''
                  THEN ' Reason: ' || TRIM(NEW.rejection_reason) ELSE '' END,
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    END IF;

  ELSIF NEW.request_type = 'delete_service' THEN
    IF NEW.status = 'completed' THEN
      INSERT INTO notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Service Deletion Approved',
        'Your request to delete "' || NEW.service_name || '" has been approved. The service has been removed.',
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    ELSIF NEW.status = 'rejected' THEN
      INSERT INTO notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Deletion Request Not Approved',
        'Your request to delete "' || NEW.service_name || '" was not approved.'
          || CASE WHEN NEW.rejection_reason IS NOT NULL AND TRIM(NEW.rejection_reason) <> ''
                  THEN ' Reason: ' || TRIM(NEW.rejection_reason) ELSE '' END,
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    END IF;

  ELSE
    -- new_service (custom, non-clone)
    IF NEW.status = 'needs_catalog' THEN
      INSERT INTO notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Service Request Accepted',
        'Your request for "' || NEW.service_name || '"'
          || CASE WHEN v_path IS NOT NULL THEN ' under ' || v_path ELSE '' END
          || ' has been accepted. It will appear in My Services once catalog setup is complete.',
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    ELSIF NEW.status = 'completed' THEN
      INSERT INTO notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Service Now Active',
        '"' || NEW.service_name || '"'
          || CASE WHEN v_path IS NOT NULL THEN ' under ' || v_path ELSE '' END
          || ' is now active in My Services → Custom Services.',
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    ELSIF NEW.status = 'rejected' THEN
      INSERT INTO notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Service Request Not Approved',
        'Your request for "' || NEW.service_name || '"'
          || CASE WHEN v_path IS NOT NULL THEN ' under ' || v_path ELSE '' END
          || ' was not approved.'
          || CASE WHEN NEW.rejection_reason IS NOT NULL AND TRIM(NEW.rejection_reason) <> ''
                  THEN ' Reason: ' || TRIM(NEW.rejection_reason) ELSE '' END,
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ── 2. approve_dodo_clone_category: one batch notification ───────────────────

CREATE OR REPLACE FUNCTION approve_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID
)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_cat_name TEXT;
  v_count    INT;
BEGIN
  PERFORM fn_assert_active_admin();

  UPDATE vendor_service_requests
  SET    status     = 'completed',
         is_active  = true,
         updated_at = NOW()
  WHERE  vendor_id              = p_vendor_id
    AND  (vendor_category_id    = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 = 'pending';

  GET DIAGNOSTICS v_count = ROW_COUNT;

  SELECT name INTO v_cat_name FROM vendor_categories WHERE id = p_vendor_category_id;

  IF v_count > 0 THEN
    INSERT INTO notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'vendor', p_vendor_id,
      'Services Approved',
      v_count || ' service' || CASE WHEN v_count = 1 THEN '' ELSE 's' END
        || ' under "' || COALESCE(v_cat_name, 'your catalog')
        || '" are now active in My Services → Custom Services.',
      'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
    );
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION approve_dodo_clone_category(UUID, UUID) TO authenticated;

-- ── 3. reject_dodo_clone_category: one batch notification ────────────────────

CREATE OR REPLACE FUNCTION reject_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID,
  p_reason             TEXT DEFAULT ''
)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_cat_name TEXT;
  v_count    INT;
BEGIN
  PERFORM fn_assert_active_admin();

  UPDATE vendor_service_requests
  SET    status           = 'rejected',
         rejection_reason = NULLIF(TRIM(p_reason), ''),
         updated_at       = NOW()
  WHERE  vendor_id              = p_vendor_id
    AND  (vendor_category_id    = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 = 'pending';

  GET DIAGNOSTICS v_count = ROW_COUNT;

  SELECT name INTO v_cat_name FROM vendor_categories WHERE id = p_vendor_category_id;

  IF v_count > 0 THEN
    INSERT INTO notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'vendor', p_vendor_id,
      'Services Not Approved',
      v_count || ' service' || CASE WHEN v_count = 1 THEN '' ELSE 's' END
        || ' under "' || COALESCE(v_cat_name, 'your catalog') || '" were not approved.'
        || CASE WHEN NULLIF(TRIM(p_reason), '') IS NOT NULL
                THEN ' Reason: ' || TRIM(p_reason) ELSE '' END,
      'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
    );
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION reject_dodo_clone_category(UUID, UUID, TEXT) TO authenticated;
