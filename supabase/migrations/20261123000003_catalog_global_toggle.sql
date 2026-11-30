-- Global catalog active/inactive toggle
-- ─────────────────────────────────────────────────────────────────────────────
-- Adds a is_catalog_active() helper that reads settings.catalog_active
-- (defaults to true when the row is absent), then wires the global flag
-- into two places:
--   1. fn_check_booking_item_active trigger  — rejects any new booking_item
--      whose service_id references the catalog while the toggle is OFF.
--   2. check_node_availability RPC           — returns {status:'unavailable'}
--      immediately when the catalog is globally disabled.
--
-- No new tables or columns are created.  The existing settings table
-- (key-value store) is used.  The default row is NOT inserted here;
-- the admin panel seeds it on first save via upsertMany.
-- ─────────────────────────────────────────────────────────────────────────────

-- 1. Helper function ───────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION is_catalog_active()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    (SELECT setting_value FROM settings WHERE setting_key = 'catalog_active'),
    'true'
  ) = 'true';
$$;

-- 2. booking_items trigger — add global catalog gate ───────────────────────────
--    (preserves all existing per-node checks verbatim)

CREATE OR REPLACE FUNCTION fn_check_booking_item_active()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_name      TEXT;
  v_is_active BOOLEAN;
BEGIN
  -- Global catalog switch: reject catalog bookings when switched off
  IF NEW.service_id IS NOT NULL AND NOT is_catalog_active() THEN
    RAISE EXCEPTION 'The catalog is currently unavailable for booking.';
  END IF;

  IF NEW.custom_service_id IS NOT NULL THEN
    SELECT service_name, is_active
    INTO   v_name, v_is_active
    FROM   vendor_service_requests
    WHERE  id           = NEW.custom_service_id
      AND  request_type = 'new_service'
      AND  status       IN ('completed', 'pending_deletion');

    IF NOT FOUND OR NOT COALESCE(v_is_active, false) THEN
      SELECT service_name INTO v_name
      FROM   vendor_service_requests WHERE id = NEW.custom_service_id;
      RAISE EXCEPTION 'Custom service "%" is not currently available for booking.',
        COALESCE(v_name, 'Unknown service');
    END IF;

  ELSIF NEW.service_id IS NOT NULL THEN
    SELECT name, is_active
    INTO   v_name, v_is_active
    FROM   catalog_nodes
    WHERE  id = NEW.service_id;

    IF FOUND AND NOT COALESCE(v_is_active, true) THEN
      RAISE EXCEPTION 'Service "%" is no longer available for booking.',
        COALESCE(v_name, 'Unknown service');
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- 3. check_node_availability — add global catalog gate at the top ──────────────
--    (rest of function is identical to 20260907000009)

DROP FUNCTION IF EXISTS check_node_availability(UUID, UUID, NUMERIC, NUMERIC);

CREATE FUNCTION check_node_availability(
  p_node_id   UUID,
  p_parent_id UUID,
  p_lat       NUMERIC DEFAULT NULL,
  p_lng       NUMERIC DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_rel_id      UUID;
  v_child_id    UUID    := p_node_id;
  v_parent_id   UUID    := p_parent_id;
  v_is_active   BOOLEAN;
  v_status      TEXT;
  v_message     TEXT;
  v_rel_count   INT;
  v_next_id     UUID;
  v_next_parent UUID;
  v_loc_blocked BOOLEAN;
BEGIN
  -- Global catalog switch: short-circuit immediately if catalog is disabled
  IF NOT is_catalog_active() THEN
    RETURN jsonb_build_object(
      'status',  'unavailable',
      'message', 'The catalog is currently unavailable.'
    );
  END IF;

  -- Derive the initial relationship edge
  IF v_parent_id IS NOT NULL THEN
    SELECT id INTO v_rel_id
    FROM   catalog_node_relationships
    WHERE  parent_id = v_parent_id AND child_id = v_child_id;
  END IF;

  LOOP
    -- A. Relationship-scoped availability_status
    IF v_rel_id IS NOT NULL THEN
      SELECT availability_status, unavailability_message
      INTO   v_status, v_message
      FROM   catalog_node_relationships
      WHERE  id = v_rel_id;

      IF COALESCE(v_status, 'active') <> 'active' THEN
        RETURN jsonb_build_object('status', v_status, 'message', v_message);
      END IF;

      -- A2. Relationship-scoped location restriction
      IF p_lat IS NOT NULL AND p_lng IS NOT NULL THEN
        SELECT EXISTS (
          SELECT 1
          FROM   catalog_node_location_restrictions cnlr
          JOIN   service_availability_areas saa ON saa.id = cnlr.area_id
          WHERE  cnlr.relationship_id = v_rel_id
            AND  cnlr.node_id = v_child_id
            AND  saa.is_active = true
            AND  (
                   6371.0 * acos(
                     LEAST(1.0,
                       cos(radians(p_lat::FLOAT)) * cos(radians(saa.latitude::FLOAT))
                       * cos(radians(saa.longitude::FLOAT) - radians(p_lng::FLOAT))
                       + sin(radians(p_lat::FLOAT)) * sin(radians(saa.latitude::FLOAT))
                     )
                   )
                 ) <= saa.radius_km
        ) INTO v_loc_blocked;

        IF v_loc_blocked THEN
          RETURN jsonb_build_object(
            'status',  'unavailable',
            'message', 'This service is not available in your area.'
          );
        END IF;
      END IF;
    END IF;

    -- B. Node-scoped: is_active + availability_status
    SELECT is_active, availability_status, unavailability_message
    INTO   v_is_active, v_status, v_message
    FROM   catalog_nodes
    WHERE  id = v_child_id;

    IF NOT COALESCE(v_is_active, true) THEN
      RETURN jsonb_build_object(
        'status',  'unavailable',
        'message', 'This service is no longer available.'
      );
    END IF;

    IF COALESCE(v_status, 'active') <> 'active' THEN
      RETURN jsonb_build_object('status', v_status, 'message', v_message);
    END IF;

    -- B2. Node-scoped location restriction
    IF p_lat IS NOT NULL AND p_lng IS NOT NULL THEN
      SELECT EXISTS (
        SELECT 1
        FROM   catalog_node_location_restrictions cnlr
        JOIN   service_availability_areas saa ON saa.id = cnlr.area_id
        WHERE  cnlr.node_id = v_child_id
          AND  cnlr.relationship_id IS NULL
          AND  saa.is_active = true
          AND  (
                 6371.0 * acos(
                   LEAST(1.0,
                     cos(radians(p_lat::FLOAT)) * cos(radians(saa.latitude::FLOAT))
                     * cos(radians(saa.longitude::FLOAT) - radians(p_lng::FLOAT))
                     + sin(radians(p_lat::FLOAT)) * sin(radians(saa.latitude::FLOAT))
                   )
                 )
               ) <= saa.radius_km
      ) INTO v_loc_blocked;

      IF v_loc_blocked THEN
        RETURN jsonb_build_object(
          'status',  'unavailable',
          'message', 'This service is not available in your area.'
        );
      END IF;
    END IF;

    IF v_parent_id IS NULL THEN
      RETURN jsonb_build_object('status', 'active', 'message', NULL::TEXT);
    END IF;

    -- Walk one level up
    v_child_id  := v_parent_id;
    v_rel_id    := NULL;
    v_parent_id := NULL;

    SELECT COUNT(*) INTO v_rel_count
    FROM   catalog_node_relationships
    WHERE  child_id = v_child_id;

    IF v_rel_count = 0 THEN
      SELECT is_active, availability_status, unavailability_message
      INTO   v_is_active, v_status, v_message
      FROM   catalog_nodes WHERE id = v_child_id;

      IF NOT COALESCE(v_is_active, true) THEN
        RETURN jsonb_build_object(
          'status',  'unavailable',
          'message', 'This service is no longer available.'
        );
      END IF;

      IF COALESCE(v_status, 'active') <> 'active' THEN
        RETURN jsonb_build_object('status', v_status, 'message', v_message);
      END IF;

      IF p_lat IS NOT NULL AND p_lng IS NOT NULL THEN
        SELECT EXISTS (
          SELECT 1
          FROM   catalog_node_location_restrictions cnlr
          JOIN   service_availability_areas saa ON saa.id = cnlr.area_id
          WHERE  cnlr.node_id = v_child_id
            AND  cnlr.relationship_id IS NULL
            AND  saa.is_active = true
            AND  (
                   6371.0 * acos(
                     LEAST(1.0,
                       cos(radians(p_lat::FLOAT)) * cos(radians(saa.latitude::FLOAT))
                       * cos(radians(saa.longitude::FLOAT) - radians(p_lng::FLOAT))
                       + sin(radians(p_lat::FLOAT)) * sin(radians(saa.latitude::FLOAT))
                     )
                   )
                 ) <= saa.radius_km
        ) INTO v_loc_blocked;

        IF v_loc_blocked THEN
          RETURN jsonb_build_object(
            'status',  'unavailable',
            'message', 'This service is not available in your area.'
          );
        END IF;
      END IF;

      RETURN jsonb_build_object('status', 'active', 'message', NULL::TEXT);

    ELSIF v_rel_count = 1 THEN
      SELECT id, parent_id INTO v_next_id, v_next_parent
      FROM   catalog_node_relationships WHERE child_id = v_child_id;
      v_rel_id    := v_next_id;
      v_parent_id := v_next_parent;

    ELSE
      SELECT is_active, availability_status, unavailability_message
      INTO   v_is_active, v_status, v_message
      FROM   catalog_nodes WHERE id = v_child_id;

      IF NOT COALESCE(v_is_active, true) THEN
        RETURN jsonb_build_object(
          'status',  'unavailable',
          'message', 'This service is no longer available.'
        );
      END IF;

      IF COALESCE(v_status, 'active') <> 'active' THEN
        RETURN jsonb_build_object('status', v_status, 'message', v_message);
      END IF;

      IF p_lat IS NOT NULL AND p_lng IS NOT NULL THEN
        SELECT EXISTS (
          SELECT 1
          FROM   catalog_node_location_restrictions cnlr
          JOIN   service_availability_areas saa ON saa.id = cnlr.area_id
          WHERE  cnlr.node_id = v_child_id
            AND  cnlr.relationship_id IS NULL
            AND  saa.is_active = true
            AND  (
                   6371.0 * acos(
                     LEAST(1.0,
                       cos(radians(p_lat::FLOAT)) * cos(radians(saa.latitude::FLOAT))
                       * cos(radians(saa.longitude::FLOAT) - radians(p_lng::FLOAT))
                       + sin(radians(p_lat::FLOAT)) * sin(radians(saa.latitude::FLOAT))
                     )
                   )
                 ) <= saa.radius_km
        ) INTO v_loc_blocked;

        IF v_loc_blocked THEN
          RETURN jsonb_build_object(
            'status',  'unavailable',
            'message', 'This service is not available in your area.'
          );
        END IF;
      END IF;

      RETURN jsonb_build_object('status', 'active', 'message', NULL::TEXT);
    END IF;
  END LOOP;
END;
$$;
