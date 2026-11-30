-- Fix inverted location availability logic in check_node_availability.
--
-- Bug: v_loc_blocked was set to EXISTS(user inside area), which blocked users
-- who ARE within a service area and allowed users who are outside. Correct
-- logic: block when restrictions exist AND user is not inside any of them.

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
  -- Global catalog switch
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
      -- Block only when restrictions exist AND user is NOT within any of them.
      IF p_lat IS NOT NULL AND p_lng IS NOT NULL THEN
        SELECT
          EXISTS(
            SELECT 1 FROM catalog_node_location_restrictions
            WHERE relationship_id = v_rel_id AND node_id = v_child_id
          )
          AND NOT EXISTS(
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
          )
        INTO v_loc_blocked;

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

    -- B2. Node-scoped location restriction (no relationship context)
    IF p_lat IS NOT NULL AND p_lng IS NOT NULL THEN
      SELECT
        EXISTS(
          SELECT 1 FROM catalog_node_location_restrictions
          WHERE node_id = v_child_id AND relationship_id IS NULL
        )
        AND NOT EXISTS(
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
        )
      INTO v_loc_blocked;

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
        SELECT
          EXISTS(
            SELECT 1 FROM catalog_node_location_restrictions
            WHERE node_id = v_child_id AND relationship_id IS NULL
          )
          AND NOT EXISTS(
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
          )
        INTO v_loc_blocked;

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
        SELECT
          EXISTS(
            SELECT 1 FROM catalog_node_location_restrictions
            WHERE node_id = v_child_id AND relationship_id IS NULL
          )
          AND NOT EXISTS(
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
          )
        INTO v_loc_blocked;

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
