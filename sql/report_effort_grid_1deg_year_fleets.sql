-- REPORT: fishing hours per year, 1 degree cell, vessel class and flag group, WCPFC Convention Area (pipeline 02)
-- From the effort grid table (sql/pihcmnm_effort_grid.sql, 0.1 degree cells: lon_bin / lat_bin lower-left corners),
-- aggregated to 1 degree cells (lon1 / lat1 = lower-left corner), for the fleet effort trends in the US fishing
-- grounds (cells where the US fleet of each gear fished). US vs foreign (non-US) vs unknown flag.
-- Parameters: bq_project, bq_dataset, effort_grid_table
SELECT
  EXTRACT(YEAR FROM month) AS year,
  CAST(FLOOR(lon_bin) AS INT64) AS lon1,
  CAST(FLOOR(lat_bin) AS INT64) AS lat1,
  vessel_class,
  flag_group,
  SUM(fishing_hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{effort_grid_table}`
WHERE
  fishing_hours > 0
GROUP BY
  year,
  lon1,
  lat1,
  vessel_class,
  flag_group
