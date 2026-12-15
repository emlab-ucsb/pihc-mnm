-- REPORT: US drifting longline trips by vessel and port pair (appendix of report 1.3, the Hawaiʻi fleet)
--
-- From the trips table (sql/pihcmnm_trips.sql): one row per vessel (ssvid) x departure port x arrival port, with
-- whether each port is in Hawaiʻi (anchorage in the main Hawaiian Islands: 18-23 N, 161-154 W), the number of trips, the
-- number with apparent fishing (inside the WCPFC Convention Area), their total duration and their apparent fishing
-- hours.
-- Parameters: {bq_project}, {bq_dataset}, {trips_table}
SELECT
  ssvid,
  departure_port,
  departure_iso3,
  arrival_port,
  arrival_iso3,
  departure_lat BETWEEN 18 AND 23 AND departure_lon BETWEEN -161 AND -154 AS departure_hawaii,
  arrival_lat BETWEEN 18 AND 23 AND arrival_lon BETWEEN -161 AND -154 AS arrival_hawaii,
  COUNT(*) AS trips,
  COUNTIF(fishing_hours > 0) AS trips_fishing,
  SUM(duration_hours) AS duration_hours,
  SUM(fishing_hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{trips_table}`
WHERE
  flag = 'USA'
  AND vessel_class = 'drifting_longlines'
GROUP BY
  ssvid,
  departure_port,
  departure_iso3,
  arrival_port,
  arrival_iso3,
  departure_hawaii,
  arrival_hawaii
