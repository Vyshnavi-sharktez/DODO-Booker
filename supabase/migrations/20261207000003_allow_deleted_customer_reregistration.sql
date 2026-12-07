-- Allow deleted customers to re-register as new customers.
--
-- Previously admin_delete_customer blocked deletion whenever a customer had
-- ANY booking or refund record. This was too strict — it prevented deletion
-- of customers with only completed/cancelled history.
--
-- New behaviour (mirrors vendor app pattern):
--   • Block deletion only if ACTIVE items exist (unresolved bookings or refunds).
--   • Allow deletion when only historical (completed/cancelled) records exist.
--   • bookings.customer_id      → ON DELETE SET NULL  (history preserved, unlinked)
--   • refund_requests.customer_id → ON DELETE SET NULL  (same)
--   • When the deleted customer logs in again via OTP, ensure_customer_linked
--     creates a fresh customers row → they start as a brand-new customer.
--
-- Active bookings:  status NOT IN ('completed', 'cancelled')
-- Active refunds:   status NOT IN ('rejected', 'completed', 'closed')

-- ── 1. bookings.customer_id: SET NULL on customer delete ─────────────────────
DO $$
DECLARE v_c TEXT;
BEGIN
  SELECT tc.constraint_name INTO v_c
  FROM information_schema.table_constraints tc
  JOIN information_schema.key_column_usage kcu
    ON tc.constraint_name = kcu.constraint_name
   AND tc.table_schema    = kcu.table_schema
  WHERE tc.table_schema    = 'public'
    AND tc.table_name      = 'bookings'
    AND kcu.column_name    = 'customer_id'
    AND tc.constraint_type = 'FOREIGN KEY'
  LIMIT 1;

  IF v_c IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.bookings DROP CONSTRAINT %I', v_c);
  END IF;
END;
$$;

ALTER TABLE public.bookings
  ADD CONSTRAINT bookings_customer_id_fkey
  FOREIGN KEY (customer_id) REFERENCES public.customers(id) ON DELETE SET NULL;

-- ── 2. refund_requests.customer_id: SET NULL on customer delete ───────────────
DO $$
DECLARE v_c TEXT;
BEGIN
  SELECT tc.constraint_name INTO v_c
  FROM information_schema.table_constraints tc
  JOIN information_schema.key_column_usage kcu
    ON tc.constraint_name = kcu.constraint_name
   AND tc.table_schema    = kcu.table_schema
  WHERE tc.table_schema    = 'public'
    AND tc.table_name      = 'refund_requests'
    AND kcu.column_name    = 'customer_id'
    AND tc.constraint_type = 'FOREIGN KEY'
  LIMIT 1;

  IF v_c IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.refund_requests DROP CONSTRAINT %I', v_c);
  END IF;
END;
$$;

ALTER TABLE public.refund_requests
  ADD CONSTRAINT refund_requests_customer_id_fkey
  FOREIGN KEY (customer_id) REFERENCES public.customers(id) ON DELETE SET NULL;

-- ── 3. Rewrite admin_delete_customer with active-item guards only ─────────────
DROP FUNCTION IF EXISTS public.admin_delete_customer(UUID);

CREATE OR REPLACE FUNCTION public.admin_delete_customer(p_customer_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count INTEGER;
BEGIN
  PERFORM fn_assert_active_admin();

  -- Block if any booking is still active (not yet completed or cancelled).
  -- Completed/cancelled bookings are historical and are fine to unlink via SET NULL.
  SELECT COUNT(*) INTO v_count
  FROM bookings
  WHERE customer_id = p_customer_id
    AND status NOT IN ('completed', 'cancelled');

  IF v_count > 0 THEN
    RAISE EXCEPTION 'ACTIVE_BOOKINGS'
      USING DETAIL = v_count || ' active booking(s) must be completed or cancelled before this customer can be deleted.';
  END IF;

  -- Block if any refund request is still open (not yet resolved).
  SELECT COUNT(*) INTO v_count
  FROM refund_requests
  WHERE customer_id = p_customer_id
    AND status NOT IN ('rejected', 'completed', 'closed');

  IF v_count > 0 THEN
    RAISE EXCEPTION 'ACTIVE_REFUNDS'
      USING DETAIL = v_count || ' pending refund request(s) must be resolved before this customer can be deleted.';
  END IF;

  -- Clean up non-cascading records
  DELETE FROM notifications
  WHERE user_type = 'customer' AND user_id = p_customer_id;

  DELETE FROM customer_questions WHERE customer_id = p_customer_id;

  -- Delete the customer row.
  -- bookings.customer_id and refund_requests.customer_id → SET NULL (history preserved).
  -- cart_items, customer_addresses, wishlists, customer_loyalty,
  -- loyalty_transactions, support_conversations, amc_contracts → CASCADE.
  DELETE FROM customers WHERE id = p_customer_id;

  RETURN jsonb_build_object('success', true, 'customer_id', p_customer_id);
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_delete_customer(UUID) TO authenticated;
