-- REPORT: US drifting longline fishing on the high seas east of New Zealand (south of {lat_max} deg), per vessel
-- and month, for the appendix of chapter 1 (pipeline 02)
--
-- Same fishing positions as the effort grid (sql/pihcmnm_effort_grid.sql: US flag, nnet_score >
-- {fishing_score_threshold}), drifting longliners only, south of latitude {lat_max}. One row per vessel (ssvid) x
-- month: fishing hours. Vessel counts per month, year or the whole period are distinct ssvid in R.
-- Parameters: {bq_project}, {bq_dataset}, {ais_messages_table}, {fishing_score_threshold}, {lat_max}
SELECT
  ssvid,
  DATE_TRUNC(DATE(timestamp), MONTH) AS month,
  SUM(hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{ais_messages_table}`
WHERE
  flag = 'USA'
  AND vessel_class = 'drifting_longlines'
  AND nnet_score > {fishing_score_threshold}
  AND lat < {lat_max}
GROUP BY
  ssvid,
  month
ORDER BY
  ssvid,
  month
