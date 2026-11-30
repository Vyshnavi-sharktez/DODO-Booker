-- =============================================================================
-- Migration: 20261130000011_fix_single_service_deletion_approval.sql
-- Purpose:
--   Fix the vendor service deletion approval flow so that:
--   1. Approving a single deletion request (admin_accept_service_request)
--      processes ONLY that specific deletion request and marks ONLY its
--      associated parent service (parent_request_id) as 'deleted' / inactive,
--      leaving all other services of the vendor or category untouched.
--   2. Add strict idempotency and status validation to admin_accept_service_request
--      and admin_reject_service_request so duplicate or repeated API calls
--      never re-trigger updates or duplicate notifications.
--   3. Restrict get_dodo_clone_groups, approve_dodo_clone_category, and
--      reject_dodo_clone_category to bulk 'new_service' additions only, so
--      individual service deletion requests are never grouped into category-wide
--      bulk deletions.
--   4. Preserve historical request records and category references (storing
--      vendor_category_name and deleted_vendor_category_id in request_data
--      before empty-root cleanup) while preserving empty-root cleanup
--      (fn_cleanup_empty_vendor_category) when the backend confirms 0 remaining
--      active/pending services and 0 unresolved requests for that vendor category.
--   5. Ensure fn_notify_vendor_service_request_status sends a single accurate
--      notification when an individual delete_service request (including for a
--      DODO-cloned service) is approved or rejected, without duplicate
--      notifications when the parent new_service row transitions to 'deleted'.
-- =============================================================================

-- ── 1. Helper: empty vendor-specific root cleanup with historical category preservation ─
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
  v_cat_name  TEXT;
BEGIN
  IF p_vendor_id IS NULL OR p_vendor_category_id IS NULL THEN
    RETURN;
  END IF;

  -- Verify the category belongs to this specific vendor (never touch global/master categories or other vendors)
  SELECT name INTO v_cat_name
  FROM   public.vendor_categories
  WHERE  id        = p_vendor_category_id
    AND  vendor_id = p_vendor_id;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- Count any remaining non-deleted, non-rejected services OR any unresolved child requests
  SELECT COUNT(*)::INT INTO v_remaining
  FROM   public.vendor_service_requests vsr
  WHERE  vsr.vendor_id = p_vendor_id
    AND  (
      (vsr.vendor_category_id = p_vendor_category_id
       AND vsr.request_type = 'new_service'
       AND vsr.status NOT IN ('deleted', 'rejected'))
      OR
      (vsr.status IN ('pending', 'needs_catalog', 'pending_deletion')
       AND (
         vsr.vendor_category_id = p_vendor_category_id
         OR vsr.parent_request_id IN (
           SELECT id FROM public.vendor_service_requests
           WHERE vendor_id = p_vendor_id
             AND vendor_category_id = p_vendor_category_id
         )
       ))
    );

  IF v_remaining = 0 THEN
    -- Preserve category reference metadata on historical rows before ON DELETE SET NULL clears vendor_category_id
    UPDATE public.vendor_service_requests
       SET request_data = COALESCE(request_data, '{}'::jsonb)
                          || jsonb_build_object(
                               'vendor_category_name', v_cat_name,
                               'deleted_vendor_category_id', p_vendor_category_id::text
                             )
     WHERE vendor_id          = p_vendor_id
       AND vendor_category_id = p_vendor_category_id
       AND (
         request_data IS NULL
         OR NOT (request_data ? 'vendor_category_name')
       );

    -- Delete ONLY this vendor's empty vendor_categories row (never touches vcs_global_categories or catalog_nodes)
    DELETE FROM public.vendor_categories
    WHERE id        = p_vendor_category_id
      AND vendor_id = p_vendor_id;
  END IF;
END;
$$;

-- ── 2. vendor_request_deletion: store vendor_category_name in request_data & keep idempotency ─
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
  v_parent   public.vendor_service_requests%ROWTYPE;
  v_cat_name TEXT;
  v_req_data JSONB := '{}'::jsonb;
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

  -- Idempotent: if a pending delete_service request already exists for this specific service, do nothing
  IF EXISTS (
    SELECT 1 FROM public.vendor_service_requests
    WHERE parent_request_id = p_request_id
      AND vendor_id         = p_vendor_id
      AND request_type      = 'delete_service'
      AND status            = 'pending'
  ) THEN
    RETURN;
  END IF;

  IF v_parent.vendor_category_id IS NOT NULL THEN
    SELECT name INTO v_cat_name
    FROM   public.vendor_categories
    WHERE  id = v_parent.vendor_category_id;
  END IF;

  IF v_cat_name IS NOT NULL THEN
    v_req_data := v_req_data || jsonb_build_object('vendor_category_name', v_cat_name);
  END IF;

  IF p_suppress_notification THEN
    v_req_data := v_req_data || jsonb_build_object('suppress_notification', true);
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
    CASE WHEN v_req_data = '{}'::jsonb THEN NULL ELSE v_req_data END
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.vendor_request_deletion(UUID, UUID, BOOLEAN) TO anon, authenticated;

-- ── 3. admin_accept_service_request: single-service scope, idempotency, status validation ─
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
  v_cat_name     TEXT;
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

    -- Idempotent guard if already processed
    IF v_req.status IN ('completed', 'deleted') THEN
      RETURN;
    END IF;

    IF v_req.status = 'pending_deletion' THEN
      IF v_req.vendor_category_id IS NOT NULL THEN
        SELECT name INTO v_cat_name
        FROM public.vendor_categories
        WHERE id = v_req.vendor_category_id;
      END IF;

      UPDATE public.vendor_service_requests
        SET status       = 'deleted',
            is_active    = FALSE,
            request_data = (COALESCE(request_data, '{}'::jsonb) - 'pre_deletion_status')
                           || CASE
                                WHEN v_cat_name IS NOT NULL
                                THEN jsonb_build_object('vendor_category_name', v_cat_name)
                                ELSE '{}'::jsonb
                              END,
            updated_at   = NOW()
        WHERE id           = p_request_id
          AND vendor_id    = v_req.vendor_id
          AND request_type = 'new_service';

      PERFORM public.fn_cleanup_empty_vendor_category(
        v_req.vendor_id,
        v_req.vendor_category_id
      );
    ELSIF v_req.status IN ('pending', 'needs_catalog') THEN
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
        WHERE id           = p_request_id
          AND vendor_id    = v_req.vendor_id
          AND request_type = 'new_service';
    ELSE
      RAISE EXCEPTION 'Service request % cannot be approved from status %', p_request_id, v_req.status;
    END IF;

  -- ── price_change ────────────────────────────────────────────────────────────
  ELSIF v_req.request_type = 'price_change' THEN

    IF v_req.status = 'completed' THEN
      RETURN;
    END IF;

    IF v_req.status <> 'pending' THEN
      RAISE EXCEPTION 'Price change request % cannot be approved from status %', p_request_id, v_req.status;
    END IF;

    UPDATE public.vendor_service_requests
      SET price        = COALESCE(v_req.new_price, price),
          active_price = COALESCE(v_req.new_price, active_price),
          service_name = COALESCE(v_req.new_service_name, service_name),
          updated_at   = NOW()
      WHERE id           = v_req.parent_request_id
        AND vendor_id    = v_req.vendor_id
        AND request_type = 'new_service';

    UPDATE public.vendor_service_requests
      SET status     = 'completed',
          updated_at = NOW()
      WHERE id           = p_request_id
        AND vendor_id    = v_req.vendor_id
        AND request_type = 'price_change';

  -- ── delete_service (individual child deletion request) ──────────────────────
  ELSIF v_req.request_type = 'delete_service' THEN

    -- Idempotent: if already completed, return immediately without re-processing
    IF v_req.status = 'completed' THEN
      RETURN;
    END IF;

    IF v_req.status <> 'pending' THEN
      RAISE EXCEPTION 'Deletion request % cannot be approved from status %', p_request_id, v_req.status;
    END IF;

    IF v_req.parent_request_id IS NULL THEN
      RAISE EXCEPTION 'Deletion request % has no associated parent_request_id', p_request_id;
    END IF;

    -- Lock ONLY the single target parent service belonging to this vendor
    SELECT * INTO v_parent
    FROM public.vendor_service_requests
    WHERE id           = v_req.parent_request_id
      AND vendor_id    = v_req.vendor_id
      AND request_type = 'new_service'
    FOR UPDATE;

    v_cat_id := COALESCE(v_req.vendor_category_id, v_parent.vendor_category_id);

    IF v_cat_id IS NOT NULL THEN
      SELECT name INTO v_cat_name
      FROM public.vendor_categories
      WHERE id = v_cat_id;
    END IF;

    -- Mark ONLY the single associated parent vendor service as deleted and inactive
    IF FOUND AND v_parent.status <> 'deleted' THEN
      UPDATE public.vendor_service_requests
        SET status       = 'deleted',
            is_active    = FALSE,
            request_data = COALESCE(request_data, '{}'::jsonb)
                           || CASE
                                WHEN v_cat_name IS NOT NULL
                                THEN jsonb_build_object('vendor_category_name', v_cat_name)
                                ELSE '{}'::jsonb
                              END,
            updated_at   = NOW()
        WHERE id           = v_req.parent_request_id
          AND vendor_id    = v_req.vendor_id
          AND request_type = 'new_service';
    END IF;

    -- Mark ONLY this specific delete_service request row as completed
    UPDATE public.vendor_service_requests
      SET status       = 'completed',
          is_active    = FALSE,
          request_data = COALESCE(request_data, '{}'::jsonb)
                         || CASE
                              WHEN v_cat_name IS NOT NULL
                              THEN jsonb_build_object('vendor_category_name', v_cat_name)
                              ELSE '{}'::jsonb
                            END,
          updated_at   = NOW()
      WHERE id           = p_request_id
        AND vendor_id    = v_req.vendor_id
        AND request_type = 'delete_service';

    -- Clean up the vendor-specific root category ONLY if 0 remaining active/pending services
    -- and 0 unresolved requests exist for this vendor category
    IF v_cat_id IS NOT NULL THEN
      PERFORM public.fn_cleanup_empty_vendor_category(
        v_req.vendor_id,
        v_cat_id
      );
    END IF;

  -- ── edit_service ────────────────────────────────────────────────────────────
  ELSIF v_req.request_type = 'edit_service' THEN

    IF v_req.status = 'completed' THEN
      RETURN;
    END IF;

    IF v_req.status <> 'pending' THEN
      RAISE EXCEPTION 'Edit service request % cannot be approved from status %', p_request_id, v_req.status;
    END IF;

    -- Snapshot live attributes and add-ons BEFORE applying the proposal, and
    -- snapshot the proposed attributes and add-ons BEFORE moving them to the parent!
    DECLARE
      v_section            TEXT := v_req.request_data->>'edit_section';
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

      -- Apply content changes only when this proposal is for 'content' (or legacy NULL)
      IF v_section IS NULL OR v_section = 'content' THEN
        UPDATE public.vendor_service_requests
          SET included_items     = v_req.included_items,
              excluded_items     = v_req.excluded_items,
              before_after_pairs = v_req.before_after_pairs,
              updated_at         = NOW()
          WHERE id           = v_req.parent_request_id
            AND vendor_id    = v_req.vendor_id
            AND request_type = 'new_service';
      END IF;

      -- Apply warranty changes only when this proposal is for 'warranty' (or legacy NULL)
      IF v_section IS NULL OR v_section = 'warranty' THEN
        UPDATE public.vendor_service_requests
          SET warranty_enabled    = v_req.warranty_enabled,
              warranty_days       = v_req.warranty_days,
              warranty_covers     = v_req.warranty_covers,
              warranty_exclusions = v_req.warranty_exclusions,
              updated_at          = NOW()
          WHERE id           = v_req.parent_request_id
            AND vendor_id    = v_req.vendor_id
            AND request_type = 'new_service';
      END IF;

      -- Apply attributes changes only when this proposal is for 'attrs' (or legacy NULL with attrs)
      IF v_section = 'attrs' OR (v_section IS NULL AND jsonb_array_length(v_prop_attrs_snap) > 0) THEN
        DELETE FROM public.service_attributes
          WHERE custom_service_id = v_req.parent_request_id;

        UPDATE public.service_attributes
          SET custom_service_id = v_req.parent_request_id
          WHERE custom_service_id = p_request_id;
      END IF;

      -- Apply add-ons changes only when this proposal is for 'addons' (or legacy NULL with addons)
      IF v_section = 'addons' OR (v_section IS NULL AND jsonb_array_length(v_prop_addons_snap) > 0) THEN
        DELETE FROM public.vendor_service_addons
          WHERE custom_service_id = v_req.parent_request_id;

        UPDATE public.vendor_service_addons
          SET custom_service_id = v_req.parent_request_id
          WHERE custom_service_id = p_request_id;
      END IF;

      UPDATE public.vendor_service_requests
        SET status       = 'completed',
            request_data = COALESCE(request_data, '{}'::jsonb)
                           || jsonb_build_object(
                                'snapshot_live_attrs', v_live_attrs_snap,
                                'snapshot_proposal_attrs', v_prop_attrs_snap,
                                'snapshot_live_addons', v_live_addons_snap,
                                'snapshot_proposal_addons', v_prop_addons_snap
                              ),
            updated_at   = NOW()
        WHERE id           = p_request_id
          AND vendor_id    = v_req.vendor_id
          AND request_type = 'edit_service';
    END;

  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_service_request(UUID) TO authenticated;

-- ── 4. admin_reject_service_request: single-service scope, idempotency, status validation ─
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

  -- Idempotent: if already rejected, return immediately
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

    -- Reject ONLY this delete_service child request; parent service remains untouched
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

      DELETE FROM public.service_attributes WHERE custom_service_id = p_request_id;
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

-- ── 5. get_dodo_clone_groups: return both bulk additions and bulk removals ───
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
    v.business_name                                                 AS vendor_name,
    COALESCE(
      vsr.vendor_category_id,
      parent_vsr.vendor_category_id,
      NULLIF(vsr.request_data->>'deleted_vendor_category_id', '')::uuid,
      NULLIF(parent_vsr.request_data->>'deleted_vendor_category_id', '')::uuid
    )                                                               AS vendor_category_id,
    COALESCE(
      vc.name,
      vsr.request_data->>'vendor_category_name',
      parent_vsr.request_data->>'vendor_category_name',
      'Catalog'
    )                                                               AS category_name,
    COUNT(*)::INT                                                   AS service_count,
    ARRAY_AGG(vsr.service_name ORDER BY vsr.created_at)             AS service_names,
    MIN(vsr.created_at)                                             AS submitted_at,
    vsr.status,
    vsr.request_type
  FROM public.vendor_service_requests vsr
  LEFT JOIN public.vendor_service_requests parent_vsr
    ON parent_vsr.id = vsr.parent_request_id
  JOIN public.vendors v
    ON v.id = vsr.vendor_id
  LEFT JOIN public.vendor_categories vc
    ON vc.id = COALESCE(vsr.vendor_category_id, parent_vsr.vendor_category_id)
  WHERE COALESCE(vsr.source_catalog_node_id, parent_vsr.source_catalog_node_id) IS NOT NULL
    AND (
      (vsr.request_type = 'new_service' AND vsr.status NOT IN ('deleted', 'pending_deletion'))
      OR
      (vsr.request_type = 'delete_service'
       AND COALESCE((vsr.request_data->>'suppress_notification')::boolean, false) = true)
    )
    AND (p_status IS NULL OR vsr.status = p_status)
  GROUP BY
    vsr.vendor_id,
    v.business_name,
    COALESCE(
      vsr.vendor_category_id,
      parent_vsr.vendor_category_id,
      NULLIF(vsr.request_data->>'deleted_vendor_category_id', '')::uuid,
      NULLIF(parent_vsr.request_data->>'deleted_vendor_category_id', '')::uuid
    ),
    COALESCE(
      vc.name,
      vsr.request_data->>'vendor_category_name',
      parent_vsr.request_data->>'vendor_category_name',
      'Catalog'
    ),
    vsr.status,
    vsr.request_type
  ORDER BY MIN(vsr.created_at) DESC;
$$;

GRANT EXECUTE ON FUNCTION public.get_dodo_clone_groups(TEXT) TO authenticated;

-- ── 6. approve_dodo_clone_category: handle bulk additions or bulk removals ───
DROP FUNCTION IF EXISTS public.approve_dodo_clone_category(UUID, UUID);
DROP FUNCTION IF EXISTS public.approve_dodo_clone_category(UUID, UUID, TEXT);

CREATE OR REPLACE FUNCTION public.approve_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID,
  p_request_type       TEXT DEFAULT 'new_service'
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

  -- 1. Bulk addition approval
  IF COALESCE(p_request_type, 'new_service') = 'new_service' THEN
    UPDATE public.vendor_service_requests
    SET    status     = 'completed',
           is_active  = EXISTS (
             SELECT 1 FROM public.vendors
             WHERE id = p_vendor_id AND is_active = TRUE
           ),
           updated_at = NOW()
    WHERE  vendor_id              = p_vendor_id
      AND  (vendor_category_id    = p_vendor_category_id
            OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
      AND  source_catalog_node_id IS NOT NULL
      AND  request_type           = 'new_service'
      AND  status                 = 'pending';

    GET DIAGNOSTICS v_added_count = ROW_COUNT;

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

  -- 2. Bulk removal approval (ONLY batch-submitted delete_service rows where suppress_notification = true)
  ELSIF p_request_type = 'delete_service' THEN
    SELECT ARRAY(
      SELECT vsr.parent_request_id
      FROM   public.vendor_service_requests vsr
      LEFT JOIN public.vendor_service_requests p ON p.id = vsr.parent_request_id
      WHERE  vsr.vendor_id    = p_vendor_id
        AND  vsr.request_type = 'delete_service'
        AND  vsr.status       = 'pending'
        AND  vsr.parent_request_id IS NOT NULL
        AND  COALESCE((vsr.request_data->>'suppress_notification')::boolean, false) = true
        AND  (
          COALESCE(vsr.vendor_category_id, p.vendor_category_id) = p_vendor_category_id
          OR (p_vendor_category_id IS NULL AND COALESCE(vsr.vendor_category_id, p.vendor_category_id) IS NULL)
        )
        AND  COALESCE(vsr.source_catalog_node_id, p.source_catalog_node_id) IS NOT NULL
    ) INTO v_parent_ids;

    IF array_length(v_parent_ids, 1) > 0 THEN
      UPDATE public.vendor_service_requests
      SET    status       = 'deleted',
             is_active    = false,
             request_data = COALESCE(request_data, '{}'::jsonb)
                            || CASE
                                 WHEN v_cat_name IS NOT NULL
                                 THEN jsonb_build_object('vendor_category_name', v_cat_name)
                                 ELSE '{}'::jsonb
                               END,
             updated_at   = NOW()
      WHERE  id           = ANY(v_parent_ids)
        AND  vendor_id    = p_vendor_id
        AND  request_type = 'new_service';

      UPDATE public.vendor_service_requests
      SET    status       = 'completed',
             is_active    = false,
             request_data = COALESCE(request_data, '{}'::jsonb)
                            || CASE
                                 WHEN v_cat_name IS NOT NULL
                                 THEN jsonb_build_object('vendor_category_name', v_cat_name)
                                 ELSE '{}'::jsonb
                               END,
             updated_at   = NOW()
      WHERE  vendor_id         = p_vendor_id
        AND  request_type      = 'delete_service'
        AND  status            = 'pending'
        AND  parent_request_id = ANY(v_parent_ids)
        AND  COALESCE((request_data->>'suppress_notification')::boolean, false) = true;

      GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
    END IF;

    IF v_deleted_count > 0 AND p_vendor_category_id IS NOT NULL THEN
      PERFORM public.fn_cleanup_empty_vendor_category(
        p_vendor_id,
        p_vendor_category_id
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
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.approve_dodo_clone_category(UUID, UUID, TEXT) TO authenticated;

-- ── 7. reject_dodo_clone_category: handle bulk additions or bulk removals ────
DROP FUNCTION IF EXISTS public.reject_dodo_clone_category(UUID, UUID, TEXT);
DROP FUNCTION IF EXISTS public.reject_dodo_clone_category(UUID, UUID, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.reject_dodo_clone_category(
  p_vendor_id          UUID,
  p_vendor_category_id UUID,
  p_reason             TEXT DEFAULT '',
  p_request_type       TEXT DEFAULT 'new_service'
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

  IF COALESCE(p_request_type, 'new_service') = 'new_service' THEN
    UPDATE public.vendor_service_requests
    SET    status           = 'rejected',
           rejection_reason = NULLIF(TRIM(p_reason), ''),
           request_data     = COALESCE(request_data, '{}'::jsonb)
                              || CASE
                                   WHEN v_cat_name IS NOT NULL
                                   THEN jsonb_build_object('vendor_category_name', v_cat_name)
                                   ELSE '{}'::jsonb
                                 END,
           updated_at       = NOW()
    WHERE  vendor_id              = p_vendor_id
      AND  (vendor_category_id    = p_vendor_category_id
            OR (p_vendor_category_id IS NULL AND vendor_category_id IS NULL))
      AND  source_catalog_node_id IS NOT NULL
      AND  request_type           = 'new_service'
      AND  status                 = 'pending';

    GET DIAGNOSTICS v_rejected_add_count = ROW_COUNT;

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

  ELSIF p_request_type = 'delete_service' THEN
    UPDATE public.vendor_service_requests vsr
    SET    status           = 'rejected',
           rejection_reason = NULLIF(TRIM(p_reason), ''),
           updated_at       = NOW()
    FROM   public.vendor_service_requests p
    WHERE  vsr.parent_request_id = p.id
      AND  vsr.vendor_id         = p_vendor_id
      AND  vsr.request_type      = 'delete_service'
      AND  vsr.status            = 'pending'
      AND  COALESCE((vsr.request_data->>'suppress_notification')::boolean, false) = true
      AND  (
        COALESCE(vsr.vendor_category_id, p.vendor_category_id) = p_vendor_category_id
        OR (p_vendor_category_id IS NULL AND COALESCE(vsr.vendor_category_id, p.vendor_category_id) IS NULL)
      )
      AND  COALESCE(vsr.source_catalog_node_id, p.source_catalog_node_id) IS NOT NULL;

    GET DIAGNOSTICS v_rejected_del_count = ROW_COUNT;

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
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.reject_dodo_clone_category(UUID, UUID, TEXT, TEXT) TO authenticated;

-- ── 8. Clearer admin notification titles & messages for addition vs deletion ─
CREATE OR REPLACE FUNCTION public.notify_admin_service_submission(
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
  INTO v_vendor_name FROM public.vendors WHERE id = p_vendor_id;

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
    'Service Addition Request (Pending Approval)',
    v_vendor_name || ' requested to add ' || v_count || ' service'
      || CASE WHEN v_count = 1 THEN '' ELSE 's' END
      || ' under "' || COALESCE(NULLIF(TRIM(p_category_name), ''), 'their catalog')
      || '" (Pending Admin Approval): ' || v_preview || '.',
    'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.notify_admin_service_submission(UUID, TEXT, TEXT[]) TO anon, authenticated;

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
    'Service Removal Request (Pending Approval)',
    v_vendor_name || ' requested removal of ' || v_count || ' service'
      || CASE WHEN v_count = 1 THEN '' ELSE 's' END
      || ' under "' || COALESCE(NULLIF(TRIM(p_category_name), ''), 'their catalog')
      || '" (Pending Admin Approval): ' || v_preview || '.',
    'vendor_service_request', 'vendor_service_request', p_vendor_id, FALSE, NOW()
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.notify_admin_service_deletion_submission(UUID, TEXT, TEXT[]) TO anon, authenticated;

-- ── 8. fn_notify_vendor_service_request_status: notify on single delete_service ─
CREATE OR REPLACE FUNCTION public.fn_notify_vendor_service_request_status()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_path     TEXT;
  v_root_id  UUID;
  v_cur_id   UUID;
  v_par_id   UUID;
  v_tmp_name TEXT;
BEGIN
  IF OLD.status = NEW.status THEN RETURN NEW; END IF;

  -- DODO clone bulk new_service additions and batch-submitted delete_service removals
  -- are notified in batch by approve/reject_dodo_clone_category.
  -- Individual child requests (single delete_service, price_change, edit_service) are
  -- approved one-by-one and must still notify the vendor.
  IF NEW.source_catalog_node_id IS NOT NULL AND NEW.request_type = 'new_service' THEN
    RETURN NEW;
  END IF;
  IF NEW.request_type = 'delete_service'
     AND COALESCE((NEW.request_data->>'suppress_notification')::boolean, false) = true
  THEN
    RETURN NEW;
  END IF;

  -- Resolve tree-path label (root name) for services.
  IF NEW.vendor_node_id IS NOT NULL THEN
    v_cur_id := NEW.vendor_node_id;
    FOR _ IN 1..20 LOOP
      SELECT name, parent_id INTO v_tmp_name, v_par_id
      FROM public.vendor_catalog_nodes WHERE id = v_cur_id;
      IF v_par_id IS NULL THEN
        v_path    := v_tmp_name;
        v_root_id := v_cur_id;
        EXIT;
      END IF;
      v_cur_id := v_par_id;
    END LOOP;
  ELSIF NEW.vendor_category_id IS NOT NULL THEN
    SELECT name INTO v_path FROM public.vendor_categories WHERE id = NEW.vendor_category_id;
  END IF;

  IF v_path IS NULL AND NEW.request_data IS NOT NULL THEN
    v_path := NEW.request_data->>'vendor_category_name';
  END IF;

  IF NEW.request_type = 'price_change' THEN
    IF NEW.status = 'completed' THEN
      INSERT INTO public.notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Price Change Approved',
        'Your price change request for "' || NEW.service_name
          || '" has been approved. The new price is now active.',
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

  ELSIF NEW.request_type = 'delete_service' THEN
    IF NEW.status = 'completed' THEN
      INSERT INTO public.notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Service Deletion Approved',
        'Your request to delete "' || NEW.service_name || '"'
          || CASE WHEN v_path IS NOT NULL AND TRIM(v_path) <> ''
                  THEN ' under "' || TRIM(v_path) || '"' ELSE '' END
          || ' has been approved. The service has been removed.',
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    ELSIF NEW.status = 'rejected' THEN
      INSERT INTO public.notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Deletion Request Not Approved',
        'Your request to delete "' || NEW.service_name || '"'
          || CASE WHEN v_path IS NOT NULL AND TRIM(v_path) <> ''
                  THEN ' under "' || TRIM(v_path) || '"' ELSE '' END
          || ' was not approved.'
          || CASE WHEN NEW.rejection_reason IS NOT NULL AND TRIM(NEW.rejection_reason) <> ''
                  THEN ' Reason: ' || TRIM(NEW.rejection_reason) ELSE '' END,
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    END IF;

  ELSIF NEW.request_type = 'edit_service' THEN
    IF NEW.status = 'completed' THEN
      INSERT INTO public.notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Service Edits Approved',
        'Your proposed edits to "' || NEW.service_name || '" have been approved and are now live.',
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    ELSIF NEW.status = 'rejected' THEN
      INSERT INTO public.notifications (
        user_type, user_id, title, message,
        notification_type, entity_type, entity_id, is_read, created_at
      ) VALUES (
        'vendor', NEW.vendor_id, 'Service Edits Not Approved',
        'Your proposed edits to "' || NEW.service_name || '" were not approved.'
          || CASE WHEN NEW.rejection_reason IS NOT NULL AND TRIM(NEW.rejection_reason) <> ''
                  THEN ' Reason: ' || TRIM(NEW.rejection_reason) ELSE '' END,
        'vendor_service_request', 'vendor_service_request', NEW.id, FALSE, NOW()
      );
    END IF;

  ELSIF NEW.request_type = 'new_service' THEN
    -- Note: when a new_service row transitions to 'deleted', the notification is sent by
    -- the associated delete_service child row transitioning to 'completed'.
    IF NEW.vendor_node_id IS NOT NULL THEN
      IF NEW.status = 'needs_catalog' THEN
        IF NOT EXISTS (
          SELECT 1 FROM public.notifications
          WHERE user_type = 'vendor' AND user_id = NEW.vendor_id
            AND notification_type = 'vendor_tree_needs_catalog'
            AND entity_id = v_root_id
            AND created_at > NOW() - INTERVAL '60 seconds'
        ) THEN
          INSERT INTO public.notifications (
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
          SELECT 1 FROM public.notifications
          WHERE user_type = 'vendor' AND user_id = NEW.vendor_id
            AND notification_type = 'vendor_tree_service_approved'
            AND entity_id = v_root_id
            AND created_at > NOW() - INTERVAL '60 seconds'
        ) THEN
          INSERT INTO public.notifications (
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
        INSERT INTO public.notifications (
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
      IF NEW.status = 'needs_catalog' THEN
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
      ELSIF NEW.status = 'completed' THEN
        INSERT INTO public.notifications (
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
        INSERT INTO public.notifications (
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

-- ── 10. Update existing unread/recent admin notifications for clarity ────────
UPDATE public.notifications
SET    title   = 'Service Addition Request (Pending Approval)',
       message = regexp_replace(
                   regexp_replace(message, ' added ', ' requested to add '),
                   ' under "([^"]+)": ',
                   ' under "\1" (Pending Admin Approval): '
                 )
WHERE  user_type = 'admin'
  AND  title     = 'New Services Added';

UPDATE public.notifications
SET    title   = 'Service Removal Request (Pending Approval)',
       message = regexp_replace(
                   message,
                   ' under "([^"]+)": ',
                   ' under "\1" (Pending Admin Approval): '
                 )
WHERE  user_type = 'admin'
  AND  title     = 'Service Deletion Request'
  AND  message   LIKE '%requested removal of%';


