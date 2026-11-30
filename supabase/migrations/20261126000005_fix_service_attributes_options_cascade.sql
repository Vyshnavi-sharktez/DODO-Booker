-- service_attribute_options.fk_attribute_options_attribute references
-- service_attributes without ON DELETE CASCADE.  When admin_accept_service_request
-- deletes parent service_attributes rows it hits the FK and aborts.
-- Re-add the constraint with CASCADE so deleting an attribute also removes its options.

ALTER TABLE service_attribute_options
  DROP CONSTRAINT IF EXISTS fk_attribute_options_attribute;

ALTER TABLE service_attribute_options
  ADD CONSTRAINT fk_attribute_options_attribute
    FOREIGN KEY (attribute_id)
    REFERENCES service_attributes(id)
    ON DELETE CASCADE;
