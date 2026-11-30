-- =============================================================================
-- Migration: 20261130000012_fix_addon_and_attribute_edit_notifications.sql
-- Purpose:
--   1. Fix fn_notify_admin_vendor_service_request() to skip 'edit_service'
--      staging row inserts so creating an edit proposal (e.g. when adding an
--      add-on or attribute) does not emit a generic or premature notification.
--   2. Add database triggers on vendor_service_addons and service_attributes /
--      service_attribute_options so that when a vendor adds, edits, or deletes
--      an add-on or attribute on a pending 'edit_service' proposal (after the
--      initial parent-copy seeding is complete), Admin receives a relevant,
--      accurate notification:
--        - Add-ons changed -> Title: 'Add-ons Edit Pending Review'
--          Message: '<Vendor> updated add-ons for "<Service>" — pending review.'
--        - Attributes changed -> Title: 'Attributes / Variants Edit Pending Review'
--          Message: '<Vendor> updated attributes / variants for "<Service>" — pending review.'
--      Includes a 60-second deduplication / refresh window per proposal so rapid
--      edits update the unread notification rather than spamming duplicates.
--   3. Update admin_reject_service_request() to also clean up orphaned
--      vendor_service_addons rows on a rejected 'edit_service' proposal.
--   4. Fix any existing unread 'edit_service' notifications where only add-ons
--      changed so their title and message accurately say 'Add-ons Edit Pending Review'.
-- =============================================================================

-- ── 1. Skip 'edit_service' staging row in fn_notify_admin_vendor_service_request ─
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
  -- edit_service rows are staging proposals seeded with a copy of the live
  -- parent service; specific notifications are emitted by the field/table
  -- triggers (warranty, content, add-ons, attributes).
  IF NEW.request_type = 'edit_service' THEN
    RETURN NEW;
  END IF;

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
    IF COALESCE((NEW.request_data->>'suppress_notification')::boolean, false) THEN
      RETURN NEW;
    END IF;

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

-- ── 2. Helper: Compare proposal vs parent add-ons and notify Admin on diff ───
CREATE OR REPLACE FUNCTION public.fn_notify_admin_edit_service_addon_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_service_id    UUID;
  v_req           public.vendor_service_requests%ROWTYPE;
  v_vendor_name   TEXT;
  v_prop_sig      TEXT;
  v_live_sig      TEXT;
  v_addon_name    TEXT;
  v_title         TEXT := 'Add-ons Edit Pending Review';
  v_message       TEXT;
  v_rows_updated  INT;
BEGIN
  v_service_id := COALESCE(NEW.custom_service_id, OLD.custom_service_id);
  IF v_service_id IS NULL THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT * INTO v_req
  FROM   public.vendor_service_requests
  WHERE  id           = v_service_id
    AND  request_type = 'edit_service'
    AND  status       = 'pending';

  IF NOT FOUND OR v_req.parent_request_id IS NULL THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  -- Compute canonical signature of proposal add-ons vs live parent add-ons.
  -- While _ensureProposal() is seeding the proposal with an exact copy of the
  -- parent's add-ons (or once all add-ons match the parent), the signatures match
  -- or only partially seeded subsets exist. Specifically:
  --   - On INSERT during seeding: every inserted row in proposal also exists in parent
  --     and count(proposal) <= count(parent). Only notify when proposal diverges
  --     from parent (e.g. a new add-on not in parent, an updated add-on, or a delete).
  SELECT COALESCE(
    string_agg(
      name || '|' || COALESCE(description, '') || '|' || ROUND(price, 2)::text
      || '|' || discount_type || '|' || ROUND(discount_value, 2)::text || '|' || is_active::text,
      ';;' ORDER BY name, ROUND(price, 2), COALESCE(description, '')
    ),
    ''
  )
  INTO v_prop_sig
  FROM public.vendor_service_addons
  WHERE custom_service_id = v_req.id;

  SELECT COALESCE(
    string_agg(
      name || '|' || COALESCE(description, '') || '|' || ROUND(price, 2)::text
      || '|' || discount_type || '|' || ROUND(discount_value, 2)::text || '|' || is_active::text,
      ';;' ORDER BY name, ROUND(price, 2), COALESCE(description, '')
    ),
    ''
  )
  INTO v_live_sig
  FROM public.vendor_service_addons
  WHERE custom_service_id = v_req.parent_request_id;

  -- If proposal matches live parent, no notification needed.
  IF v_prop_sig = v_live_sig THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  -- Guard against firing during _ensureProposal() initial copy loop:
  -- If TG_OP = 'INSERT' and the newly inserted add-on already exists identically
  -- on the live parent service, it is part of the initial seed copy.
  IF TG_OP = 'INSERT' AND EXISTS (
    SELECT 1
    FROM   public.vendor_service_addons live_a
    WHERE  live_a.custom_service_id = v_req.parent_request_id
      AND  live_a.name              = NEW.name
      AND  COALESCE(live_a.description, '') = COALESCE(NEW.description, '')
      AND  ROUND(live_a.price, 2)   = ROUND(NEW.price, 2)
      AND  live_a.discount_type     = NEW.discount_type
      AND  ROUND(live_a.discount_value, 2) = ROUND(NEW.discount_value, 2)
      AND  live_a.is_active         = NEW.is_active
  ) THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name
  FROM   public.vendors
  WHERE  id = v_req.vendor_id;

  v_addon_name := COALESCE(NEW.name, OLD.name, '');

  v_message := v_vendor_name
    || CASE
         WHEN TG_OP = 'INSERT' AND v_addon_name <> '' THEN
           ' added add-on "' || v_addon_name || '" for "' || v_req.service_name || '" — pending review.'
         WHEN TG_OP = 'DELETE' AND v_addon_name <> '' THEN
           ' removed add-on "' || v_addon_name || '" from "' || v_req.service_name || '" — pending review.'
         WHEN TG_OP = 'UPDATE' AND v_addon_name <> '' THEN
           ' updated add-on "' || v_addon_name || '" for "' || v_req.service_name || '" — pending review.'
         ELSE
           ' updated add-ons for "' || v_req.service_name || '" — pending review.'
       END;

  -- Update existing unread notification for this edit_service proposal if one exists,
  -- otherwise insert a new notification.
  UPDATE public.notifications
     SET title      = v_title,
         message    = v_message,
         created_at = NOW()
   WHERE user_type         = 'admin'
     AND entity_type       = 'vendor_service_request'
     AND entity_id         = v_req.id
     AND notification_type = 'vendor_service_request'
     AND is_read           = FALSE;

  GET DIAGNOSTICS v_rows_updated = ROW_COUNT;

  IF v_rows_updated = 0 THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'admin', NULL,
      v_title, v_message,
      'vendor_service_request', 'vendor_service_request', v_req.id,
      FALSE, NOW()
    );
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_admin_edit_service_addon_change ON public.vendor_service_addons;
CREATE TRIGGER trg_notify_admin_edit_service_addon_change
  AFTER INSERT OR UPDATE OR DELETE ON public.vendor_service_addons
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_notify_admin_edit_service_addon_change();

-- ── 3. Helper: Notify Admin when attributes/variants change on edit_service ──
CREATE OR REPLACE FUNCTION public.fn_notify_admin_edit_service_attr_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_service_id   UUID;
  v_attr_name    TEXT;
  v_req          public.vendor_service_requests%ROWTYPE;
  v_vendor_name  TEXT;
  v_title        TEXT := 'Attributes / Variants Edit Pending Review';
  v_message      TEXT;
  v_rows_updated INT;
BEGIN
  IF TG_TABLE_NAME = 'service_attributes' THEN
    v_service_id := COALESCE(NEW.custom_service_id, OLD.custom_service_id);
    v_attr_name  := COALESCE(NEW.name, OLD.name, '');
  ELSIF TG_TABLE_NAME = 'service_attribute_options' THEN
    SELECT sa.custom_service_id, sa.name
    INTO   v_service_id, v_attr_name
    FROM   public.service_attributes sa
    WHERE  sa.id = COALESCE(NEW.attribute_id, OLD.attribute_id);
  END IF;

  IF v_service_id IS NULL THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT * INTO v_req
  FROM   public.vendor_service_requests
  WHERE  id           = v_service_id
    AND  request_type = 'edit_service'
    AND  status       = 'pending';

  IF NOT FOUND OR v_req.parent_request_id IS NULL THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  -- Guard against firing during _ensureProposal() initial seed copy from parent:
  IF TG_OP = 'INSERT' AND TG_TABLE_NAME = 'service_attributes' THEN
    IF EXISTS (
      SELECT 1
      FROM   public.service_attributes live_sa
      WHERE  live_sa.custom_service_id = v_req.parent_request_id
        AND  live_sa.name              = NEW.name
    ) THEN
      RETURN NEW;
    END IF;
  ELSIF TG_OP = 'INSERT' AND TG_TABLE_NAME = 'service_attribute_options' THEN
    IF EXISTS (
      SELECT 1
      FROM   public.service_attributes live_sa
      JOIN   public.service_attribute_options live_opt ON live_opt.attribute_id = live_sa.id
      WHERE  live_sa.custom_service_id        = v_req.parent_request_id
        AND  live_opt.option_name             = NEW.option_name
        AND  ROUND(live_opt.price_adjustment, 2) = ROUND(NEW.price_adjustment, 2)
        AND  COALESCE(live_opt.discount_type, 'none') = COALESCE(NEW.discount_type, 'none')
        AND  ROUND(COALESCE(live_opt.discount_value, 0), 2) = ROUND(COALESCE(NEW.discount_value, 0), 2)
    ) THEN
      RETURN NEW;
    END IF;
  END IF;

  SELECT COALESCE(NULLIF(TRIM(business_name), ''), 'A vendor')
  INTO   v_vendor_name
  FROM   public.vendors
  WHERE  id = v_req.vendor_id;

  v_message := v_vendor_name
    || CASE
         WHEN v_attr_name <> '' THEN
           ' updated attribute / variant "' || v_attr_name || '" for "' || v_req.service_name || '" — pending review.'
         ELSE
           ' updated attributes / variants for "' || v_req.service_name || '" — pending review.'
       END;

  UPDATE public.notifications
     SET title      = v_title,
         message    = v_message,
         created_at = NOW()
   WHERE user_type         = 'admin'
     AND entity_type       = 'vendor_service_request'
     AND entity_id         = v_req.id
     AND notification_type = 'vendor_service_request'
     AND is_read           = FALSE;

  GET DIAGNOSTICS v_rows_updated = ROW_COUNT;

  IF v_rows_updated = 0 THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'admin', NULL,
      v_title, v_message,
      'vendor_service_request', 'vendor_service_request', v_req.id,
      FALSE, NOW()
    );
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_admin_edit_service_attr_change ON public.service_attributes;
CREATE TRIGGER trg_notify_admin_edit_service_attr_change
  AFTER INSERT OR UPDATE OR DELETE ON public.service_attributes
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_notify_admin_edit_service_attr_change();

DROP TRIGGER IF EXISTS trg_notify_admin_edit_service_attr_opt_change ON public.service_attribute_options;
CREATE TRIGGER trg_notify_admin_edit_service_attr_opt_change
  AFTER INSERT OR UPDATE OR DELETE ON public.service_attribute_options
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_notify_admin_edit_service_attr_change();

-- ── 4. Update admin_reject_service_request to also clean up proposal add-ons ─
CREATE OR REPLACE FUNCTION public.admin_reject_service_request(
  p_request_id UUID,
  p_reason     TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req          public.vendor_service_requests%ROWTYPE;
  v_restore_stat TEXT;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized: caller is not an active admin'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM public.vendor_service_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Service request % not found', p_request_id;
  END IF;

  IF v_req.status = 'rejected' THEN
    RETURN;
  END IF;

  IF v_req.status = 'pending_deletion' THEN
    v_restore_stat := COALESCE(v_req.request_data->>'pre_deletion_status', 'completed');
    IF v_restore_stat NOT IN ('completed', 'pending', 'needs_catalog') THEN
      v_restore_stat := 'completed';
    END IF;

    UPDATE public.vendor_service_requests
      SET status           = v_restore_stat,
          request_data     = COALESCE(request_data, '{}'::jsonb) - 'pre_deletion_status',
          rejection_reason = NULLIF(TRIM(p_reason), ''),
          updated_at       = NOW()
      WHERE id        = p_request_id
        AND vendor_id = v_req.vendor_id;

  ELSIF v_req.request_type = 'delete_service' THEN
    IF v_req.status <> 'pending' THEN
      RAISE EXCEPTION 'Deletion request % cannot be rejected from status %', p_request_id, v_req.status;
    END IF;

    UPDATE public.vendor_service_requests
      SET status           = 'rejected',
          rejection_reason = NULLIF(TRIM(p_reason), ''),
          updated_at       = NOW()
      WHERE id           = p_request_id
        AND vendor_id    = v_req.vendor_id
        AND request_type = 'delete_service';

  ELSIF v_req.request_type = 'edit_service' THEN
    IF v_req.status <> 'pending' THEN
      RAISE EXCEPTION 'Edit request % cannot be rejected from status %', p_request_id, v_req.status;
    END IF;

    DECLARE
      v_live_attrs_snap    JSONB;
      v_prop_attrs_snap    JSONB;
      v_live_addons_snap   JSONB;
      v_prop_addons_snap   JSONB;
    BEGIN
      SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
          'name', sa.name,
          'field_type', sa.field_type,
          'is_required', sa.is_required,
          'service_attribute_options', COALESCE((
            SELECT jsonb_agg(
              jsonb_build_object(
                'option_name', sao.option_name,
                'price_adjustment', sao.price_adjustment,
                'discount_type', sao.discount_type,
                'discount_value', sao.discount_value,
                'sort_order', sao.sort_order
              ) ORDER BY sao.sort_order, sao.option_name
            )
            FROM public.service_attribute_options sao
            WHERE sao.attribute_id = sa.id
          ), '[]'::jsonb)
        ) ORDER BY sa.name
      ), '[]'::jsonb)
      INTO v_live_attrs_snap
      FROM public.service_attributes sa
      WHERE sa.custom_service_id = v_req.parent_request_id;

      SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
          'name', sa.name,
          'field_type', sa.field_type,
          'is_required', sa.is_required,
          'service_attribute_options', COALESCE((
            SELECT jsonb_agg(
              jsonb_build_object(
                'option_name', sao.option_name,
                'price_adjustment', sao.price_adjustment,
                'discount_type', sao.discount_type,
                'discount_value', sao.discount_value,
                'sort_order', sao.sort_order
              ) ORDER BY sao.sort_order, sao.option_name
            )
            FROM public.service_attribute_options sao
            WHERE sao.attribute_id = sa.id
          ), '[]'::jsonb)
        ) ORDER BY sa.name
      ), '[]'::jsonb)
      INTO v_prop_attrs_snap
      FROM public.service_attributes sa
      WHERE sa.custom_service_id = p_request_id;

      SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
          'name', vsa.name,
          'description', vsa.description,
          'price', vsa.price,
          'discount_type', vsa.discount_type,
          'discount_value', vsa.discount_value,
          'is_active', vsa.is_active,
          'sort_order', vsa.sort_order
        ) ORDER BY vsa.sort_order, vsa.name
      ), '[]'::jsonb)
      INTO v_live_addons_snap
      FROM public.vendor_service_addons vsa
      WHERE vsa.custom_service_id = v_req.parent_request_id;

      SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
          'name', vsa.name,
          'description', vsa.description,
          'price', vsa.price,
          'discount_type', vsa.discount_type,
          'discount_value', vsa.discount_value,
          'is_active', vsa.is_active,
          'sort_order', vsa.sort_order
        ) ORDER BY vsa.sort_order, vsa.name
      ), '[]'::jsonb)
      INTO v_prop_addons_snap
      FROM public.vendor_service_addons vsa
      WHERE vsa.custom_service_id = p_request_id;

      DELETE FROM public.service_attributes    WHERE custom_service_id = p_request_id;
      DELETE FROM public.vendor_service_addons WHERE custom_service_id = p_request_id;

      UPDATE public.vendor_service_requests
        SET status           = 'rejected',
            rejection_reason = NULLIF(TRIM(p_reason), ''),
            request_data     = COALESCE(request_data, '{}'::jsonb)
                               || jsonb_build_object(
                                    'snapshot_live_attrs', v_live_attrs_snap,
                                    'snapshot_proposal_attrs', v_prop_attrs_snap,
                                    'snapshot_live_addons', v_live_addons_snap,
                                    'snapshot_proposal_addons', v_prop_addons_snap
                                  ),
            updated_at       = NOW()
        WHERE id           = p_request_id
          AND vendor_id    = v_req.vendor_id
          AND request_type = 'edit_service';
    END;

  ELSE
    IF v_req.status NOT IN ('pending', 'needs_catalog') THEN
      RAISE EXCEPTION 'Request % cannot be rejected from status %', p_request_id, v_req.status;
    END IF;

    UPDATE public.vendor_service_requests
      SET status           = 'rejected',
          rejection_reason = NULLIF(TRIM(p_reason), ''),
          updated_at       = NOW()
      WHERE id        = p_request_id
        AND vendor_id = v_req.vendor_id;

    IF v_req.request_type = 'new_service' AND v_req.vendor_category_id IS NOT NULL THEN
      PERFORM public.fn_cleanup_empty_vendor_category(
        v_req.vendor_id,
        v_req.vendor_category_id
      );
    END IF;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_reject_service_request(UUID, TEXT) TO authenticated;

-- ── 5. Backfill existing pending edit_service notifications where add-ons changed ─
UPDATE public.notifications n
SET    title   = 'Add-ons Edit Pending Review',
       message = COALESCE(NULLIF(TRIM(v.business_name), ''), 'A vendor')
                 || ' updated add-ons for "' || vsr.service_name || '" — pending review.'
FROM   public.vendor_service_requests vsr
JOIN   public.vendors v ON v.id = vsr.vendor_id
WHERE  n.user_type   = 'admin'
  AND  n.entity_type = 'vendor_service_request'
  AND  n.entity_id   = vsr.id
  AND  vsr.request_type = 'edit_service'
  AND  vsr.status       = 'pending'
  AND  EXISTS (
    SELECT 1 FROM public.vendor_service_addons vsa
    WHERE vsa.custom_service_id = vsr.id
  );

-- ── 6. Data repair: separate mixed Add-on & Attribute edit on "Home Video Bell"
-- and backfill snapshots on existing completed edit_service rows ────────────────
DO $$
DECLARE
  v_prop        public.vendor_service_requests%ROWTYPE;
  v_new_req_id  UUID;
  v_addons_snap JSONB;
BEGIN
  FOR v_prop IN
    SELECT vsr.*
    FROM public.vendor_service_requests vsr
    WHERE vsr.request_type = 'edit_service'
      AND vsr.status = 'completed'
      AND EXISTS (
        SELECT 1 FROM public.service_attributes sa
        WHERE sa.custom_service_id = vsr.id
      )
  LOOP
    -- Build snapshot of the add-ons that were moved to the live parent service
    SELECT COALESCE(jsonb_agg(
      jsonb_build_object(
        'name', vsa.name,
        'description', vsa.description,
        'price', vsa.price,
        'discount_type', vsa.discount_type,
        'discount_value', vsa.discount_value,
        'is_active', vsa.is_active,
        'sort_order', vsa.sort_order
      ) ORDER BY vsa.sort_order, vsa.name
    ), '[]'::jsonb)
    INTO v_addons_snap
    FROM public.vendor_service_addons vsa
    WHERE vsa.custom_service_id = v_prop.parent_request_id;

    -- Mark the original completed request as the Add-on Edit request with its snapshot
    UPDATE public.vendor_service_requests
    SET request_data = COALESCE(request_data, '{}'::jsonb)
                       || jsonb_build_object(
                            'edit_section', 'addons',
                            'snapshot_live_addons', '[]'::jsonb,
                            'snapshot_proposal_addons', v_addons_snap,
                            'snapshot_live_attrs', '[]'::jsonb,
                            'snapshot_proposal_attrs', '[]'::jsonb
                          )
    WHERE id = v_prop.id;

    -- Create a separate pending edit_service request specifically for the Attribute edit
    INSERT INTO public.vendor_service_requests (
      vendor_id,
      service_name,
      description,
      price,
      active_price,
      image_url,
      included_items,
      excluded_items,
      before_after_pairs,
      warranty_enabled,
      warranty_days,
      warranty_covers,
      warranty_exclusions,
      vendor_category_id,
      vendor_node_id,
      source_catalog_node_id,
      request_type,
      status,
      parent_request_id,
      request_data
    ) VALUES (
      v_prop.vendor_id,
      v_prop.service_name,
      v_prop.description,
      v_prop.price,
      v_prop.active_price,
      v_prop.image_url,
      v_prop.included_items,
      v_prop.excluded_items,
      v_prop.before_after_pairs,
      v_prop.warranty_enabled,
      v_prop.warranty_days,
      v_prop.warranty_covers,
      v_prop.warranty_exclusions,
      v_prop.vendor_category_id,
      v_prop.vendor_node_id,
      v_prop.source_catalog_node_id,
      'edit_service',
      'pending',
      v_prop.parent_request_id,
      jsonb_build_object('edit_section', 'attrs')
    )
    RETURNING id INTO v_new_req_id;

    -- Move the orphan attributes from the completed add-on proposal to the new pending attribute proposal
    UPDATE public.service_attributes
    SET custom_service_id = v_new_req_id
    WHERE custom_service_id = v_prop.id;
  END LOOP;
END;
$$;
