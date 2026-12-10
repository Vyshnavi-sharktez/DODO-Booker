-- Fix vendor_catalog_nodes that accidentally have catalog_parent_id set
-- while being root-level custom folders (no DODO-linked children, no active services).
-- These nodes are invisible in the vendor app because the DODO-clone rendering path
-- fails when the catalog tree is unavailable.
UPDATE vendor_catalog_nodes vcn
SET catalog_parent_id = NULL
WHERE vcn.parent_id IS NULL
  AND vcn.catalog_parent_id IS NOT NULL
  AND NOT EXISTS (
    SELECT 1 FROM vendor_catalog_nodes child
    WHERE child.parent_id = vcn.id
  )
  AND NOT EXISTS (
    SELECT 1 FROM vendor_service_requests vsr
    WHERE vsr.vendor_node_id = vcn.id
      AND vsr.status NOT IN ('deleted', 'rejected')
  );
