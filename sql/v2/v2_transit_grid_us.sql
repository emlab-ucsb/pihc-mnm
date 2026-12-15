-- V2 TRANSIT GRID, US (download transit_grid_us.csv.gz): US non-fishing hours per 0.1 degree cell and year around each
-- monument unit (layer 3; replaces sql/report_transit_grid_us.sql)
--
-- Same rows and columns as sql/report_transit_grid_us.sql: US-flagged positions with nnet_score = 0 and
-- hours <= {gap_hours}, inside any trip with both ports in the named_anchorages view (v2_positions.trip_key_named not
-- NULL), within the map extent of any monument unit ({extents_sql}), per {pixel_size} degree cell (lower-left corner,
-- rounded as in pihcmnm_effort_grid) x year. vessels = distinct MMSIs in that row (not additive across rows).
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {gap_hours}, {transit_speed_knots}, {pixel_size},
-- {extents_sql}
WITH
  extents AS (
    SELECT * FROM UNNEST({extents_sql})
  )
SELECT
  EXTRACT(YEAR FROM timestamp) AS year,
  ROUND(FLOOR(ROUND(lon / {pixel_size}, 6)) * {pixel_size}, 6) AS lon_bin,
  ROUND(FLOOR(ROUND(lat / {pixel_size}, 6)) * {pixel_size}, 6) AS lat_bin,
  COUNT(*) AS pings,
  SUM(hours) AS hours,
  SUM(IF(speed_knots > {transit_speed_knots}, hours, 0)) AS hours_moving,
  COUNT(DISTINCT ssvid) AS vessels
FROM
  `{bq_project}.{bq_dataset}.{positions_table}` m
WHERE
  flag = 'USA'
  AND nnet_score = 0
  AND hours <= {gap_hours}
  AND trip_key_named IS NOT NULL
  AND EXISTS (
    SELECT 1 FROM extents e
    WHERE m.lon BETWEEN e.xmin AND e.xmax AND m.lat BETWEEN e.ymin AND e.ymax
  )
GROUP BY
  year,
  lon_bin,
  lat_bin
