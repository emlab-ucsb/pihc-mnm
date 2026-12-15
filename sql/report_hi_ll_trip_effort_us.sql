-- REPORT: apparent fishing hours of the Hawaiʻi longline trips by area (report 1.3, Papahānaumokuākea)
--
-- The Hawaiʻi longline fleet is defined by its trips: US drifting longline trips that start and end at a Hawaiʻi
-- port (anchorage in the main Hawaiian Islands, 18-23 N, 161-154 W; Honolulu, Barbers Point, Hilo, Kahului, Lahaina, ...)
-- from the trips table (sql/pihcmnm_trips.sql). For each trip, its duration and distance, and its fishing hours in
-- the Papahānaumokuākea areas (2006 monument, 2016 expansion, 10/25/50 km buffer rings), the Hawaiʻi EEZ and the
-- region layer (US EEZs, high seas, other EEZs: adds up to the trip's fishing hours), from the trip effort by area
-- table (sql/pihcmnm_trip_effort_by_area.sql), summed over its area status and reopening splits. One row per trip x
-- area with fishing.
-- Parameters: {bq_project}, {bq_dataset}, {trips_table}, {trip_effort_table}
SELECT
  t.trip_id,
  t.ssvid,
  t.departure_time,
  t.departure_port,
  t.arrival_port,
  t.duration_hours,
  t.distance_km,
  e.layer,
  e.area_id,
  SUM(e.fishing_hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{trips_table}` t
JOIN
  `{bq_project}.{bq_dataset}.{trip_effort_table}` e
USING
  (trip_id)
WHERE
  t.flag = 'USA'
  AND t.vessel_class = 'drifting_longlines'
  AND t.departure_lat BETWEEN 18 AND 23 AND t.departure_lon BETWEEN -161 AND -154
  AND t.arrival_lat BETWEEN 18 AND 23 AND t.arrival_lon BETWEEN -161 AND -154
  AND (e.area_id LIKE 'PMNM-PM-%' OR e.area_id = 'EEZ-HI' OR e.layer = 'region')
  AND e.fishing_hours > 0
GROUP BY
  t.trip_id,
  t.ssvid,
  t.departure_time,
  t.departure_port,
  t.arrival_port,
  t.duration_hours,
  t.distance_km,
  e.layer,
  e.area_id
