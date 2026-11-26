-- PUBLIC COMMENT: drifting longline fishing hours per 1 degree cell, month and flag group, for the maps of
-- US vs non-US longline grounds over time
--
-- From the effort grid table (sql/pihcmnm_effort_grid.sql: 0.1 degree cells, WCPFC only), aggregated to
-- 1 degree cells. flag_group: 'USA', 'foreign' or 'unknown' (no flag).
-- Cells: lower-left corner (lon1, lat1) in whole degrees. The 0.1 degree corners are rounded before FLOOR,
-- so a corner such as -150.0 stored as -150.0000000001 goes to the right cell.
-- Months in UTC (as GFW). Hours add up across rows.
--
-- Parameters: {bq_project}, {bq_dataset}, {effort_grid_table}
SELECT
  month,
  CAST(FLOOR(ROUND(lon_bin, 4)) AS INT64) AS lon1,
  CAST(FLOOR(ROUND(lat_bin, 4)) AS INT64) AS lat1,
  flag_group,
  SUM(fishing_hours) AS fishing_hours,
  SUM(hours) AS hours
FROM
  `{bq_project}.{bq_dataset}.{effort_grid_table}`
WHERE
  vessel_class = 'drifting_longlines'
GROUP BY
  month,
  lon1,
  lat1,
  flag_group
