-- V2 VESSEL GRID, US (download vessel_grid_us.csv): distinct US vessels with apparent fishing per 0.1 degree cell around
-- each monument unit, January 2015 - September 2026 (layer 3; replaces sql/report_vessel_grid_us.sql)
--
-- Same rows and columns as sql/report_vessel_grid_us.sql: US-flagged positions with nnet_score >
-- {fishing_score_threshold} within the map extent of any monument unit ({extents_sql}), per {pixel_size} degree cell,
-- all years together. vessels = distinct MMSIs with at least one fishing position in the cell.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {fishing_score_threshold}, {pixel_size}, {extents_sql}
WITH
  extents AS (
    SELECT * FROM UNNEST({extents_sql})
  )
SELECT
  ROUND(FLOOR(ROUND(lon / {pixel_size}, 6)) * {pixel_size}, 6) AS lon_bin,
  ROUND(FLOOR(ROUND(lat / {pixel_size}, 6)) * {pixel_size}, 6) AS lat_bin,
  COUNT(DISTINCT ssvid) AS vessels
FROM
  `{bq_project}.{bq_dataset}.{positions_table}` m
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
