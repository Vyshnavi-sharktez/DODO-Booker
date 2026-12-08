-- Extend commission_rules to support a separate VCS global rule.
-- rule_type 'vcs_global' is treated like 'global' but only for VCS orders.

ALTER TABLE commission_rules
  DROP CONSTRAINT IF EXISTS commission_rules_rule_type_check;

ALTER TABLE commission_rules
  ADD CONSTRAINT commission_rules_rule_type_check
  CHECK (rule_type IN ('global', 'category', 'vendor', 'vcs_global'));

-- Seed default VCS global rule: 0% (disabled) so VCS commission is opt-in.
INSERT INTO commission_rules (rule_type, target_id, commission_type, commission_value, is_enabled, notes)
VALUES ('vcs_global', NULL, 'percentage', 0.0, false, 'Default VCS platform commission')
ON CONFLICT DO NOTHING;
