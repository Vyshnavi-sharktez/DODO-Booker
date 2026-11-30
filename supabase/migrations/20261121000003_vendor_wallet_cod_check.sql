-- RPC: get_vendor_wallet_cod_allowed
-- Returns TRUE when the vendor's wallet balance meets the minimum required for
-- COD bookings; FALSE when it is below the threshold.
-- Customer-facing: used to decide whether to show the Cash option at checkout.

CREATE OR REPLACE FUNCTION public.get_vendor_wallet_cod_allowed(p_vendor_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    COALESCE(
      (SELECT wallet_balance FROM public.vendors WHERE id = p_vendor_id),
      0
    ) >= COALESCE(
      NULLIF(
        TRIM(COALESCE(
          (SELECT setting_value FROM public.settings
           WHERE setting_key = 'wallet_minimum_balance'),
          '0'
        )),
        ''
      ),
      '0'
    )::NUMERIC;
$$;

GRANT EXECUTE ON FUNCTION public.get_vendor_wallet_cod_allowed(UUID)
  TO anon, authenticated;
