-- REPORT: distinct US vessels with apparent fishing per 0.1 deg cell around each monument unit, January 2015 -
-- September 2026, for the unit maps of the overview section (pipeline 02)
--
-- Same fishing positions as the effort grid (sql/pihcmnm_effort_grid.sql: US flag, nnet_score >
-- {fishing_score_threshold}), within the map extent of any monument unit ({extents_sql}, built in R from the
-- figure extents), per 0.1 deg cell (lower-left corner, rounded as in sql/pihcmnm_effort_grid.sql), all years
-- together. vessels = distinct MMSIs (ssvid) with at least one fishing position in the cell over the whole period.
-- No hours column: the hours maps use the effort grid, and reading `hours` adds ~7.6 GB to the scan (37.9 GB without).
-- Parameters: {bq_project}, {bq_dataset}, {ais_messages_table}, {fishing_score_threshold}, {pixel_size},
-- {extents_sql}
CREATE TEMP FUNCTION
  pixel_size() AS ({pixel_size});

WITH
  extents AS (
    SELECT * FROM UNNEST({extents_sql})
  )

SELECT
  ROUND(FLOOR(ROUND(lon / pixel_size(), 6)) * pixel_size(), 6) AS lon_bin,
  ROUND(FLOOR(ROUND(lat / pixel_size(), 6)) * pixel_size(), 6) AS lat_bin,
  COUNT(DISTINCT ssvid) AS vessels
FROM
  `{bq_project}.{bq_dataset}.{ais_messages_table}` m
WHERE
  flag = 'USA'
  AND nnet_score > {fishing_score_threshold}
  AND EXISTS (
    SELECT 1 FROM extents e
    WHERE m.lon BETWEEN e.xmin AND e.xmax AND m.lat BETWEEN e.ymin AND e.ymax
  )
GROUP BY
  lon_bin,
  lat_bin
