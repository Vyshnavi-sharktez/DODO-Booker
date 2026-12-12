-- ── Part 1: Extend wishlists table for VCS support ───────────────────────────

-- Make service_id nullable (was NOT NULL — required for VCS rows that have no catalog service_id)
ALTER TABLE public.wishlists
  ALTER COLUMN service_id DROP NOT NULL;

-- Add VCS-specific columns
ALTER TABLE public.wishlists
  ADD COLUMN IF NOT EXISTS vcs_service_id  UUID REFERENCES public.vendor_service_requests(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS vendor_id       UUID REFERENCES public.vendors(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS vendor_name     TEXT,
  ADD COLUMN IF NOT EXISTS item_type       TEXT NOT NULL DEFAULT 'catalog'
    CHECK (item_type IN ('catalog', 'vcs'));

-- Partial unique index for VCS items (catalog items use the existing unique constraint)
CREATE UNIQUE INDEX IF NOT EXISTS wishlists_customer_vcs_unique
  ON public.wishlists (customer_id, vcs_service_id)
  WHERE vcs_service_id IS NOT NULL;

-- ── Part 2: Auto-remove triggers ─────────────────────────────────────────────

-- Trigger 1: vendor goes offline → remove all their VCS wishlist items
CREATE OR REPLACE FUNCTION public.trg_remove_wishlist_vendor_offline()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
  IF NEW.is_online = FALSE AND (OLD.is_online IS DISTINCT FROM NEW.is_online) THEN
    DELETE FROM public.wishlists
    WHERE vendor_id = NEW.id AND item_type = 'vcs';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_wishlist_vendor_offline ON public.vendors;
CREATE TRIGGER trg_wishlist_vendor_offline
  AFTER UPDATE OF is_online ON public.vendors
  FOR EACH ROW EXECUTE FUNCTION public.trg_remove_wishlist_vendor_offline();

-- Trigger 2: vendor subscription expires/cancelled → remove their VCS wishlist items
CREATE OR REPLACE FUNCTION public.trg_remove_wishlist_subscription_lapsed()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
  IF NEW.status IN ('expired', 'cancelled', 'inactive')
     AND (OLD.status IS DISTINCT FROM NEW.status) THEN
    DELETE FROM public.wishlists
    WHERE vendor_id = NEW.vendor_id AND item_type = 'vcs';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_wishlist_subscription_lapsed ON public.vendor_subscriptions;
CREATE TRIGGER trg_wishlist_subscription_lapsed
  AFTER UPDATE OF status ON public.vendor_subscriptions
  FOR EACH ROW EXECUTE FUNCTION public.trg_remove_wishlist_subscription_lapsed();

-- Trigger 3: VCS service price changes → remove wishlist items for that service
CREATE OR REPLACE FUNCTION public.trg_remove_wishlist_vcs_price_changed()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
  IF (OLD.price IS DISTINCT FROM NEW.price)
     OR (OLD.active_price IS DISTINCT FROM NEW.active_price) THEN
    DELETE FROM public.wishlists
    WHERE vcs_service_id = NEW.id AND item_type = 'vcs';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_wishlist_vcs_price_changed ON public.vendor_service_requests;
CREATE TRIGGER trg_wishlist_vcs_price_changed
  AFTER UPDATE OF price, active_price ON public.vendor_service_requests
  FOR EACH ROW EXECUTE FUNCTION public.trg_remove_wishlist_vcs_price_changed();
