-- Search analytics — track customer search queries to power trending searches
-- ─────────────────────────────────────────────────────────────────────────────
-- Records what customers type in the search bar (when they select a result).
-- get_trending_searches() surfaces the top N terms from the last N days.
-- ─────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS search_analytics (
  id          uuid        DEFAULT gen_random_uuid() PRIMARY KEY,
  query       text        NOT NULL,
  searched_at timestamptz DEFAULT now()
);

ALTER TABLE search_analytics ENABLE ROW LEVEL SECURITY;

-- Anyone (including anon) can insert search events.
CREATE POLICY "Anyone can record searches"
  ON search_analytics FOR INSERT
  WITH CHECK (true);

-- Only service role reads (via SECURITY DEFINER RPC below).
CREATE POLICY "No direct reads"
  ON search_analytics FOR SELECT
  USING (false);

-- ── RPCs ──────────────────────────────────────────────────────────────────────

-- Record a search query (called from client on result selection).
CREATE OR REPLACE FUNCTION record_search_query(p_query text)
RETURNS void
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
  INSERT INTO search_analytics (query)
  SELECT lower(trim(p_query))
  WHERE  length(trim(p_query)) >= 2;
$$;

-- Return the top N most searched terms in the last p_days days.
CREATE OR REPLACE FUNCTION get_trending_searches(
  p_limit int DEFAULT 8,
  p_days  int DEFAULT 30
)
RETURNS TABLE (query text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT lower(trim(sa.query)) AS query
  FROM   search_analytics sa
  WHERE  sa.searched_at > now() - (p_days || ' days')::interval
    AND  length(trim(sa.query)) >= 2
  GROUP  BY lower(trim(sa.query))
  ORDER  BY count(*) DESC
  LIMIT  p_limit;
$$;
