-- REPORT: US fishing hours per grid cell (download for the BigQuery report maps, pipeline 02)
--
-- From the effort grid table (sql/pihcmnm_effort_grid.sql): US-flagged vessels, cells with fishing,
-- fishing hours summed over the other columns. Keeps month, the reopening-dates flag, vessel class and
-- monument area, which the maps need (periods, gears, "red" cells inside the monuments).
-- Parameters: {bq_project}, {bq_dataset}, {effort_grid_table}
SELECT
  month,
  in_reopening_dates,
  lon_bin,
  lat_bin,
  vessel_class,
  monument_area_id,
  SUM(fishing_hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{effort_grid_table}`
WHERE
  flag_group = 'USA'
  AND fishing_hours > 0
GROUP BY
  month,
  in_reopening_dates,
  lon_bin,
  lat_bin,
  vessel_class,
  monument_area_id
ORDER BY
  month,
  lon_bin,
  lat_bin
