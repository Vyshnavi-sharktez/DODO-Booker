-- Fix VCS category deduplication.
-- The old get_vcs_categories grouped by vendor_categories.id, returning one
-- row per vendor-owned category. This meant "Electrician Services" showed 4
-- cards if 4 vendors offered it. These replacements group by normalised name
-- so each logical category appears exactly once with the total vendor count.
-- get_vcs_vendors is updated to match all vendor_categories with the same name
-- (not just the one ID passed in).

-- ── 1. get_vcs_categories ─────────────────────────────────────────────────────

DROP FUNCTION IF EXISTS get_vcs_categories();

CREATE FUNCTION get_vcs_categories()
RETURNS TABLE (
  id           UUID,
  name         TEXT,
  slug         TEXT,
  icon_key     TEXT,
  image_url    TEXT,
  sort_order   INTEGER,
  vendor_count BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH active_counts AS (
    -- One row per (vendor_category, vendor) with vendor_count per category
    SELECT
      vc.id,
      vc.name,
      vc.icon_url,
      COUNT(DISTINCT vsr.vendor_id) AS vendor_count
    FROM vendor_categories vc
    JOIN vendor_service_requests vsr ON vsr.vendor_category_id = vc.id
    JOIN vendors v                   ON v.id = vsr.vendor_id
    WHERE vsr.request_type = 'new_service'
      AND vsr.status       = 'completed'
      AND vsr.is_active    = true
      AND v.is_active      = true
    GROUP BY vc.id, vc.name, vc.icon_url
  ),
  -- Pick one representative row per normalised name (highest vendor count wins)
  ranked AS (
    SELECT *,
      ROW_NUMBER() OVER (
        PARTITION BY lower(trim(name))
        ORDER BY vendor_count DESC, id ASC
      ) AS rn
    FROM active_counts
  ),
  -- Total distinct vendors per normalised name (sum across vendor_categories)
  totals AS (
    SELECT
      lower(trim(name)) AS norm_name,
      SUM(vendor_count) AS total_vendors
    FROM active_counts
    GROUP BY lower(trim(name))
  )
  SELECT
    r.id,
    r.name,
    NULL::TEXT  AS slug,
    NULL::TEXT  AS icon_key,
    r.icon_url  AS image_url,
    0::INTEGER  AS sort_order,
    t.total_vendors AS vendor_count
  FROM ranked r
  JOIN totals t ON lower(trim(r.name)) = t.norm_name
  WHERE r.rn = 1
  ORDER BY t.total_vendors DESC, r.name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_categories() TO anon, authenticated;

-- ── 2. get_vcs_vendors ────────────────────────────────────────────────────────
-- Now matches ALL vendor_categories whose name equals the representative
-- category's name (case-insensitive), so clicking a grouped card shows every
-- vendor — not just the one whose ID was returned as the representative.

DROP FUNCTION IF EXISTS get_vcs_vendors(UUID, FLOAT8, FLOAT8);

CREATE FUNCTION get_vcs_vendors(
  p_category_id UUID,
  p_lat         FLOAT8 DEFAULT NULL,
  p_lng         FLOAT8 DEFAULT NULL
)
RETURNS TABLE (
  id                UUID,
  business_name     TEXT,
  rating            NUMERIC,
  profile_image_url TEXT,
  is_online         BOOLEAN,
  service_count     BIGINT,
  city              TEXT,
  total_reviews     BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    v.id,
    v.business_name,
    v.rating::NUMERIC                 AS rating,
    v.profile_image_url,
    v.is_online,
    COUNT(DISTINCT vsr.id)            AS service_count,
    v.city,
    (
      SELECT COALESCE(SUM(r.review_count), 0)
      FROM   vendor_service_requests r
      WHERE  r.vendor_id    = v.id
        AND  r.request_type = 'new_service'
        AND  r.status       = 'completed'
        AND  r.is_active    = true
    )::BIGINT                         AS total_reviews
  FROM vendors v
  JOIN vendor_service_requests vsr ON vsr.vendor_id = v.id
  JOIN vendor_categories vc        ON vc.id = vsr.vendor_category_id
  WHERE lower(trim(vc.name)) = (
          SELECT lower(trim(name))
          FROM vendor_categories
          WHERE id = p_category_id
          LIMIT 1
        )
    AND vsr.request_type = 'new_service'
    AND vsr.status       = 'completed'
    AND vsr.is_active    = true
    AND v.is_active      = true
    AND (
      p_lat IS NULL
      OR p_lng IS NULL
      OR EXISTS (
        SELECT 1
        FROM vendor_serving_area_assignments vsaa
        JOIN vendor_serving_areas            vsa ON vsa.id = vsaa.serving_area_id
        WHERE vsaa.vendor_id = v.id
          AND vsa.is_active  = true
          AND (
            2.0 * 6371.0 * asin(sqrt(
              power(sin(radians((vsa.latitude  - p_lat) / 2.0)), 2) +
              cos(radians(p_lat)) * cos(radians(vsa.latitude)) *
              power(sin(radians((vsa.longitude - p_lng) / 2.0)), 2)
            ))
          ) <= vsa.radius_km
      )
    )
  GROUP BY v.id, v.business_name, v.rating, v.profile_image_url,
           v.is_online, v.city
  ORDER BY v.rating DESC NULLS LAST, v.business_name ASC;
$$;

GRANT EXECUTE ON FUNCTION get_vcs_vendors(UUID, FLOAT8, FLOAT8) TO anon, authenticated;
