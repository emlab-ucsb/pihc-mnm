-- V2 NZ LONGLINERS, US (download nz_longline_vessels_us.csv): US drifting longline fishing south of {lat_max} degrees,
-- per vessel and month (layer 3; replaces sql/report_nz_longline_vessels_us.sql)
--
-- Same rows and columns as sql/report_nz_longline_vessels_us.sql: US-flagged drifting longliners (vessel class of the
-- year, v2_fleet_years), nnet_score > {fishing_score_threshold}, lat < {lat_max}; fishing hours per ssvid and month.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {fleet_years_table}, {fishing_score_threshold}, {lat_max}
SELECT
  p.ssvid,
  DATE_TRUNC(DATE(p.timestamp), MONTH) AS month,
  SUM(p.hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{positions_table}` p
JOIN
  `{bq_project}.{bq_dataset}.{fleet_years_table}` f
ON
  p.ssvid = f.ssvid
  AND EXTRACT(YEAR FROM p.timestamp) = f.year
WHERE
  p.flag = 'USA'
  AND f.vessel_class = 'drifting_longlines'
  AND p.nnet_score > {fishing_score_threshold}
  AND p.lat < {lat_max}
GROUP BY
  ssvid,
  month
ORDER BY
  ssvid,
  month
