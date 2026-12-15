-- V2 EFFORT GRID, 1 DEGREE x YEAR, ALL FLAGS (download effort_grid_1deg_year_fleets.csv.gz), from v2_positions
-- (layer 3; replaces pihcmnm_effort_grid + sql/report_effort_grid_1deg_year_fleets.sql)
--
-- Same rows and columns as sql/report_effort_grid_1deg_year_fleets.sql: fishing hours per year x 1 degree cell (lon1 /
-- lat1 = lower-left corner of the 0.1 degree cell, floored) x vessel class x flag group (USA / foreign / unknown), rows
-- with fishing only. The vessel class comes from v2_fleet_years.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {fleet_years_table}, {pixel_size},
-- {fishing_score_threshold}
SELECT
  EXTRACT(YEAR FROM p.timestamp) AS year,
  CAST(FLOOR(ROUND(FLOOR(ROUND(p.lon / {pixel_size}, 6)) * {pixel_size}, 6)) AS INT64) AS lon1,
  CAST(FLOOR(ROUND(FLOOR(ROUND(p.lat / {pixel_size}, 6)) * {pixel_size}, 6)) AS INT64) AS lat1,
  f.vessel_class,
  CASE
    WHEN p.flag = 'USA' THEN 'USA'
    WHEN p.flag IS NULL THEN 'unknown'
    ELSE 'foreign'
  END AS flag_group,
  SUM(IF(IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE), p.hours, 0)) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{positions_table}` p
JOIN
  `{bq_project}.{bq_dataset}.{fleet_years_table}` f
ON
  p.ssvid = f.ssvid
  AND EXTRACT(YEAR FROM p.timestamp) = f.year
GROUP BY
  year,
  lon1,
  lat1,
  vessel_class,
  flag_group
HAVING
  fishing_hours > 0
