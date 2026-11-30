-- Improve vendor service request notifications:
--
--   1. Admin INSERT trigger: specific message for price_change requests;
--      batch tree-service (vendor_node_id IS NOT NULL) submissions into one
--      notification per root-node per vendor per 60-second window.
--
--   2. Vendor UPDATE trigger: batch tree-service approvals (new_service +
--      vendor_node_id IS NOT NULL + status=completed) into one notification
--      per root-node per vendor per 60-second window.

-- ── 1. Admin INSERT notification ─────────────────────────────────────────────

CREATE OR REPLACE FUNCTION fn_notify_admin_vendor_service_request()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_vendor_name TEXT;
  v_root_name   TEXT;
  v_root_id     UUID;
BEGIN
  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO v_vendor_name
  FROM vendors WHERE id = NEW.vendor_id;

  -- price_change: targeted message, skip per-service spam.
  IF NEW.request_type = 'price_change' THEN
    INSERT INTO notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'admin', NULL,
      'Price Change Request',
      COALESCE(v_vendor_name, 'A vendor')
        || ' requested a price change for "' || NEW.service_name || '".',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
    );
    RETURN NEW;
  END IF;

  -- new_service inside a vendor-catalog tree: batch per root per minute.
  IF NEW.request_type = 'new_service' AND NEW.vendor_node_id IS NOT NULL THEN
    WITH RECURSIVE vcn_path AS (
      SELECT id, name, parent_id
      FROM vendor_catalog_nodes WHERE id = NEW.vendor_node_id
      UNION ALL
      SELECT vcn.id, vcn.name, vcn.parent_id
      FROM vendor_catalog_nodes vcn
      JOIN vcn_path vp ON vcn.id = vp.parent_id
    )
    SELECT id, name INTO v_root_id, v_root_name
    FROM vcn_path WHERE parent_id IS NULL LIMIT 1;

    -- Only send one admin notification per vendor+root per 60 seconds.
    IF NOT EXISTS (
      SELECT 1 FROM notifications
      WHERE user_type = 'admin'
        AND user_id IS NULL
        AND notification_type = 'vendor_tree_service_request'
        AND entity_id = v_root_id
        AND created_at > NOW() - INTERVAL '60 seconds'
    ) THEN
      INSERT INTO notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'admin', NULL,
        'New Tree Services',
        COALESCE(v_vendor_name, 'A vendor')
          || ' submitted services under "'
          || COALESCE(v_root_name, 'their catalog') || '".',
        'vendor_tree_service_request', 'vendor_catalog_node', v_root_id, FALSE, NOW()
      );
    END IF;
    RETURN NEW;
  END IF;

  -- Default: standard new_service (non-tree).
  INSERT INTO notifications (
    user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at
  ) VALUES (
    'admin', NULL,
    'New Service Request',
    COALESCE(v_vendor_name, 'A vendor')
      || ' requested a new service: "' || NEW.service_name || '".',
    'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
  );
  RETURN NEW;
END;
$$;

-- ── 2. Vendor UPDATE notification: batch tree-service approvals ───────────────
-- Replace the trigger function created in 20261125000002 with the same logic
-- but adds root-batching for vendor_node_id IS NOT NULL new_service rows.

CREATE OR REPLACE FUNCTION fn_notify_vendor_service_request_status()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_path     TEXT;
  v_root_id  UUID;
  v_cur_id   UUID;
  v_par_id   UUID;
  v_tmp_name TEXT;
BEGIN
  IF OLD.status = NEW.status THEN RETURN NEW; END IF;

  -- DODO clones: batch notification sent by approve/reject_dodo_clone_category.
  IF NEW.source_catalog_node_id IS NOT NULL THEN RETURN NEW; END IF;

  -- Resolve tree-path label (root name) for custom services.
  IF NEW.vendor_node_id IS NOT NULL THEN
    v_cur_id := NEW.vendor_node_id;
    FOR _ IN 1..20 LOOP
      SELECT name, parent_id INTO v_tmp_name, v_par_id
      FROM vendor_catalog_nodes WHERE id = v_cur_id;
      IF v_par_id IS NULL THEN
        v_path   := v_tmp_name;
        v_root_id := v_cur_id;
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
        'Your price change request for "' || NEW.service_name
          || '" has been approved. The new price is now active.',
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
        'Your request to delete "' || NEW.service_name
          || '" has been approved. The service has been removed.',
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
    -- new_service
    IF NEW.vendor_node_id IS NOT NULL THEN
      -- Tree service: batch by root node within 60 seconds to avoid N notifications
      -- when admin approves a tree one-by-one.
      IF NEW.status = 'needs_catalog' THEN
        IF NOT EXISTS (
          SELECT 1 FROM notifications
          WHERE user_type = 'vendor' AND user_id = NEW.vendor_id
            AND notification_type = 'vendor_tree_needs_catalog'
            AND entity_id = v_root_id
            AND created_at > NOW() - INTERVAL '60 seconds'
        ) THEN
          INSERT INTO notifications (
            user_type, user_id, title, message,
            notification_type, entity_type, entity_id, is_read, created_at
          ) VALUES (
            'vendor', NEW.vendor_id, 'Service Request Accepted',
            'Your services under "' || COALESCE(v_path, 'your catalog')
              || '" have been accepted and will appear once catalog setup is complete.',
            'vendor_tree_needs_catalog', 'vendor_catalog_node', v_root_id, FALSE, NOW()
          );
        END IF;
      ELSIF NEW.status = 'completed' THEN
        IF NOT EXISTS (
          SELECT 1 FROM notifications
          WHERE user_type = 'vendor' AND user_id = NEW.vendor_id
            AND notification_type = 'vendor_tree_service_approved'
            AND entity_id = v_root_id
            AND created_at > NOW() - INTERVAL '60 seconds'
        ) THEN
          INSERT INTO notifications (
            user_type, user_id, title, message,
            notification_type, entity_type, entity_id, is_read, created_at
          ) VALUES (
            'vendor', NEW.vendor_id, 'Services Now Active',
            'Services under "' || COALESCE(v_path, 'your catalog')
              || '" are now active in My Services → Custom Services.',
            'vendor_tree_service_approved', 'vendor_catalog_node', v_root_id, FALSE, NOW()
          );
        END IF;
      ELSIF NEW.status = 'rejected' THEN
        INSERT INTO notifications (
          user_type, user_id, title, message,
          notification_type, entity_type, entity_id, is_read, created_at
        ) VALUES (
          'vendor', NEW.vendor_id, 'Service Not Approved',
          '"' || NEW.service_name || '" under "' || COALESCE(v_path, 'your catalog')
            || '" was not approved.'
            || CASE WHEN NEW.rejection_reason IS NOT NULL AND TRIM(NEW.rejection_reason) <> ''
                    THEN ' Reason: ' || TRIM(NEW.rejection_reason) ELSE '' END,
          'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
        );
      END IF;
    ELSE
      -- Non-tree new_service (old flow or DODO clone managed separately).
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
  END IF;

  RETURN NEW;
END;
$$;
