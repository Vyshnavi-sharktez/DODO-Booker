-- =============================================================================
-- Migration: 20261130000008_consolidated_deletion_notification.sql
-- Purpose:
--   When a vendor requests removal/deletion of services (whether via "All Added"
--   in Available Services, removing a category/subcategory in VendorHierarchyTree,
--   or deleting an individual service):
--   1. Do NOT send N individual per-service notifications from the INSERT trigger
--      when batch removal is requested.
--   2. Provide notify_admin_service_deletion_submission(p_vendor_id, p_category_name, p_service_names)
--      so batch removals send ONE consolidated notification naming the root/category
--      and summarizing the services below it (matching notify_admin_service_submission).
--   3. Update fn_notify_admin_vendor_service_request() so that:
--      - For DODO clone delete_service rows (source_catalog_node_id IS NOT NULL):
--        skip the per-row trigger (handled by notify_admin_service_deletion_submission)
--        OR if inserted individually without the batch RPC, include the root category name.
--      - Actually: suppress the per-row INSERT trigger for delete_service when
--        request_data->>'batch_notified' = 'true' (or when source_catalog_node_id IS NOT NULL
--        and called from batch), AND for any individual delete_service request, include
--        the root category name in the single notification!
-- =============================================================================

-- ── 1. Consolidated batch deletion notification RPC ──────────────────────────
CREATE OR REPLACE FUNCTION public.notify_admin_service_deletion_submission(
  p_vendor_id     UUID,
  p_category_name TEXT,
  p_service_names TEXT[]
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_vendor_name TEXT;
  v_count       INT;
  v_preview     TEXT;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO v_vendor_name
  FROM public.vendors
  WHERE id = p_vendor_id;

  v_count := COALESCE(array_length(p_service_names, 1), 0);
  IF v_count = 0 THEN RETURN; END IF;

  IF v_count <= 3 THEN
    v_preview := array_to_string(p_service_names, ', ');
  ELSE
    v_preview := p_service_names[1] || ', ' || p_service_names[2]
      || ', ' || p_service_names[3] || ' and ' || (v_count - 3) || ' more';
  END IF;

  INSERT INTO public.notifications (
    user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at
  ) VALUES (
    'admin', NULL,
    'Service Deletion Request',
    v_vendor_name || ' requested removal of ' || v_count || ' service'
      || CASE WHEN v_count = 1 THEN '' ELSE 's' END
      || ' under "' || COALESCE(NULLIF(TRIM(p_category_name), ''), 'their catalog')
      || '": ' || v_preview || '.',
    'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.notify_admin_service_deletion_submission(UUID, TEXT, TEXT[]) TO anon, authenticated;

-- ── 2. Update vendor_request_deletion to accept p_suppress_notification ──────
DROP FUNCTION IF EXISTS public.vendor_request_deletion(UUID, UUID);
DROP FUNCTION IF EXISTS public.vendor_request_deletion(UUID, UUID, BOOLEAN);

CREATE OR REPLACE FUNCTION public.vendor_request_deletion(
  p_request_id            UUID,
  p_vendor_id             UUID,
  p_suppress_notification BOOLEAN DEFAULT FALSE
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_parent public.vendor_service_requests%ROWTYPE;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_parent
  FROM   public.vendor_service_requests
  WHERE  id           = p_request_id
    AND  vendor_id    = p_vendor_id
    AND  request_type = 'new_service'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Service request not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_parent.status NOT IN ('completed', 'pending', 'needs_catalog') THEN
    RAISE EXCEPTION 'Service request is not eligible for deletion (status: %)', v_parent.status
      USING ERRCODE = 'P0002';
  END IF;

  -- Idempotent: if a pending delete_service request already exists for this parent, do nothing
  IF EXISTS (
    SELECT 1 FROM public.vendor_service_requests
    WHERE parent_request_id = p_request_id
      AND vendor_id         = p_vendor_id
      AND request_type      = 'delete_service'
      AND status            = 'pending'
  ) THEN
    RETURN;
  END IF;

  INSERT INTO public.vendor_service_requests (
    vendor_id,
    service_name,
    description,
    price,
    active_price,
    image_url,
    request_type,
    status,
    parent_request_id,
    vendor_category_id,
    vendor_node_id,
    source_catalog_node_id,
    is_active,
    request_data
  ) VALUES (
    v_parent.vendor_id,
    v_parent.service_name,
    v_parent.description,
    v_parent.price,
    v_parent.active_price,
    v_parent.image_url,
    'delete_service',
    'pending',
    v_parent.id,
    v_parent.vendor_category_id,
    v_parent.vendor_node_id,
    v_parent.source_catalog_node_id,
    false,
    CASE
      WHEN p_suppress_notification THEN jsonb_build_object('suppress_notification', true)
      ELSE NULL
    END
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.vendor_request_deletion(UUID, UUID, BOOLEAN) TO anon, authenticated;

-- ── 3. Update fn_notify_admin_vendor_service_request ─────────────────────────
CREATE OR REPLACE FUNCTION public.fn_notify_admin_vendor_service_request()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_vendor_name TEXT;
  v_root_name   TEXT;
  v_root_id     UUID;
  v_plan_name   TEXT;
BEGIN
  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO v_vendor_name
  FROM public.vendors
  WHERE id = NEW.vendor_id;

  -- price_change
  IF NEW.request_type = 'price_change' THEN
    INSERT INTO public.notifications (user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at)
    VALUES ('admin', NULL, 'Price Change Request',
      COALESCE(v_vendor_name, 'A vendor')
        || ' requested a price change for "' || NEW.service_name || '".',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW());
    RETURN NEW;
  END IF;

  -- delete_service
  IF NEW.request_type = 'delete_service' THEN
    -- If part of a batch removal that sends a single consolidated notification, skip per-row notification
    IF COALESCE((NEW.request_data->>'suppress_notification')::boolean, false) THEN
      RETURN NEW;
    END IF;

    -- Resolve root category name for single-service deletion requests
    IF NEW.vendor_category_id IS NOT NULL THEN
      SELECT name INTO v_root_name
      FROM public.vendor_categories
      WHERE id = NEW.vendor_category_id;
    ELSIF NEW.vendor_node_id IS NOT NULL THEN
      WITH RECURSIVE vcn_path AS (
        SELECT id, name, parent_id FROM public.vendor_catalog_nodes WHERE id = NEW.vendor_node_id
        UNION ALL
        SELECT vcn.id, vcn.name, vcn.parent_id FROM public.vendor_catalog_nodes vcn
        JOIN vcn_path vp ON vcn.id = vp.parent_id
      )
      SELECT name INTO v_root_name FROM vcn_path WHERE parent_id IS NULL LIMIT 1;
    END IF;

    INSERT INTO public.notifications (user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at)
    VALUES ('admin', NULL, 'Service Deletion Request',
      COALESCE(v_vendor_name, 'A vendor')
        || ' requested deletion of "' || NEW.service_name || '"'
        || CASE WHEN v_root_name IS NOT NULL AND TRIM(v_root_name) <> ''
                THEN ' under "' || TRIM(v_root_name) || '"'
                ELSE '' END || '.',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW());
    RETURN NEW;
  END IF;

  -- vcs_amc_plan_new
  IF NEW.request_type = 'vcs_amc_plan_new' THEN
    v_plan_name := NEW.request_data->>'plan_name';
    INSERT INTO public.notifications (user_type, user_id, title, message,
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
    INSERT INTO public.notifications (user_type, user_id, title, message,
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

  -- vcs_amc_plan_delete
  IF NEW.request_type = 'vcs_amc_plan_delete' THEN
    INSERT INTO public.notifications (user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at)
    VALUES ('admin', NULL, 'AMC Plan Delete Request',
      COALESCE(v_vendor_name, 'A vendor')
        || ' requested deletion of an AMC plan for "' || NEW.service_name || '".',
      'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW());
    RETURN NEW;
  END IF;

  -- DODO clones: single summary notification sent by Dart after batch completes.
  IF NEW.source_catalog_node_id IS NOT NULL THEN RETURN NEW; END IF;

  -- new_service inside a vendor-catalog tree: batch per root per 60 seconds.
  IF NEW.request_type = 'new_service' AND NEW.vendor_node_id IS NOT NULL THEN
    WITH RECURSIVE vcn_path AS (
      SELECT id, name, parent_id FROM public.vendor_catalog_nodes WHERE id = NEW.vendor_node_id
      UNION ALL
      SELECT vcn.id, vcn.name, vcn.parent_id FROM public.vendor_catalog_nodes vcn
      JOIN vcn_path vp ON vcn.id = vp.parent_id
    )
    SELECT id, name INTO v_root_id, v_root_name FROM vcn_path WHERE parent_id IS NULL LIMIT 1;

    IF NOT EXISTS (
      SELECT 1 FROM public.notifications
      WHERE user_type = 'admin' AND user_id IS NULL
        AND notification_type = 'vendor_tree_service_request'
        AND entity_id = v_root_id
        AND created_at > NOW() - INTERVAL '60 seconds'
    ) THEN
      INSERT INTO public.notifications (user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at)
      VALUES ('admin', NULL, 'New Tree Services',
        COALESCE(v_vendor_name, 'A vendor') || ' submitted services under "'
          || COALESCE(v_root_name, 'their catalog') || '".',
        'vendor_tree_service_request', 'vendor_catalog_node', v_root_id, FALSE, NOW());
    END IF;
    RETURN NEW;
  END IF;

  -- Default: non-tree custom service.
  INSERT INTO public.notifications (user_type, user_id, title, message,
    notification_type, entity_type, entity_id, is_read, created_at)
  VALUES ('admin', NULL, 'New Service Request',
    COALESCE(v_vendor_name, 'A vendor')
      || ' requested a new service: "' || NEW.service_name || '".',
    'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW());
  RETURN NEW;
END;
$$;
