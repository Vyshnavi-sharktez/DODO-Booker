-- ── VCS Online Payment Toggle ─────────────────────────────────────────────────
--
-- Adds a platform-level toggle (vcs_online_payment_enabled) that controls
-- whether online payment is offered for Vendor Catalog Service bookings.
--
-- Changes:
--   1. Seed default setting  (true = enabled, matches current behaviour)
--   2. Replace validate_catalog_vendor_for_booking to enforce the flag before
--      any VCS booking is committed to the database.
-- ─────────────────────────────────────────────────────────────────────────────

-- ── 1. Seed default ───────────────────────────────────────────────────────────

INSERT INTO public.settings (setting_key, setting_value)
VALUES ('vcs_online_payment_enabled', 'true')
ON CONFLICT (setting_key) DO NOTHING;

-- ── 2. validate_catalog_vendor_for_booking ────────────────────────────────────
-- Pre-flight RPC called by the customer app before creating a VCS booking.
-- Adds an online-payment-disabled guard before the existing COD / subscription
-- checks so the backend rejects attempts to bypass the UI restriction.

CREATE OR REPLACE FUNCTION public.validate_catalog_vendor_for_booking(
  p_vendor_id      UUID,
  p_payment_method TEXT DEFAULT 'cash'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_vendor              RECORD;
  v_is_cod              BOOLEAN;
  v_cod_eligible        BOOLEAN;
  v_sub_enabled         BOOLEAN;
  v_has_any_active_sub  BOOLEAN;
  v_has_allowed_sub     BOOLEAN;
  v_vcs_online_enabled  BOOLEAN;
BEGIN
  -- ── Vendor existence / active check ────────────────────────────────────────
  SELECT id, is_active, business_name
  INTO v_vendor
  FROM public.vendors
  WHERE id = p_vendor_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'valid',   false,
      'reason',  'vendor_not_found',
      'message', 'Service provider not found.'
    );
  END IF;

  IF NOT v_vendor.is_active THEN
    RETURN jsonb_build_object(
      'valid',   false,
      'reason',  'vendor_inactive',
      'message', 'This service provider is no longer available.'
    );
  END IF;

  -- ── VCS online-payment restriction ─────────────────────────────────────────
  -- Reject online-payment attempts when the platform toggle is disabled.
  IF LOWER(COALESCE(p_payment_method, '')) = 'online' THEN
    SELECT COALESCE(setting_value, 'true') <> 'false'
    INTO   v_vcs_online_enabled
    FROM   public.settings
    WHERE  setting_key = 'vcs_online_payment_enabled';

    -- Default TRUE if the row doesn't exist yet
    v_vcs_online_enabled := COALESCE(v_vcs_online_enabled, TRUE);

    IF NOT v_vcs_online_enabled THEN
      RETURN jsonb_build_object(
        'valid',   false,
        'reason',  'vcs_online_payment_disabled',
        'message', 'Online payment is currently unavailable for this service. Please pay with cash.'
      );
    END IF;
  END IF;

  -- ── COD eligibility ─────────────────────────────────────────────────────────
  v_is_cod := LOWER(COALESCE(p_payment_method, '')) IN ('cash', 'cod');
  IF v_is_cod THEN
    v_cod_eligible := public.check_vendor_cod_eligibility(p_vendor_id);
    IF NOT v_cod_eligible THEN
      RETURN jsonb_build_object(
        'valid',   false,
        'reason',  'cod_ineligible',
        'message', 'This service provider does not support cash payment. Please pay online.'
      );
    END IF;
  END IF;

  -- ── Subscription assignment permission ─────────────────────────────────────
  SELECT COALESCE(setting_value = 'true', false)
  INTO   v_sub_enabled
  FROM   public.settings
  WHERE  setting_key = 'subscription_enabled';

  IF v_sub_enabled THEN
    SELECT EXISTS(
      SELECT 1
      FROM public.vendor_subscriptions
      WHERE vendor_id      = p_vendor_id
        AND status         = 'active'
        AND expiry_date    > now()
        AND catalog_node_id IS NULL
    ) INTO v_has_any_active_sub;

    IF v_has_any_active_sub THEN
      SELECT EXISTS(
        SELECT 1
        FROM public.vendor_subscriptions  vs
        JOIN public.subscription_plans    sp ON sp.id = vs.plan_id
        WHERE vs.vendor_id       = p_vendor_id
          AND vs.status          = 'active'
          AND vs.expiry_date     > now()
          AND vs.catalog_node_id IS NULL
          AND (
                (sp.permissions->>'allow_booking_assignment')::BOOLEAN = true
             OR (sp.permissions->>'allow_assignment')::BOOLEAN          = true
          )
      ) INTO v_has_allowed_sub;

      IF NOT v_has_allowed_sub THEN
        RETURN jsonb_build_object(
          'valid',   false,
          'reason',  'subscription_ineligible',
          'message', 'This service provider is currently unavailable for new bookings.'
        );
      END IF;
    END IF;
  END IF;

  RETURN jsonb_build_object('valid', true);
END;
$$;

GRANT EXECUTE ON FUNCTION public.validate_catalog_vendor_for_booking(UUID, TEXT)
  TO anon, authenticated;
