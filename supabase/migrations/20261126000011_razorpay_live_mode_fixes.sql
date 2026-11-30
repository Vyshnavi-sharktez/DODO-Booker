-- ─────────────────────────────────────────────────────────────────────────────
-- Migration: 20261126000001_razorpay_live_mode_fixes.sql
--
-- Fixes Razorpay Test vs Live mode separation and payment attempt lifecycle:
--   1. Adds test_public_key and live_public_key to payment_gateway_configs,
--      backfills from existing public_key, and keeps public_key synced with
--      the active mode via trigger for backward compatibility.
--   2. Updates gateway_secret_is_set so mode-specific secrets
--      (test_key_secret, live_key_secret, test_webhook_secret,
--      live_webhook_secret) never return secret values and never falsely
--      report Live secrets as configured when only legacy Test secrets exist.
--   3. Adds gateway_mode ('test' | 'live') to booking_payments,
--      vendor_wallet_topup_attempts, and vendor_subscription_payments so
--      orders created in one mode are never reused or verified with another
--      mode's credentials.
--   4. Updates admin_begin_razorpay_refund_processing to include gateway_mode
--      from booking_payments so refunds use the matching mode's credentials.
--   5. Cancels stale (> 30 min) pending vendor_wallet_topup_attempts so
--      abandoned test-mode orders cannot block live top-ups.
--   6. Adds cancel_abandoned_vendor_wallet_topup RPC so the Vendor App can
--      immediately cancel a pending top-up attempt when the Razorpay sheet is
--      dismissed or errors out client-side.
-- ─────────────────────────────────────────────────────────────────────────────

-- ── 1. Separate Test and Live public keys on payment_gateway_configs ─────────

ALTER TABLE public.payment_gateway_configs
  ADD COLUMN IF NOT EXISTS test_public_key TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS live_public_key TEXT NOT NULL DEFAULT '';

-- Backfill test_public_key and live_public_key from existing public_key based
-- on Razorpay key prefix (or current mode if non-standard prefix).
UPDATE public.payment_gateway_configs
SET
  test_public_key = CASE
    WHEN test_public_key <> '' THEN test_public_key
    WHEN public_key LIKE 'rzp_test_%' THEN public_key
    WHEN mode = 'test' AND public_key NOT LIKE 'rzp_live_%' THEN public_key
    ELSE test_public_key
  END,
  live_public_key = CASE
    WHEN live_public_key <> '' THEN live_public_key
    WHEN public_key LIKE 'rzp_live_%' THEN public_key
    WHEN mode = 'live' AND public_key NOT LIKE 'rzp_test_%' THEN public_key
    ELSE live_public_key
  END
WHERE gateway = 'razorpay';

-- Keep public_key automatically synced with the active mode's key for backward
-- compatibility with any reader that still inspects public_key.
CREATE OR REPLACE FUNCTION public.fn_sync_payment_gateway_public_key()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.gateway = 'razorpay' THEN
    -- If a caller only wrote public_key, populate the matching mode key slot.
    IF COALESCE(NEW.test_public_key, '') = '' AND COALESCE(NEW.public_key, '') LIKE 'rzp_test_%' THEN
      NEW.test_public_key := NEW.public_key;
    END IF;
    IF COALESCE(NEW.live_public_key, '') = '' AND COALESCE(NEW.public_key, '') LIKE 'rzp_live_%' THEN
      NEW.live_public_key := NEW.public_key;
    END IF;

    -- Authoritative sync: public_key reflects the active mode's public key.
    IF NEW.mode = 'live' THEN
      NEW.public_key := COALESCE(NEW.live_public_key, '');
    ELSE
      NEW.public_key := COALESCE(NEW.test_public_key, '');
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_payment_gateway_public_key ON public.payment_gateway_configs;
CREATE TRIGGER trg_sync_payment_gateway_public_key
  BEFORE INSERT OR UPDATE ON public.payment_gateway_configs
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_sync_payment_gateway_public_key();

-- Trigger a sync pass on the existing razorpay row.
UPDATE public.payment_gateway_configs
SET updated_at = now()
WHERE gateway = 'razorpay';

-- ── 2. Update gateway_secret_is_set (boolean only; never returns secret) ─────

CREATE OR REPLACE FUNCTION public.gateway_secret_is_set(
  p_gateway     TEXT,
  p_secret_name TEXT
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_legacy_name TEXT;
BEGIN
  -- 1. Direct match on the requested secret_name (e.g. test_key_secret, live_key_secret).
  IF EXISTS (
    SELECT 1
    FROM public.payment_gateway_secrets
    WHERE gateway         = p_gateway
      AND secret_name     = p_secret_name
      AND vault_secret_id IS NOT NULL
  ) THEN
    RETURN TRUE;
  END IF;

  -- 2. Backward-compatible fallback for Test mode only:
  --    If test_key_secret / test_webhook_secret has not been saved under the new
  --    name yet, check if legacy key_secret / webhook_secret exists while a
  --    test public key (rzp_test_...) is present.
  --    Live mode (live_key_secret / live_webhook_secret) intentionally requires
  --    an explicit save under the live_* secret name so a pre-existing Test
  --    secret never falsely displays as "Configured" in Live mode.
  IF p_gateway = 'razorpay' AND p_secret_name IN ('test_key_secret', 'test_webhook_secret') THEN
    v_legacy_name := substr(p_secret_name, 6); -- strips 'test_'
    RETURN EXISTS (
      SELECT 1
      FROM public.payment_gateway_secrets pgs
      JOIN public.payment_gateway_configs pgc ON pgc.gateway = pgs.gateway
      WHERE pgs.gateway         = 'razorpay'
        AND pgs.secret_name     = v_legacy_name
        AND pgs.vault_secret_id IS NOT NULL
        AND pgc.test_public_key LIKE 'rzp_test_%'
    );
  END IF;

  RETURN FALSE;
END;
$$;

GRANT EXECUTE ON FUNCTION public.gateway_secret_is_set(TEXT, TEXT) TO authenticated;

-- ── 3. Track gateway_mode ('test' | 'live') on payment attempt tables ────────

ALTER TABLE public.booking_payments
  ADD COLUMN IF NOT EXISTS gateway_mode TEXT
    CHECK (gateway_mode IN ('test', 'live'));

ALTER TABLE public.vendor_wallet_topup_attempts
  ADD COLUMN IF NOT EXISTS gateway_mode TEXT
    CHECK (gateway_mode IN ('test', 'live'));

ALTER TABLE public.vendor_subscription_payments
  ADD COLUMN IF NOT EXISTS gateway_mode TEXT
    CHECK (gateway_mode IN ('test', 'live'));

-- ── 4. Include gateway_mode in admin_begin_razorpay_refund_processing ────────

CREATE OR REPLACE FUNCTION public.admin_begin_razorpay_refund_processing(
  p_transaction_id UUID
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_txn_status         TEXT;
  v_txn_gateway        TEXT;
  v_refund_request_id  UUID;
  v_amount             NUMERIC;
  v_payment_id         UUID;
  v_gateway_payment_id TEXT;
  v_gateway_mode       TEXT;
BEGIN
  PERFORM fn_assert_active_admin();

  SELECT rt.status, rt.gateway, rt.refund_request_id, rt.amount
    INTO v_txn_status, v_txn_gateway, v_refund_request_id, v_amount
    FROM refund_transactions rt
   WHERE rt.id = p_transaction_id
     FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Refund transaction % not found', p_transaction_id
      USING ERRCODE = 'P0002';
  END IF;

  IF v_txn_gateway <> 'razorpay' THEN
    RAISE EXCEPTION
      'Transaction % uses gateway "%" — only razorpay transactions can be '
      'processed via this function.',
      p_transaction_id, v_txn_gateway
      USING ERRCODE = 'P0001';
  END IF;

  IF v_txn_status = 'processing' THEN
    RAISE EXCEPTION
      'Transaction % is already in processing state. A Razorpay API call may '
      'be in-flight. Check the Razorpay dashboard and mark the transaction '
      'complete or failed manually.',
      p_transaction_id
      USING ERRCODE = 'P0001';
  END IF;

  IF v_txn_status <> 'pending' THEN
    RAISE EXCEPTION
      'Cannot begin Razorpay processing from status "%". '
      'Only pending transactions can be processed.',
      v_txn_status
      USING ERRCODE = 'P0001';
  END IF;

  SELECT rr.payment_id
    INTO v_payment_id
    FROM refund_requests rr
   WHERE rr.id = v_refund_request_id;

  IF v_payment_id IS NULL THEN
    RAISE EXCEPTION
      'Refund request % has no associated booking_payments row. '
      'Cannot initiate a Razorpay refund without an original online payment.',
      v_refund_request_id
      USING ERRCODE = 'P0001';
  END IF;

  SELECT bp.gateway_payment_id, bp.gateway_mode
    INTO v_gateway_payment_id, v_gateway_mode
    FROM booking_payments bp
   WHERE bp.id = v_payment_id;

  IF v_gateway_payment_id IS NULL THEN
    RAISE EXCEPTION
      'booking_payments row % has no gateway_payment_id. '
      'The original payment may not have been captured by Razorpay yet.',
      v_payment_id
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE refund_transactions
     SET status     = 'processing',
         updated_at = now()
   WHERE id = p_transaction_id;

  RETURN jsonb_build_object(
    'transaction_id',     p_transaction_id,
    'refund_request_id',  v_refund_request_id,
    'amount_paise',       (ROUND(v_amount * 100))::BIGINT,
    'gateway_payment_id', v_gateway_payment_id,
    'gateway_mode',       v_gateway_mode
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_begin_razorpay_refund_processing(UUID)
  TO authenticated;

-- ── 5. Clean up stale abandoned vendor_wallet_topup_attempts (> 30 min) ──────

UPDATE public.vendor_wallet_topup_attempts
SET
  status         = 'cancelled',
  failure_reason = COALESCE(failure_reason, 'Expired stale pending attempt'),
  updated_at     = now()
WHERE status = 'pending'
  AND created_at < now() - INTERVAL '30 minutes';

-- ── 6. Client-callable RPC to cancel an abandoned wallet top-up attempt ──────

CREATE OR REPLACE FUNCTION public.cancel_abandoned_vendor_wallet_topup(
  p_topup_attempt_id UUID,
  p_vendor_id        UUID,
  p_reason           TEXT DEFAULT 'Payment cancelled by vendor'
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_attempt public.vendor_wallet_topup_attempts%ROWTYPE;
BEGIN
  SELECT * INTO v_attempt
  FROM public.vendor_wallet_topup_attempts
  WHERE id = p_topup_attempt_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN 'not_found';
  END IF;

  IF v_attempt.vendor_id <> p_vendor_id THEN
    RAISE EXCEPTION 'vendor_id mismatch for attempt %', p_topup_attempt_id
      USING ERRCODE = '22000';
  END IF;

  -- Never revert a completed top-up.
  IF v_attempt.status = 'success' THEN
    RETURN 'already_complete';
  END IF;

  IF v_attempt.status IN ('failed', 'cancelled') THEN
    RETURN 'already_closed';
  END IF;

  UPDATE public.vendor_wallet_topup_attempts
  SET
    status         = 'cancelled',
    failure_reason = COALESCE(NULLIF(TRIM(p_reason), ''), 'Payment cancelled by vendor'),
    updated_at     = now()
  WHERE id = p_topup_attempt_id;

  RETURN 'cancelled';
END;
$$;

GRANT EXECUTE ON FUNCTION public.cancel_abandoned_vendor_wallet_topup(UUID, UUID, TEXT)
  TO anon, authenticated, service_role;
