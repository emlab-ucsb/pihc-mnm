-- FLEET SPEEDS (download fleet_speeds_us.csv): speed distribution of the whole US fleet, the reference for the
-- conservative estimate of the fishing inside closed areas (report Appendix D.1, Figure D.1)
--
-- Hours of every US position per vessel class, fishing / not fishing and 0.5-knot speed bin (15+ knots in the 15 bin),
-- January 2015 - September 2026. Positions with a speed, more than 0 and at most 12 hours (no long AIS gap), as in the
-- closed-area pings used for the same figure. Vessel class per vessel and year from {fleet_years_table}.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {fleet_years_table}, {fishing_score_threshold}
SELECT
  f.vessel_class,
  IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing,
  LEAST(FLOOR(p.speed_knots * 2) / 2, 15) AS speed_bin,
  SUM(p.hours) AS hours
FROM
  `{bq_project}.{bq_dataset}.{positions_table}` p
JOIN
  `{bq_project}.{bq_dataset}.{fleet_years_table}` f
  ON f.ssvid = p.ssvid AND f.year = EXTRACT(YEAR FROM p.timestamp)
WHERE
  p.flag = 'USA'
  AND p.speed_knots IS NOT NULL
  AND p.hours > 0
  AND p.hours <= 12
GROUP BY
  1, 2, 3
