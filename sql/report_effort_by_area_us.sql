-- REPORT: effort by area, US vessels only (download for the BigQuery report, pipeline 02)
--
-- All rows of the effort-by-area table (sql/pihcmnm_effort_by_area.sql) for US-flagged vessels: the
-- scope of the gfwr preliminary analysis (US drifting longliners and purse seiners).
-- Parameters: {bq_project}, {bq_dataset}, {effort_by_area_table}
SELECT
  *
FROM
  `{bq_project}.{bq_dataset}.{effort_by_area_table}`
WHERE
  flag = 'USA'
ORDER BY
  month,
  layer,
  area_id,
  ssvid
