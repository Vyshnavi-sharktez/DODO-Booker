-- =============================================================================
-- Migration: 20261210000001_batch_vendor_new_service_notifications.sql
-- Purpose:
--   Stop sending one push notification per service when admin approves/rejects
--   custom-tree (vendor_node_id) or standalone-category (vendor_category_id)
--   new_service requests.
--
--   New behaviour for `completed` and `rejected`:
--   • Walk up to the root node / category name.
--   • Check for an existing unread vendor notification for the same root within
--     the last 60 seconds.
--   • UPDATE it (refresh timestamp so the 60 s window resets) if one exists;
--     otherwise INSERT a new one.
--   • Result: N approvals under "Electrician" in quick succession → vendor
--     receives exactly ONE push: "Services under 'Electrician' are now active."
--
--   `needs_catalog` stays per-service (informational status, vendor needs to know
--   which specific service was partially accepted).
--
--   DODO clones, price_change, delete_service are unchanged.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.fn_notify_vendor_service_request_status()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_path         TEXT;
  v_root_id      UUID;
  v_cur_id       UUID;
  v_par_id       UUID;
  v_tmp_name     TEXT;
  v_notif_type   TEXT;
  v_title        TEXT;
  v_message      TEXT;
  v_rows_updated INT;
BEGIN
  IF OLD.status = NEW.status THEN RETURN NEW; END IF;

  -- DODO clones: batch notification is sent by approve/reject_dodo_clone_category.
  IF NEW.source_catalog_node_id IS NOT NULL THEN RETURN NEW; END IF;

  -- ── price_change ─────────────────────────────────────────────────────────────
  IF NEW.request_type = 'price_change' THEN
    IF NEW.status = 'completed' THEN
      INSERT INTO public.notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Price Change Approved',
        'Your price change request for "' || NEW.service_name || '" has been approved. The new price is now active.',
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    ELSIF NEW.status = 'rejected' THEN
      INSERT INTO public.notifications (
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
    RETURN NEW;
  END IF;

  -- ── delete_service ────────────────────────────────────────────────────────────
  IF NEW.request_type = 'delete_service' THEN
    IF NEW.status = 'completed' THEN
      INSERT INTO public.notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Service Deletion Approved',
        'Your request to delete "' || NEW.service_name || '" has been approved. The service has been removed.',
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    ELSIF NEW.status = 'rejected' THEN
      INSERT INTO public.notifications (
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
    RETURN NEW;
  END IF;

  -- ── new_service ───────────────────────────────────────────────────────────────

  -- `needs_catalog` stays per-service: vendor needs to know the specific service
  -- that was partially accepted and is awaiting catalog setup.
  IF NEW.status = 'needs_catalog' THEN
    -- Resolve a category / tree path label.
    IF NEW.vendor_node_id IS NOT NULL THEN
      v_cur_id := NEW.vendor_node_id;
      FOR _ IN 1..20 LOOP
        SELECT name, parent_id INTO v_tmp_name, v_par_id
        FROM public.vendor_catalog_nodes WHERE id = v_cur_id;
        IF v_par_id IS NULL THEN v_path := v_tmp_name; EXIT; END IF;
        v_cur_id := v_par_id;
      END LOOP;
    ELSIF NEW.vendor_category_id IS NOT NULL THEN
      SELECT name INTO v_path FROM public.vendor_categories WHERE id = NEW.vendor_category_id;
    END IF;

    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'vendor', NEW.vendor_id, 'Service Request Accepted',
      'Your request for "' || NEW.service_name || '"'
        || CASE WHEN v_path IS NOT NULL THEN ' under ' || v_path ELSE '' END
        || ' has been accepted. It will appear in My Services once catalog setup is complete.',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
    );
    RETURN NEW;
  END IF;

  -- `completed` and `rejected`: batch per root within 60-second window.
  IF NEW.status IN ('completed', 'rejected') THEN

    -- Resolve root node id and name.
    IF NEW.vendor_node_id IS NOT NULL THEN
      v_cur_id := NEW.vendor_node_id;
      FOR _ IN 1..20 LOOP
        SELECT id, name, parent_id INTO v_root_id, v_tmp_name, v_par_id
        FROM public.vendor_catalog_nodes WHERE id = v_cur_id;
        IF v_par_id IS NULL THEN v_path := v_tmp_name; EXIT; END IF;
        v_cur_id := v_par_id;
      END LOOP;
    ELSIF NEW.vendor_category_id IS NOT NULL THEN
      v_root_id := NEW.vendor_category_id;
      SELECT name INTO v_path FROM public.vendor_categories WHERE id = v_root_id;
    END IF;

    -- Without a root we fall through to the per-service default below.
    IF v_root_id IS NOT NULL THEN
      IF NEW.status = 'completed' THEN
        v_title      := 'Services Active';
        v_message    := 'Your services under "' || COALESCE(v_path, 'your catalog')
                        || '" are now active in My Services → Custom Services.';
        v_notif_type := 'vendor_service_active_' || v_root_id::TEXT;
      ELSE -- rejected
        v_title      := 'Service Not Approved';
        v_message    := 'Your service request under "' || COALESCE(v_path, 'your catalog')
                        || '" was not approved.'
                        || CASE WHEN NEW.rejection_reason IS NOT NULL AND TRIM(NEW.rejection_reason) <> ''
                                THEN ' Reason: ' || TRIM(NEW.rejection_reason) ELSE '' END;
        v_notif_type := 'vendor_service_rejected_' || v_root_id::TEXT;
      END IF;

      -- Refresh an existing unread notification for this root if still within window.
      UPDATE public.notifications
         SET message    = v_message,
             created_at = NOW()
       WHERE user_type         = 'vendor'
         AND user_id           = NEW.vendor_id
         AND notification_type = v_notif_type
         AND is_read           = FALSE
         AND created_at        > NOW() - INTERVAL '60 seconds';

      GET DIAGNOSTICS v_rows_updated = ROW_COUNT;

      IF v_rows_updated = 0 THEN
        INSERT INTO public.notifications (
          user_type, user_id, title, message,
          notification_type, entity_type, entity_id, is_read, created_at
        ) VALUES (
          'vendor', NEW.vendor_id, v_title, v_message,
          v_notif_type, 'vendor_service_request', NEW.id, FALSE, NOW()
        );
      END IF;

      RETURN NEW;
    END IF;
  END IF;

  -- ── Default: standalone custom service with no root (edge case) ───────────────
  IF NEW.status = 'completed' THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'vendor', NEW.vendor_id, 'Service Now Active',
      '"' || NEW.service_name || '" is now active in My Services → Custom Services.',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
    );
  ELSIF NEW.status = 'rejected' THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'vendor', NEW.vendor_id, 'Service Request Not Approved',
      'Your request for "' || NEW.service_name || '" was not approved.'
        || CASE WHEN NEW.rejection_reason IS NOT NULL AND TRIM(NEW.rejection_reason) <> ''
                THEN ' Reason: ' || TRIM(NEW.rejection_reason) ELSE '' END,
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
    );
  END IF;

  RETURN NEW;
END;
$$;
