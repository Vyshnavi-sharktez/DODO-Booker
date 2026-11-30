-- Add vcs_amc_plan_edit and vcs_amc_plan_delete to the vsr_request_type_check constraint.

ALTER TABLE vendor_service_requests
  DROP CONSTRAINT IF EXISTS vsr_request_type_check;

ALTER TABLE vendor_service_requests
  ADD CONSTRAINT vsr_request_type_check CHECK (
    request_type IN (
      'new_service', 'price_change', 'delete_service', 'edit_service',
      'slot_config',
      'config_change',
      'disable_request',
      'calendar_override',
      'instahelp_new_duration', 'instahelp_edit_duration', 'instahelp_delete_duration',
      'instahelp_new_activity', 'instahelp_edit_activity', 'instahelp_delete_activity',
      'instahelp_slot_config', 'instahelp_delete_slot_config', 'instahelp_financial_config',
      'vcs_amc_plan_new', 'vcs_amc_plan_edit', 'vcs_amc_plan_delete'
    )
  );
