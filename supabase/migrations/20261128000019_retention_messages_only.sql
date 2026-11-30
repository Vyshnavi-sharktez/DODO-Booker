-- Purge only request message rows (price_change, slot_config, etc.).
-- new_service rows are the actual service — never deleted by retention.

CREATE OR REPLACE FUNCTION fn_purge_old_service_requests()
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_hours   INT;
  v_cutoff  TIMESTAMPTZ;
  v_del_cnt INT := 0;
BEGIN
  SELECT COALESCE(NULLIF(TRIM(setting_value), ''), '720')::INT
  INTO   v_hours
  FROM   settings
  WHERE  setting_key = 'service_request_retention_hours';

  v_hours  := COALESCE(v_hours, 720);
  v_cutoff := NOW() - (v_hours || ' hours')::INTERVAL;

  DELETE FROM vendor_service_requests
  WHERE  request_type != 'new_service'
    AND  status IN ('rejected', 'deleted', 'completed')
    AND  updated_at < v_cutoff;
  GET DIAGNOSTICS v_del_cnt = ROW_COUNT;

  RAISE LOG '[DODO][Retention] Purged % service request message rows older than % hours (cutoff=%)',
    v_del_cnt, v_hours, v_cutoff;
END;
$func$;

CREATE OR REPLACE FUNCTION admin_trigger_service_request_purge()
RETURNS JSON
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_hours   INT;
  v_cutoff  TIMESTAMPTZ;
  v_del_cnt INT := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT COALESCE(NULLIF(TRIM(setting_value), ''), '720')::INT
  INTO   v_hours
  FROM   settings
  WHERE  setting_key = 'service_request_retention_hours';

  v_hours  := COALESCE(v_hours, 720);
  v_cutoff := NOW() - (v_hours || ' hours')::INTERVAL;

  DELETE FROM vendor_service_requests
  WHERE  request_type != 'new_service'
    AND  status IN ('rejected', 'deleted', 'completed')
    AND  updated_at < v_cutoff;
  GET DIAGNOSTICS v_del_cnt = ROW_COUNT;

  RETURN json_build_object(
    'service_requests_deleted', v_del_cnt,
    'retention_hours',          v_hours,
    'cutoff',                   v_cutoff
  );
END;
$$;
