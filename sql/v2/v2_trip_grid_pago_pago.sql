-- V2 PAGO PAGO TRIP GRID (download q2_pago_pago_trip_effort_grid.csv.gz): fishing hours per grid cell and month of the
-- trips arriving at the port and the trip before each arrival (layer 3; replaces sql/q2_port_trip_effort_grid.sql)
--
-- Same rows and columns as sql/q2_port_trip_effort_grid.sql: one row per trip x {pixel_size} degree cell (lower-left
-- corner, rounded as in pihcmnm_effort_grid) x month (UTC), fishing positions only (nnet_score >
-- {fishing_score_threshold}). Positions are matched to trips as in that query and the trips table (shortest trip, then
-- trip_id, among all the vessel's trips): v2_positions.trip_key. Trips: arriving at {port_label} (port of
-- named_anchorages_v20260302, as v2_trips_base.arrival_port_v2) or the trip before such an arrival (same ssvid and
-- vessel_id, by arrival time).
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {trips_table}, {trips_base_table}, {port_label},
-- {pixel_size}, {fishing_score_threshold}
WITH
  trips_seq AS (
    SELECT
      t.trip_id,
      b.arrival_port_v2 = '{port_label}' AS is_port_arrival,
      LAG(t.trip_id) OVER (PARTITION BY t.ssvid, t.vessel_id ORDER BY t.arrival_time) AS prev_trip_id
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}` t
    JOIN
      `{bq_project}.{bq_dataset}.{trips_base_table}` b
    USING (trip_id)
  ),

  port_trips AS (
    SELECT trip_id, FARM_FINGERPRINT(trip_id) AS trip_key
    FROM trips_seq
    WHERE IFNULL(is_port_arrival, FALSE)
      OR trip_id IN (SELECT prev_trip_id FROM trips_seq WHERE is_port_arrival AND prev_trip_id IS NOT NULL)
  )

SELECT
  t.trip_id,
  FORMAT_TIMESTAMP('%Y-%m', p.timestamp) AS month,
  ROUND(FLOOR(ROUND(p.lon / {pixel_size}, 6)) * {pixel_size}, 6) AS lon_bin,
  ROUND(FLOOR(ROUND(p.lat / {pixel_size}, 6)) * {pixel_size}, 6) AS lat_bin,
  COUNT(*) AS fishing_pings,
  SUM(p.hours) AS fishing_hours
FROM
  `{bq_project}.{bq_dataset}.{positions_table}` p
JOIN
  port_trips t
ON
  p.trip_key = t.trip_key
WHERE
  IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE)
GROUP BY
  t.trip_id,
  month,
  lon_bin,
  lat_bin
ORDER BY
  t.trip_id,
  month,
  lon_bin,
  lat_bin
