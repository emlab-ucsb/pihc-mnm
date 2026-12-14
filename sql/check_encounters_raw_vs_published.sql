-- CHECK: raw GFW encounters flagged is_published vs GFW's published encounter events, one month, all vessels
--
-- One-off check (not a pipeline target) for sql/pihcmnm_encounters.sql: does the is_published rule (more than
-- 2 h, median speed under 2 knots, not at (0, 0); pipe-events encounter-events.sql.j2) reproduce the published
-- product table? Counts encounters by is_published (raw side) x found in the product table. Expected: all
-- is_published = TRUE are in the product table and none of the FALSE ones. Mismatches show other filters in
-- the product pipeline (e.g. invalid MMSIs).
-- The product table has two rows per encounter (event_id = encounter_id + '.1' / '.2'): the '.1' side is used.
--
-- Parameters: {date_start}, {date_end} (quoted dates, one month)
WITH
  raw AS (
    SELECT
      encounter_id,
      TIMESTAMP_DIFF(end_time, start_time, SECOND) > 3600 * 2
        AND median_speed_knots < 2
        AND NOT (mean_latitude = 0 AND mean_longitude = 0) AS is_published
    FROM
      `global-fishing-watch.pipe_ais_v5_published.encounters`
    WHERE
      DATE(start_time) BETWEEN {date_start} AND {date_end}
  ),

  published AS (
    SELECT
      LEFT(event_id, LENGTH(event_id) - 2) AS encounter_id
    FROM
      `global-fishing-watch.pipe_ais_v5_published.product_events_encounter`
    WHERE
      DATE(event_start) BETWEEN {date_start} AND {date_end}
      AND ENDS_WITH(event_id, '.1')
  )

SELECT
  r.is_published,
  r.encounter_id IS NOT NULL AS in_raw,
  p.encounter_id IS NOT NULL AS in_product,
  COUNT(*) AS encounters
FROM
  raw r
FULL OUTER JOIN
  published p
USING (encounter_id)
GROUP BY
  1, 2, 3
ORDER BY
  1, 2, 3
