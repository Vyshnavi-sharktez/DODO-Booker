-- vcs_tax_settings: independent tax configuration for Vendor Catalog Services (VCS).
-- VCS orders never fall back to tax_settings (DODO Catalog).
-- An empty table (no rows) or is_enabled = false means no tax on VCS orders.
--
-- Intentionally simpler than tax_settings:
--   • No apply_on_* columns — VCS tax always applies to the service charge when enabled.
--   • Defaults to is_enabled = false, tax_value = 0 (no VCS tax out of the box).

CREATE TABLE IF NOT EXISTS public.vcs_tax_settings (
  id                 UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  is_enabled         BOOLEAN       NOT NULL DEFAULT false,
  tax_name           TEXT          NOT NULL DEFAULT 'GST',
  tax_type           TEXT          NOT NULL DEFAULT 'percentage'
                                   CHECK (tax_type IN ('percentage', 'fixed')),
  tax_value          NUMERIC(10,4) NOT NULL DEFAULT 0,
  display_separately BOOLEAN       NOT NULL DEFAULT true,
  created_at         TIMESTAMPTZ   NOT NULL DEFAULT now(),
  updated_at         TIMESTAMPTZ   NOT NULL DEFAULT now()
);

-- ── RLS ───────────────────────────────────────────────────────────────────────

ALTER TABLE public.vcs_tax_settings ENABLE ROW LEVEL SECURITY;

-- Admin full CRUD (mirrors tax_settings policies).
CREATE POLICY "authenticated_all" ON public.vcs_tax_settings
  FOR ALL TO authenticated USING (true) WITH CHECK (true);

-- Customer app reads before or without auth.
CREATE POLICY "anon_read" ON public.vcs_tax_settings
  FOR SELECT TO anon USING (true);

-- No seed row — empty table means no VCS tax by default.
