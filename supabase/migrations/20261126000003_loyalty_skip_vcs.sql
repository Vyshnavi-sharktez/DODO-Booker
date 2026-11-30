-- award_loyalty_points: two-path logic for DODO catalog vs VCS items.
-- DODO items (custom_service_id IS NULL)  → use DODO loyalty_settings + catalog_nodes overrides.
-- VCS items  (custom_service_id IS NOT NULL) → use vendor-configured loyalty from catalog_node_configs
--   if admin-approved config exists; otherwise award 0 (DODO global never applies to VCS).

CREATE OR REPLACE FUNCTION award_loyalty_points()
RETURNS TRIGGER AS $$
DECLARE
    s            RECORD;
    cn           RECORD;
    vnc          RECORD;
    item_row     RECORD;
    earned       INTEGER := 0;
    item_points  INTEGER;
    has_dodo_items BOOLEAN := FALSE;
BEGIN
    IF NEW.status = 'completed' AND OLD.status <> 'completed' THEN
        SELECT * INTO s FROM loyalty_settings LIMIT 1;

        -- ── DODO catalog items ────────────────────────────────────────────────
        IF s.is_enabled THEN
            FOR item_row IN
                SELECT bi.service_id, bi.total_price
                FROM booking_items bi
                WHERE bi.booking_id = NEW.id
                  AND bi.custom_service_id IS NULL
            LOOP
                has_dodo_items := TRUE;

                SELECT loyalty_earn_enabled,
                       loyalty_earn_rule,
                       loyalty_fixed_points,
                       loyalty_earn_per_100
                INTO cn
                FROM catalog_nodes
                WHERE id = item_row.service_id;

                IF FOUND THEN
                    IF NOT cn.loyalty_earn_enabled THEN
                        item_points := 0;
                    ELSIF cn.loyalty_earn_rule = 'fixed'
                          AND cn.loyalty_fixed_points IS NOT NULL THEN
                        item_points := cn.loyalty_fixed_points;
                    ELSIF cn.loyalty_earn_rule = 'percentage'
                          AND cn.loyalty_earn_per_100 IS NOT NULL THEN
                        item_points :=
                            FLOOR(item_row.total_price / 100.0) * cn.loyalty_earn_per_100;
                    ELSE
                        item_points :=
                            FLOOR(item_row.total_price / 100.0) * s.earn_per_100;
                    END IF;
                ELSE
                    item_points :=
                        FLOOR(item_row.total_price / 100.0) * s.earn_per_100;
                END IF;

                earned := earned + item_points;
            END LOOP;

            -- Legacy fallback: bookings with no items at all use total_amount
            IF NOT has_dodo_items AND NOT EXISTS (
                SELECT 1 FROM booking_items WHERE booking_id = NEW.id
            ) THEN
                earned := earned + FLOOR(NEW.total_amount / 100.0) * s.earn_per_100;
            END IF;
        END IF;

        -- ── VCS items (vendor-configured loyalty only) ────────────────────────
        FOR item_row IN
            SELECT bi.custom_service_id, bi.total_price
            FROM booking_items bi
            WHERE bi.booking_id = NEW.id
              AND bi.custom_service_id IS NOT NULL
        LOOP
            SELECT config
            INTO vnc
            FROM catalog_node_configs
            WHERE custom_service_id = item_row.custom_service_id
              AND module = 'loyalty'
              AND is_enabled = TRUE
            LIMIT 1;

            IF FOUND THEN
                DECLARE
                    v_earn_enabled BOOLEAN;
                    v_earn_rule    TEXT;
                    v_fixed_pts    INTEGER;
                    v_per_100      INTEGER;
                BEGIN
                    v_earn_enabled := (vnc.config->>'earn_enabled')::BOOLEAN;
                    v_earn_rule    := vnc.config->>'earn_rule';
                    v_fixed_pts    := (vnc.config->>'fixed_points')::INTEGER;
                    v_per_100      := (vnc.config->>'earn_per_100')::INTEGER;

                    IF v_earn_enabled THEN
                        IF v_earn_rule = 'fixed' AND v_fixed_pts IS NOT NULL THEN
                            item_points := v_fixed_pts;
                        ELSIF v_earn_rule = 'percentage' AND v_per_100 IS NOT NULL THEN
                            item_points :=
                                FLOOR(item_row.total_price / 100.0) * v_per_100;
                        ELSE
                            item_points := 0;
                        END IF;
                    ELSE
                        item_points := 0;
                    END IF;
                END;
            ELSE
                item_points := 0;
            END IF;

            earned := earned + item_points;
        END LOOP;

        -- ── Credit points ─────────────────────────────────────────────────────
        IF earned > 0 THEN
            INSERT INTO customer_loyalty
                (customer_id, available_points, lifetime_earned, lifetime_redeemed)
            VALUES
                (NEW.customer_id, earned, earned, 0)
            ON CONFLICT (customer_id) DO UPDATE SET
                available_points = customer_loyalty.available_points + earned,
                lifetime_earned  = customer_loyalty.lifetime_earned  + earned,
                updated_at       = NOW();

            INSERT INTO loyalty_transactions
                (customer_id, booking_id, transaction_type, points, description)
            VALUES
                (NEW.customer_id, NEW.id, 'earn', earned,
                 'Earned for booking #' || LEFT(NEW.id::TEXT, 8));
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
