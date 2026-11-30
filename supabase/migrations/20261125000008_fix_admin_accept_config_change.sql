-- Migration: 20261125000008_fix_admin_accept_config_change.sql
--
-- Fixes admin_accept_config_change RPC: the original used
-- ON CONFLICT ON CONSTRAINT uidx_catalog_node_configs_custom_service_module
-- but that is a partial unique INDEX, not a named CONSTRAINT — PostgreSQL
-- raises 42704 (undefined_object) at runtime. Use column-list conflict target instead.

CREATE OR REPLACE FUNCTION public.admin_accept_config_change(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_req    vendor_service_requests%ROWTYPE;
  v_data   JSONB;
  v_module TEXT;
  v_config JSONB;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM admin_users
    WHERE auth_user_id = auth.uid() AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Unauthorized: caller is not an active admin'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM vendor_service_requests
  WHERE id = p_request_id
    AND request_type = 'config_change'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'config_change request not found: %', p_request_id;
  END IF;

  v_data   := COALESCE(v_req.request_data, '{}'::JSONB);
  v_module := v_data ->>'module';
  v_config := v_data ->'config';

  IF v_module IS NULL OR v_req.parent_request_id IS NULL THEN
    RAISE EXCEPTION 'Malformed config_change request: missing module or parent_request_id';
  END IF;

  INSERT INTO catalog_node_configs (module, custom_service_id, config, is_enabled)
  VALUES (v_module, v_req.parent_request_id, v_config, true)
  ON CONFLICT (custom_service_id, module) WHERE custom_service_id IS NOT NULL
  DO UPDATE SET config = EXCLUDED.config, is_enabled = true;

  UPDATE vendor_service_requests
    SET status = 'completed', updated_at = NOW()
  WHERE id = p_request_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_accept_config_change(UUID) TO authenticated;
