-- Allow anonymous (unauthenticated) customers to fetch the DODO catalog tree.
-- Without this, vcsCatalogTreeProvider in the customer app fails for logged-out
-- users, causing DODO-linked vendor nodes to have no ancestor path and appear
-- as standalone top-level entries instead of under their DODO catalog parent.

GRANT EXECUTE ON FUNCTION get_catalog_tree_for_vendor() TO anon;
