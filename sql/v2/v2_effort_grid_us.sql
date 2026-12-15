-- V2 EFFORT GRID, US VESSELS (download effort_grid_us.csv.gz): US fishing hours per cell, from v2_positions (layer 3;
-- replaces pihcmnm_effort_grid + sql/report_effort_grid_us.sql)
--
-- Same rows, columns and order as sql/report_effort_grid_us.sql on sql/pihcmnm_effort_grid.sql: one row per 0.1 degree
-- cell (lower-left corner, rounded as in pihcmnm_effort_grid) x month x reopening-dates flag x vessel class x
-- monument area, with fishing hours, for US-flagged positions, rows with fishing only. The vessel class comes from
-- v2_fleet_years, the monument area from v2_positions.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {fleet_years_table}, {pixel_size},
-- {fishing_score_threshold}, {reopening_start_md}, {reopening_end_md}
SELECT
  DATE_TRUNC(DATE(p.timestamp), MONTH) AS month,
  FORMAT_DATE('%m-%d', DATE(p.timestamp, 'Pacific/Honolulu'))
    BETWEEN '{reopening_start_md}' AND '{reopening_end_md}' AS in_reopening_dates,
  ROUND(FLOOR(ROUND(p.lon / {pixel_size}, 6)) * {pixel_size}, 6) AS lon_bin,
  ROUND(FLOOR(ROUND(p.lat / {pixel_size}, 6)) * {pixel_size}, 6) AS lat_bin,
  f.vessel_class,
  p.monument_area_id,
  SUM(IF(IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE), p.hours, 0)) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{positions_table}` p
JOIN
  `{bq_project}.{bq_dataset}.{fleet_years_table}` f
ON
  p.ssvid = f.ssvid
  AND EXTRACT(YEAR FROM p.timestamp) = f.year
WHERE
  p.flag = 'USA'
GROUP BY
  month,
  in_reopening_dates,
  lon_bin,
  lat_bin,
  vessel_class,
  monument_area_id
HAVING
  fishing_hours > 0
ORDER BY
  month,
  lon_bin,
  lat_bin
