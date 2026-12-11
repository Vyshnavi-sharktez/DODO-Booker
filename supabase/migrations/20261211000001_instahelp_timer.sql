-- =============================================================================
-- Migration: 20261211000001_instahelp_timer.sql
-- Purpose:
--   Add service_started_at to bookings so the vendor app can resume an
--   InstaHelp/Scheduled/CarWash countdown timer after an app restart.
--   The column is set by the app when status transitions to in_progress.
-- =============================================================================

ALTER TABLE public.bookings
  ADD COLUMN IF NOT EXISTS service_started_at TIMESTAMPTZ;
