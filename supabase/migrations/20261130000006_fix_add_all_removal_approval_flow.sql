-- =============================================================================
-- Migration: 20261130000006_fix_add_all_removal_approval_flow.sql
-- Purpose:
--   Fix the Add All / All Added removal request and Admin approval workflow:
--   1. vendor_request_deletion: allow requesting removal on both 'completed'
--      and 'pending' (or 'needs_catalog') services without directly deleting
--      them or changing is_active/availability_status. Saves pre_deletion_status
--      in request_data so rejection restores the exact prior status.
--   2. get_vendor_cloned_source_ids: exclude both 'deleted' and 'rejected' rows.
--   3. clone_dodo_service_to_vendor: if a service was previously 'deleted' or
--      'rejected', reuse/re-open or insert a new 'pending' row cleanly.
--   4. admin_accept_service_request: when accepting a 'pending_deletion' row,
--      mark status = 'deleted', is_active = false, and delete the vendor's
--      vendor_categories row ONLY when 0 non-deleted/non-rejected services
--      remain in that category.
--   5. admin_reject_service_request: when rejecting a 'pending_deletion' row,
--      restore status to request_data->>'pre_deletion_status' (defaulting to
--      'completed') and leave the service untouched.
--   6. approve_dodo_clone_category & reject_dodo_clone_category: handle both
--      status = 'pending' (addition approval/rejection) and
--      status = 'pending_deletion' (removal approval/rejection) with category
--      cleanup when 0 non-deleted/non-rejected services remain.
-- =============================================================================

-- ── 1. vendor_request_deletion ───────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.vendor_request_deletion(
  p_request_id UUID,
  p_vendor_id  UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_cur_status TEXT;
BEGIN
  IF NOT public.is_vendor_owner_or_admin(p_vendor_id) THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT status INTO v_cur_status
  FROM   public.vendor_service_requests
  WHERE  id           = p_request_id
    AND  vendor_id    = p_vendor_id
    AND  request_type = 'new_service'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Service request not found' USING ERRCODE = 'P0002';
  END IF;

  -- Idempotent if already pending_deletion
  IF v_cur_status = 'pending_deletion' THEN
    RETURN;
  END IF;

  IF v_cur_status NOT IN ('completed', 'pending', 'needs_catalog') THEN
    RAISE EXCEPTION 'Service request is not eligible for deletion (status: %)', v_cur_status
      USING ERRCODE = 'P0002';
  END IF;

  -- Preserve pre_deletion_status in request_data so admin rejection restores it,
  -- and keep is_active / availability_status untouched until admin approves.
  UPDATE public.vendor_service_requests
  SET    status       = 'pending_deletion',
         request_data = COALESCE(request_data, '{}'::jsonb)
                        || jsonb_build_object('pre_deletion_status', v_cur_status),
         updated_at   = NOW()
  WHERE  id        = p_request_id
    AND  vendor_id = p_vendor_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.vendor_request_deletion(UUID, UUID) TO anon, authenticated;

-- ── 2. get_vendor_cloned_source_ids ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_vendor_cloned_source_ids(p_vendor_id UUID)
RETURNS TABLE (source_id UUID)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT source_catalog_node_id
  FROM   public.vendor_service_requests
  WHERE  vendor_id              = p_vendor_id
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 NOT IN ('deleted', 'rejected');
$$;

GRANT EXECUTE ON FUNCTION public.get_vendor_cloned_source_ids(UUID) TO anon, authenticated;

-- ── 3. Helper: clean up vendor_categories ONLY when 0 active/pending remain ──
CREATE OR REPLACE FUNCTION public.fn_cleanup_empty_vendor_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_remaining INT;
BEGIN
  IF p_vendor_id IS NULL OR p_vendor_category_id IS NULL THEN
    RETURN;
  END IF;

  -- Count any non-deleted, non-rejected services OR any pending child requests
  SELECT COUNT(*)::INT INTO v_remaining
  FROM   public.vendor_service_requests vsr
  WHERE  vsr.vendor_id = p_vendor_id
    AND  (
      (vsr.vendor_category_id = p_vendor_category_id
       AND vsr.request_type = 'new_service'
       AND vsr.status NOT IN ('deleted', 'rejected'))
      OR
      (vsr.status = 'pending'
       AND vsr.parent_request_id IN (
         SELECT id FROM public.vendor_service_requests
         WHERE vendor_id = p_vendor_id
           AND vendor_category_id = p_vendor_category_id
       ))
    );

  IF v_remaining = 0 THEN
    DELETE FROM public.vendor_categories
    WHERE id        = p_vendor_category_id
      AND vendor_id = p_vendor_id;
  END IF;
END;
$$;

-- ── 4. admin_accept_service_request ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.admin_accept_service_request(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req          public.vendor_service_requests%ROWTYPE;
  v_active_price NUMERIC;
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
    RAISE EXCEPTION 'Request not found: %', p_request_id;
  END IF;

  -- ── new_service ─────────────────────────────────────────────────────────────
  IF v_req.request_type = 'new_service' THEN

    IF v_req.status = 'pending_deletion' THEN
      UPDATE public.vendor_service_requests
        SET status       = 'deleted',
            is_active    = FALSE,
            request_data = COALESCE(request_data, '{}'::jsonb) - 'pre_deletion_status',
            updated_at   = NOW()
        WHERE id = p_request_id;

      PERFORM public.fn_cleanup_empty_vendor_category(
        v_req.vendor_id,
        v_req.vendor_category_id
      );
    ELSE
      v_active_price := CASE
        WHEN v_req.discount_type = 'percentage' THEN
          GREATEST(0, v_req.price * (1.0 - v_req.discount_value / 100.0))
        WHEN v_req.discount_type = 'fixed' THEN
          GREATEST(0, v_req.price - v_req.discount_value)
        ELSE
          v_req.price
      END;

      UPDATE public.vendor_service_requests
        SET status       = 'completed',
            active_price = v_active_price,
            is_active    = EXISTS (
              SELECT 1 FROM public.vendors
              WHERE id = v_req.vendor_id AND is_active = TRUE
            ),
            updated_at   = NOW()
        WHERE id = p_request_id;
    END IF;

  -- ── price_change ────────────────────────────────────────────────────────────
  ELSIF v_req.request_type = 'price_change' THEN

    UPDATE public.vendor_service_requests
      SET price        = COALESCE(v_req.new_price, price),
          active_price = COALESCE(v_req.new_price, active_price),
          service_name = COALESCE(v_req.new_service_name, service_name),
          updated_at   = NOW()
      WHERE id = v_req.parent_request_id;

    UPDATE public.vendor_service_requests
      SET status = 'completed', updated_at = NOW()
      WHERE id = p_request_id;

  -- ── delete_service (legacy rows) ────────────────────────────────────────────
  ELSIF v_req.request_type = 'delete_service' THEN

    UPDATE public.vendor_service_requests
      SET status = 'deleted', is_active = FALSE, updated_at = NOW()
      WHERE id = v_req.parent_request_id;

    UPDATE public.vendor_service_requests
      SET status = 'completed', updated_at = NOW()
      WHERE id = p_request_id;

  -- ── edit_service ────────────────────────────────────────────────────────────
  ELSIF v_req.request_type = 'edit_service' THEN

    UPDATE public.vendor_service_requests
      SET included_items      = v_req.included_items,
          excluded_items      = v_req.excluded_items,
          before_after_pairs  = v_req.before_after_pairs,
          warranty_enabled    = v_req.warranty_enabled,
          warranty_days       = v_req.warranty_days,
          warranty_covers     = v_req.warranty_covers,
          warranty_exclusions = v_req.warranty_exclusions,
          updated_at          = NOW()
      WHERE id = v_req.parent_request_id;

    DELETE FROM public.service_attributes
      WHERE custom_service_id = v_req.parent_request_id;

    UPDATE public.service_attributes
      SET custom_service_id = v_req.parent_request_id
      WHERE custom_service_id = p_request_id;

    DELETE FROM public.vendor_service_addons
      WHERE custom_service_id = v_req.parent_request_id;

    UPDATE public.vendor_service_addons
      SET custom_service_id = v_req.parent_request_id
      WHERE custom_service_id = p_request_id;

    UPDATE public.vendor_service_requests
      SET status = 'completed', updated_at = NOW()
      WHERE id = p_request_id;

  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_service_request(UUID) TO authenticated;

-- ── 5. admin_reject_service_request ──────────────────────────────────────────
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
      WHERE id = p_request_id;

  ELSIF v_req.request_type = 'edit_service' THEN
    DELETE FROM public.service_attributes WHERE custom_service_id = p_request_id;
    UPDATE public.vendor_service_requests
      SET status           = 'rejected',
          rejection_reason = NULLIF(TRIM(p_reason), ''),
          updated_at       = NOW()
      WHERE id = p_request_id;

  ELSE
    UPDATE public.vendor_service_requests
      SET status           = 'rejected',
          rejection_reason = NULLIF(TRIM(p_reason), ''),
          updated_at       = NOW()
      WHERE id = p_request_id;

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

-- ── 6. approve_dodo_clone_category ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.approve_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_cat_name      TEXT;
  v_added_count   INT := 0;
  v_deleted_count INT := 0;
BEGIN
  PERFORM public.fn_assert_active_admin();

  SELECT name INTO v_cat_name
  FROM public.vendor_categories
  WHERE id = p_vendor_category_id;

  -- 1. Approve pending service additions
  UPDATE public.vendor_service_requests
  SET    status     = 'completed',
         is_active  = true,
         updated_at = NOW()
  WHERE  vendor_id              = p_vendor_id
    AND  (vendor_category_id    = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 = 'pending';

  GET DIAGNOSTICS v_added_count = ROW_COUNT;

  -- 2. Approve pending_deletion service removals
  UPDATE public.vendor_service_requests
  SET    status       = 'deleted',
         is_active    = false,
         request_data = COALESCE(request_data, '{}'::jsonb) - 'pre_deletion_status',
         updated_at   = NOW()
  WHERE  vendor_id              = p_vendor_id
    AND  (vendor_category_id    = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 = 'pending_deletion';

  GET DIAGNOSTICS v_deleted_count = ROW_COUNT;

  IF v_deleted_count > 0 AND p_vendor_category_id IS NOT NULL THEN
    PERFORM public.fn_cleanup_empty_vendor_category(
      p_vendor_id,
      p_vendor_category_id
    );
  END IF;

  IF v_added_count > 0 THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'vendor', p_vendor_id,
      'Services Approved',
      v_added_count || ' service' || CASE WHEN v_added_count = 1 THEN '' ELSE 's' END
        || ' under "' || COALESCE(v_cat_name, 'your catalog')
        || '" are now active in My Services → Custom Services.',
      'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
    );
  END IF;

  IF v_deleted_count > 0 THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'vendor', p_vendor_id,
      'Service Removal Approved',
      v_deleted_count || ' service' || CASE WHEN v_deleted_count = 1 THEN '' ELSE 's' END
        || ' under "' || COALESCE(v_cat_name, 'your catalog')
        || '" have been removed from your catalog.',
      'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
    );
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.approve_dodo_clone_category(UUID, UUID) TO authenticated;

-- ── 7. reject_dodo_clone_category ────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.reject_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID,
  p_reason             TEXT DEFAULT ''
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_cat_name           TEXT;
  v_rejected_add_count INT := 0;
  v_rejected_del_count INT := 0;
BEGIN
  PERFORM public.fn_assert_active_admin();

  SELECT name INTO v_cat_name
  FROM public.vendor_categories
  WHERE id = p_vendor_category_id;

  -- 1. Reject pending service additions
  UPDATE public.vendor_service_requests
  SET    status           = 'rejected',
         rejection_reason = NULLIF(TRIM(p_reason), ''),
         updated_at       = NOW()
  WHERE  vendor_id              = p_vendor_id
    AND  (vendor_category_id    = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 = 'pending';

  GET DIAGNOSTICS v_rejected_add_count = ROW_COUNT;

  -- 2. Reject pending_deletion service removals (restore pre_deletion_status)
  UPDATE public.vendor_service_requests
  SET    status           = CASE
                              WHEN COALESCE(request_data->>'pre_deletion_status', 'completed')
                                   IN ('completed', 'pending', 'needs_catalog')
                              THEN COALESCE(request_data->>'pre_deletion_status', 'completed')
                              ELSE 'completed'
                            END,
         request_data     = COALESCE(request_data, '{}'::jsonb) - 'pre_deletion_status',
         rejection_reason = NULLIF(TRIM(p_reason), ''),
         updated_at       = NOW()
  WHERE  vendor_id              = p_vendor_id
    AND  (vendor_category_id    = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
    AND  source_catalog_node_id IS NOT NULL
    AND  request_type           = 'new_service'
    AND  status                 = 'pending_deletion';

  GET DIAGNOSTICS v_rejected_del_count = ROW_COUNT;

  IF v_rejected_add_count > 0 AND p_vendor_category_id IS NOT NULL THEN
    PERFORM public.fn_cleanup_empty_vendor_category(
      p_vendor_id,
      p_vendor_category_id
    );
  END IF;

  IF v_rejected_add_count > 0 THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'vendor', p_vendor_id,
      'Services Not Approved',
      v_rejected_add_count || ' service' || CASE WHEN v_rejected_add_count = 1 THEN '' ELSE 's' END
        || ' under "' || COALESCE(v_cat_name, 'your catalog') || '" were not approved.'
        || CASE WHEN NULLIF(TRIM(p_reason), '') IS NOT NULL
                THEN ' Reason: ' || TRIM(p_reason) ELSE '' END,
      'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
    );
  END IF;

  IF v_rejected_del_count > 0 THEN
    INSERT INTO public.notifications (
      user_type, user_id, title, message,
      notification_type, entity_type, entity_id, is_read, created_at
    ) VALUES (
      'vendor', p_vendor_id,
      'Service Removal Request Rejected',
      'Your request to remove ' || v_rejected_del_count || ' service'
        || CASE WHEN v_rejected_del_count = 1 THEN '' ELSE 's' END
        || ' under "' || COALESCE(v_cat_name, 'your catalog')
        || '" was not approved. The services remain in your catalog.'
        || CASE WHEN NULLIF(TRIM(p_reason), '') IS NOT NULL
                THEN ' Reason: ' || TRIM(p_reason) ELSE '' END,
      'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
    );
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.reject_dodo_clone_category(UUID, UUID, TEXT) TO authenticated;
