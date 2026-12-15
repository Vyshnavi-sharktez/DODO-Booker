-- ── VCS InstaHelp Online Payment Toggle ────────────────────────────────────────
--
-- Adds a platform-level toggle (vcs_instahelp_online_payment_enabled) that
-- controls whether online payment is offered for VCS InstaHelp service orders.
--
-- Changes:
--   1. Seed default setting  (true = enabled, matches current behaviour)
-- ─────────────────────────────────────────────────────────────────────────────

INSERT INTO public.settings (setting_key, setting_value)
VALUES ('vcs_instahelp_online_payment_enabled', 'true')
ON CONFLICT (setting_key) DO NOTHING;
