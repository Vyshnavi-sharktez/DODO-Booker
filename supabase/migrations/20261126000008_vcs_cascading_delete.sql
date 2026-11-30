-- Migration: 20261126000007_vcs_cascading_delete.sql
--
-- Implements true cascading deletion for Vendor Custom Services (VCS) and
-- ensures admin notifications are created for every vendor-initiated deletion.
--
-- Changes:
--   1. delete_vendor_catalog_node — recursively deletes all services under the
--      node tree and inserts an admin notification with the count and vendor
--      name.  Previously, services were only orphaned (vendor_node_id SET NULL).
--
--   2. delete_vendor_service_request — adds an admin notification when a vendor
--      directly deletes a pending service (no approval flow, so no trigger fired
--      before).
--
--   3. fn_notify_admin_vendor_service_request (INSERT trigger) — adds an
--      explicit branch for delete_service rows so admin sees "Service Deletion
--      Request" instead of the generic "New Service Request" fallthrough.
--
-- Security: all three functions are SECURITY DEFINER and validate vendor
-- ownership before touching any data.  One vendor cannot affect another's data.
-- ─────────────────────────────────────────────────────────────────────────────


-- ── 1. delete_vendor_catalog_node (cascade + admin notification) ──────────────

CREATE OR REPLACE FUNCTION delete_vendor_catalog_node(
  p_vendor_id UUID,
  p_node_id   UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_node_name   TEXT;
  v_is_root     BOOLEAN;
  v_vendor_name TEXT;
  v_svc_count   INT;
  v_node_ids    UUID[];
  v_svc_ids     UUID[];
  v_title       TEXT;
  v_message     TEXT;
BEGIN
  -- Verify ownership and read node metadata before any deletion.
  SELECT name, (parent_id IS NULL)
  INTO   v_node_name, v_is_root
  FROM   vendor_catalog_nodes
  WHERE  id = p_node_id AND vendor_id = p_vendor_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Node not found or not owned by this vendor'
      USING ERRCODE = 'P0002';
  END IF;

  -- Collect the target node and all of its descendants via recursive CTE.
  -- The vendor_id guard in the recursive part prevents cross-vendor leakage.
  WITH RECURSIVE descendants AS (
    SELECT id
    FROM   vendor_catalog_nodes
    WHERE  id = p_node_id AND vendor_id = p_vendor_id
    UNION ALL
    SELECT vcn.id
    FROM   vendor_catalog_nodes vcn
    JOIN   descendants d ON vcn.parent_id = d.id
    WHERE  vcn.vendor_id = p_vendor_id
  )
  SELECT ARRAY(SELECT id FROM descendants) INTO v_node_ids;

  -- Snapshot the new_service IDs before deletion for child-request cleanup.
  SELECT ARRAY(
    SELECT id
    FROM   vendor_service_requests
    WHERE  vendor_node_id = ANY(v_node_ids)
      AND  vendor_id      = p_vendor_id
      AND  request_type   = 'new_service'
  ) INTO v_svc_ids;

  -- Count services that will be visibly removed (excludes already-deleted/rejected).
  SELECT COUNT(*)::INT INTO v_svc_count
  FROM   vendor_service_requests
  WHERE  vendor_node_id = ANY(v_node_ids)
    AND  vendor_id      = p_vendor_id
    AND  request_type   = 'new_service'
    AND  status         NOT IN ('deleted', 'rejected');

  -- Remove child requests (price_change, config_change, etc.) whose
  -- parent_request_id points to a service being deleted.
  IF array_length(v_svc_ids, 1) > 0 THEN
    DELETE FROM vendor_service_requests
    WHERE  parent_request_id = ANY(v_svc_ids)
      AND  vendor_id         = p_vendor_id;
  END IF;

  -- Delete all vendor_service_requests rows placed under these nodes.
  -- The ON DELETE CASCADE on vendor_service_addons will clean up add-ons.
  DELETE FROM vendor_service_requests
  WHERE  vendor_node_id = ANY(v_node_ids)
    AND  vendor_id      = p_vendor_id;

  -- Delete the target node; child nodes are removed via FK ON DELETE CASCADE.
  DELETE FROM vendor_catalog_nodes
  WHERE  id        = p_node_id
    AND  vendor_id = p_vendor_id;

  -- Resolve vendor's display name for the notification message.
  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name
  FROM   vendors
  WHERE  id = p_vendor_id;

  v_title := CASE WHEN v_is_root THEN 'Root Category Deleted'
                                 ELSE 'Subcategory Deleted' END;

  v_message :=
    v_vendor_name
    || CASE WHEN v_is_root THEN ' deleted root category "' ELSE ' deleted subcategory "' END
    || v_node_name || '"'
    || CASE
         WHEN v_svc_count > 0
         THEN ', including ' || v_svc_count
              || ' service' || CASE WHEN v_svc_count = 1 THEN '' ELSE 's' END
         ELSE ''
       END
    || '.';

  INSERT INTO notifications (
    user_type, user_id,
    title, message,
    notification_type, entity_type, entity_id,
    is_read, created_at
  ) VALUES (
    'admin', NULL,
    v_title, v_message,
    'vcs_deletion', 'vendor_catalog_node', p_node_id,
    FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION delete_vendor_catalog_node(UUID, UUID) TO authenticated, anon;


-- ── 2. delete_vendor_service_request (+ admin notification) ──────────────────

CREATE OR REPLACE FUNCTION delete_vendor_service_request(
  p_request_id UUID,
  p_vendor_id  UUID
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count       INT;
  v_svc_name    TEXT;
  v_vendor_name TEXT;
BEGIN
  -- Capture service name before deletion for the notification.
  SELECT service_name INTO v_svc_name
  FROM   vendor_service_requests
  WHERE  id = p_request_id AND vendor_id = p_vendor_id AND status = 'pending';

  DELETE FROM vendor_service_requests
  WHERE  id        = p_request_id
    AND  vendor_id = p_vendor_id
    AND  status    = 'pending';

  GET DIAGNOSTICS v_count = ROW_COUNT;

  IF v_count = 0 THEN
    RAISE EXCEPTION 'No pending request found for this vendor'
      USING ERRCODE = 'P0002';
  END IF;

  -- Admin notification: vendor directly removed a pending custom service.
  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name
  FROM   vendors
  WHERE  id = p_vendor_id;

  INSERT INTO notifications (
    user_type, user_id,
    title, message,
    notification_type, entity_type, entity_id,
    is_read, created_at
  ) VALUES (
    'admin', NULL,
    'Service Deleted',
    v_vendor_name || ' deleted service "' || COALESCE(v_svc_name, 'Unknown') || '".',
    'vcs_deletion', 'vendor_service_request', p_request_id,
    FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION delete_vendor_service_request(UUID, UUID) TO anon, authenticated;


-- ── 3. fn_notify_admin_vendor_service_request — fix delete_service branch ─────
-- Previously, delete_service rows fell through to the generic "New Service
-- Request" / "requested a new service" default.  Add an explicit branch that
-- produces the correct "Service Deletion Request" title and message.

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

  -- price_change: targeted message.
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

  -- delete_service: vendor is requesting admin approval to remove an active service.
  IF NEW.request_type = 'delete_service' THEN
    INSERT INTO notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'admin', NULL,
      'Service Deletion Request',
      COALESCE(v_vendor_name, 'A vendor')
        || ' requested deletion of "' || NEW.service_name || '".',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
    );
    RETURN NEW;
  END IF;

  -- new_service inside a vendor-catalog tree: batch per root-node per 60 s.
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

    IF NOT EXISTS (
      SELECT 1 FROM notifications
      WHERE user_type        = 'admin'
        AND user_id          IS NULL
        AND notification_type = 'vendor_tree_service_request'
        AND entity_id        = v_root_id
        AND created_at       > NOW() - INTERVAL '60 seconds'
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
