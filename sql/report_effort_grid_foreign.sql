-- REPORT: foreign fishing hours per grid cell and vessel class, 2015 - Sep 2026 (pipeline 02)
--
-- From the effort grid table (sql/pihcmnm_effort_grid.sql): vessels of any flag other than the US
-- (flag_group 'foreign'), cells with fishing, fishing hours summed over the whole period, for the
-- fleet-context map of non-US longliners and purse seiners.
-- Parameters: {bq_project}, {bq_dataset}, {effort_grid_table}
SELECT
  lon_bin,
  lat_bin,
  vessel_class,
  SUM(fishing_hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{effort_grid_table}`
WHERE
  flag_group = 'foreign'
  AND fishing_hours > 0
GROUP BY
  lon_bin,
  lat_bin,
  vessel_class
