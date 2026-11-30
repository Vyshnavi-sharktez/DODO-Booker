-- =============================================================================
-- Migration: 20261130000007_separate_delete_service_requests.sql
-- Purpose:
--   Ensure that when a vendor requests deletion/removal of a service (whether
--   individually or via "All Added" / bulk removal), it creates a SEPARATE
--   child request row (request_type = 'delete_service', status = 'pending',
--   parent_request_id = <original new_service id>) instead of mutating the
--   original creation request (new_service) row in place.
--
--   1. Repair any existing new_service rows currently in status = 'pending_deletion'
--      by restoring their original status ('completed' or 'pending') and
--      inserting a separate pending 'delete_service' child row for each.
--   2. Update vendor_request_deletion(p_request_id, p_vendor_id) to insert a
--      new 'delete_service' row (idempotent if a pending one already exists)
--      while leaving the original 'new_service' row completely untouched.
--   3. Update admin_accept_service_request(p_request_id) so accepting a
--      'delete_service' request marks the parent service as status = 'deleted',
--      is_active = false, marks the 'delete_service' request as 'completed',
--      and cleans up the vendor's vendor_categories row ONLY when 0 active or
--      pending services remain.
--   4. Update get_dodo_clone_groups(p_status) to also return grouped
--      DODO clone 'delete_service' requests (with request_type column) so
--      Admin can approve/reject batch removals or additions separately.
--   5. Update approve_dodo_clone_category and reject_dodo_clone_category
--      (with optional p_request_type parameter) to handle both 'new_service'
--      (addition requests) and 'delete_service' (removal requests) without
--      colliding when a category has both existing approved services and
--      pending removal requests.
-- =============================================================================

-- ── 1. Repair any existing inline 'pending_deletion' rows ────────────────────
DO $$
DECLARE
  r RECORD;
  v_restore_status TEXT;
BEGIN
  FOR r IN
    SELECT *
    FROM public.vendor_service_requests
    WHERE request_type = 'new_service'
      AND status = 'pending_deletion'
  LOOP
    v_restore_status := COALESCE(r.request_data->>'pre_deletion_status', 'completed');
    IF v_restore_status NOT IN ('completed', 'pending', 'needs_catalog') THEN
      v_restore_status := 'completed';
    END IF;

    -- Restore the original creation request row
    UPDATE public.vendor_service_requests
    SET status       = v_restore_status,
        request_data = COALESCE(request_data, '{}'::jsonb) - 'pre_deletion_status',
        updated_at   = NOW()
    WHERE id = r.id;

    -- Insert a separate pending delete_service child request if not already present
    IF NOT EXISTS (
      SELECT 1 FROM public.vendor_service_requests
      WHERE parent_request_id = r.id
        AND request_type      = 'delete_service'
        AND status            = 'pending'
    ) THEN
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
        is_active
      ) VALUES (
        r.vendor_id,
        r.service_name,
        r.description,
        r.price,
        r.active_price,
        r.image_url,
        'delete_service',
        'pending',
        r.id,
        r.vendor_category_id,
        r.vendor_node_id,
        r.source_catalog_node_id,
        false
      );
    END IF;
  END LOOP;
END $$;

-- ── 2. vendor_request_deletion: create a new delete_service child row ────────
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

  -- Insert a new separate delete_service request row, leaving the parent creation request untouched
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
    is_active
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
    false
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.vendor_request_deletion(UUID, UUID) TO anon, authenticated;

-- ── 3. admin_accept_service_request ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.admin_accept_service_request(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req          public.vendor_service_requests%ROWTYPE;
  v_parent       public.vendor_service_requests%ROWTYPE;
  v_active_price NUMERIC;
  v_cat_id       UUID;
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

  -- ── delete_service (separate child deletion request) ────────────────────────
  ELSIF v_req.request_type = 'delete_service' THEN

    IF v_req.parent_request_id IS NOT NULL THEN
      SELECT * INTO v_parent
      FROM public.vendor_service_requests
      WHERE id = v_req.parent_request_id
      FOR UPDATE;

      UPDATE public.vendor_service_requests
        SET status     = 'deleted',
            is_active  = FALSE,
            updated_at = NOW()
        WHERE id = v_req.parent_request_id;

      v_cat_id := COALESCE(v_req.vendor_category_id, v_parent.vendor_category_id);
    ELSE
      v_cat_id := v_req.vendor_category_id;
    END IF;

    UPDATE public.vendor_service_requests
      SET status     = 'completed',
          updated_at = NOW()
      WHERE id = p_request_id;

    IF v_cat_id IS NOT NULL THEN
      PERFORM public.fn_cleanup_empty_vendor_category(
        v_req.vendor_id,
        v_cat_id
      );
    END IF;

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

-- ── 4. get_dodo_clone_groups: include both new_service and delete_service ────
DROP FUNCTION IF EXISTS public.get_dodo_clone_groups(TEXT);

CREATE OR REPLACE FUNCTION public.get_dodo_clone_groups(
  p_status TEXT DEFAULT NULL
)
RETURNS TABLE (
  vendor_id          UUID,
  vendor_name        TEXT,
  vendor_category_id UUID,
  category_name      TEXT,
  service_count      INT,
  service_names      TEXT[],
  submitted_at       TIMESTAMPTZ,
  status             TEXT,
  request_type       TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    vsr.vendor_id,
    v.business_name                                              AS vendor_name,
    COALESCE(vsr.vendor_category_id, parent_vsr.vendor_category_id) AS vendor_category_id,
    vc.name                                                      AS category_name,
    COUNT(*)::INT                                                AS service_count,
    ARRAY_AGG(vsr.service_name ORDER BY vsr.created_at)          AS service_names,
    MIN(vsr.created_at)                                          AS submitted_at,
    vsr.status,
    vsr.request_type
  FROM public.vendor_service_requests vsr
  LEFT JOIN public.vendor_service_requests parent_vsr
    ON parent_vsr.id = vsr.parent_request_id
  JOIN public.vendors v
    ON v.id = vsr.vendor_id
  JOIN public.vendor_categories vc
    ON vc.id = COALESCE(vsr.vendor_category_id, parent_vsr.vendor_category_id)
  WHERE COALESCE(vsr.source_catalog_node_id, parent_vsr.source_catalog_node_id) IS NOT NULL
    AND vsr.request_type IN ('new_service', 'delete_service')
    AND vsr.status != 'deleted'
    AND (p_status IS NULL OR vsr.status = p_status)
  GROUP BY
    vsr.vendor_id,
    v.business_name,
    COALESCE(vsr.vendor_category_id, parent_vsr.vendor_category_id),
    vc.name,
    vsr.status,
    vsr.request_type
  ORDER BY MIN(vsr.created_at) DESC;
$$;

GRANT EXECUTE ON FUNCTION public.get_dodo_clone_groups(TEXT) TO authenticated;

-- ── 5. approve_dodo_clone_category ───────────────────────────────────────────
DROP FUNCTION IF EXISTS public.approve_dodo_clone_category(UUID, UUID);
DROP FUNCTION IF EXISTS public.approve_dodo_clone_category(UUID, UUID, TEXT);

CREATE OR REPLACE FUNCTION public.approve_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID,
  p_request_type       TEXT DEFAULT NULL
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
  v_parent_ids    UUID[];
BEGIN
  PERFORM public.fn_assert_active_admin();

  SELECT name INTO v_cat_name
  FROM public.vendor_categories
  WHERE id = p_vendor_category_id;

  -- 1. Approve pending service additions (when p_request_type is NULL or 'new_service')
  IF p_request_type IS NULL OR p_request_type = 'new_service' THEN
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
  END IF;

  -- 2. Approve pending delete_service removal requests (when p_request_type is NULL or 'delete_service')
  IF p_request_type IS NULL OR p_request_type = 'delete_service' THEN
    SELECT ARRAY(
      SELECT vsr.parent_request_id
      FROM   public.vendor_service_requests vsr
      LEFT JOIN public.vendor_service_requests p ON p.id = vsr.parent_request_id
      WHERE  vsr.vendor_id    = p_vendor_id
        AND  vsr.request_type = 'delete_service'
        AND  vsr.status       = 'pending'
        AND  vsr.parent_request_id IS NOT NULL
        AND  (
          COALESCE(vsr.vendor_category_id, p.vendor_category_id) = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND COALESCE(vsr.vendor_category_id, p.vendor_category_id) IS NULL)
        )
        AND  COALESCE(vsr.source_catalog_node_id, p.source_catalog_node_id) IS NOT NULL
    ) INTO v_parent_ids;

    IF array_length(v_parent_ids, 1) > 0 THEN
      -- Mark the parent creation rows as 'deleted' and inactive
      UPDATE public.vendor_service_requests
      SET    status     = 'deleted',
             is_active  = false,
             updated_at = NOW()
      WHERE  id = ANY(v_parent_ids)
        AND  vendor_id = p_vendor_id;

      -- Mark the delete_service child request rows as 'completed'
      UPDATE public.vendor_service_requests
      SET    status     = 'completed',
             updated_at = NOW()
      WHERE  vendor_id         = p_vendor_id
        AND  request_type      = 'delete_service'
        AND  status            = 'pending'
        AND  parent_request_id = ANY(v_parent_ids);

      GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
    END IF;
  END IF;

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

GRANT EXECUTE ON FUNCTION public.approve_dodo_clone_category(UUID, UUID, TEXT) TO authenticated;

-- ── 6. reject_dodo_clone_category ────────────────────────────────────────────
DROP FUNCTION IF EXISTS public.reject_dodo_clone_category(UUID, UUID, TEXT);
DROP FUNCTION IF EXISTS public.reject_dodo_clone_category(UUID, UUID, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.reject_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID,
  p_reason             TEXT DEFAULT '',
  p_request_type       TEXT DEFAULT NULL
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
  IF p_request_type IS NULL OR p_request_type = 'new_service' THEN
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
  END IF;

  -- 2. Reject pending delete_service removal requests (parent new_service row remains untouched)
  IF p_request_type IS NULL OR p_request_type = 'delete_service' THEN
    UPDATE public.vendor_service_requests vsr
    SET    status           = 'rejected',
           rejection_reason = NULLIF(TRIM(p_reason), ''),
           updated_at       = NOW()
    FROM   public.vendor_service_requests p
    WHERE  vsr.parent_request_id = p.id
      AND  vsr.vendor_id         = p_vendor_id
      AND  vsr.request_type      = 'delete_service'
      AND  vsr.status            = 'pending'
      AND  (
        COALESCE(vsr.vendor_category_id, p.vendor_category_id) = p_vendor_category_id
        OR (p_vendor_category_id IS NULL AND COALESCE(vsr.vendor_category_id, p.vendor_category_id) IS NULL)
      )
      AND  COALESCE(vsr.source_catalog_node_id, p.source_catalog_node_id) IS NOT NULL;

    GET DIAGNOSTICS v_rejected_del_count = ROW_COUNT;
  END IF;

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

GRANT EXECUTE ON FUNCTION public.reject_dodo_clone_category(UUID, UUID, TEXT, TEXT) TO authenticated;
