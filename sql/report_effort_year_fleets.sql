-- REPORT: fishing hours per year, vessel class and flag group, WCPFC Convention Area (pipeline 02)
-- From the effort grid table (sql/pihcmnm_effort_grid.sql: drifting longliners and purse seiners of any flag
-- inside WCPFC), summed per year: US vs foreign (non-US) vs unknown flag, for the fleet effort trend figure.
-- Parameters: bq_project, bq_dataset, effort_grid_table
SELECT
  EXTRACT(YEAR FROM month) AS year,
  vessel_class,
  flag_group,
  SUM(fishing_hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{effort_grid_table}`
GROUP BY
  year,
  vessel_class,
  flag_group
ORDER BY
  year,
  vessel_class,
  flag_group
