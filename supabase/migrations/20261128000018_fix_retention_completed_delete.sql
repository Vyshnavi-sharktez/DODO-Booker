-- CRITICAL FIX: Migration 000011 set status != 'pending' which deletes
-- completed (live) vendor services. Restore the correct terminal-status-only
-- guard so live services (status='completed') are never purged.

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

  -- Only delete terminal rows. 'completed' = live service — never touched.
  DELETE FROM vendor_service_requests
  WHERE  status IN ('rejected', 'deleted', 'pending_deletion')
    AND  updated_at < v_cutoff;
  GET DIAGNOSTICS v_del_cnt = ROW_COUNT;

  RAISE LOG '[DODO][Retention] Purged % service request rows older than % hours (cutoff=%)',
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
  WHERE  status IN ('rejected', 'deleted', 'pending_deletion')
    AND  updated_at < v_cutoff;
  GET DIAGNOSTICS v_del_cnt = ROW_COUNT;

  RAISE LOG '[DODO][Retention] Admin manual purge: deleted % service request rows (cutoff=%, hours=%)',
    v_del_cnt, v_cutoff, v_hours;

  RETURN json_build_object(
    'service_requests_deleted', v_del_cnt,
    'retention_hours',          v_hours,
    'cutoff',                   v_cutoff
  );
END;
$$;
