-- Add is_free flag to subscription_plans.
-- When true, the vendor can subscribe without any payment (amount treated as ₹0).
ALTER TABLE subscription_plans
  ADD COLUMN IF NOT EXISTS is_free BOOLEAN NOT NULL DEFAULT FALSE;
