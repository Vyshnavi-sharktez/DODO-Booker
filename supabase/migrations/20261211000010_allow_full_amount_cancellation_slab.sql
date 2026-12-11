-- Allow -1 as a sentinel value for "Full Amount (no refund)" in cancellation slabs.
-- The old constraint only allowed fee_amount >= 0.

ALTER TABLE cancellation_policy_slabs
  DROP CONSTRAINT IF EXISTS cancellation_policy_slabs_fee_amount_check;

ALTER TABLE cancellation_policy_slabs
  ADD CONSTRAINT cancellation_policy_slabs_fee_amount_check
  CHECK (fee_amount = -1 OR fee_amount >= 0);
