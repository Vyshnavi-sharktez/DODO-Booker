-- Migration: 20261126000002_restore_corrupted_scheduling_configs.sql
--
-- upsertMaxBookingsConfig (vendor_app) previously overwrote the entire
-- catalog_node_configs scheduling row with {working_days: [], slots: []}
-- every time a vendor edited their service, destroying approved slot data.
--
-- This migration restores corrupted rows from the most recently accepted
-- config_change request per VCS service.  Only rows where BOTH working_days
-- and slots are empty arrays are considered corrupted (the signature of
-- upsertMaxBookingsConfig) — legitimate calendar-override or empty configs
-- are not touched.
--
-- The upsertMaxBookingsConfig code has been fixed to merge-update instead of
-- replace, so this is a one-time data repair.

WITH latest_accepted AS (
  SELECT DISTINCT ON (vsr.parent_request_id)
    vsr.parent_request_id                 AS custom_service_id,
    (vsr.request_data -> 'config')        AS restored_config
  FROM vendor_service_requests vsr
  WHERE vsr.request_type    = 'config_change'
    AND vsr.status          = 'completed'
    AND (vsr.request_data ->> 'module') = 'scheduling'
    AND vsr.parent_request_id IS NOT NULL
    AND (vsr.request_data -> 'config' -> 'working_days') IS NOT NULL
    AND jsonb_array_length(vsr.request_data -> 'config' -> 'working_days') > 0
  ORDER BY vsr.parent_request_id, vsr.updated_at DESC
)
UPDATE catalog_node_configs cnc
SET
  config     = las.restored_config,
  is_enabled = true,
  updated_at = NOW()
FROM latest_accepted las
WHERE cnc.custom_service_id = las.custom_service_id
  AND cnc.module            = 'scheduling'
  AND cnc.config -> 'working_days' = '[]'::jsonb
  AND cnc.config -> 'slots'        = '[]'::jsonb;
