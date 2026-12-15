-- V2 BAND DAILY (download band_daily_2025.csv): daily US fishing hours per vessel inside the PIHMNM 50-200 nm band
-- (layer 3; replaces sql/report_band_daily.sql)
--
-- Same rows and columns as sql/report_band_daily.sql: US-flagged positions between {date_from} and {date_to} (UTC
-- dates) in a PIHMNM expansion area (v2_positions.monument_area_id), by vessel, area and UTC day.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {date_from}, {date_to}, {fishing_score_threshold}
SELECT
  ssvid,
  monument_area_id AS area_id,
  DATE(timestamp) AS date,
  SUM(IF(IFNULL(nnet_score > {fishing_score_threshold}, FALSE), hours, 0)) AS fishing_hours,
  SUM(hours) AS hours
FROM
  `{bq_project}.{bq_dataset}.{positions_table}`
WHERE
  DATE(timestamp) BETWEEN '{date_from}' AND '{date_to}'
  AND flag = 'USA'
  AND monument_area_id LIKE 'PIHMNM-%-expansion'
GROUP BY
  ssvid,
  area_id,
  date
ORDER BY
  area_id,
  date,
  ssvid
