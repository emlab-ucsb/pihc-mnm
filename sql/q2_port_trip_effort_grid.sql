-- Q2 PORT TRIP EFFORT GRID: fishing hours per grid cell and month of the trips arriving at the port (Pago Pago), for maps
--
-- One row per trip x grid cell x month (UTC), fishing positions only, for the trips arriving at the port and the trip
-- before each arrival (the same trips as sql/q2_port_trips.sql that can hold an arrival's pre-arrival fishing; which
-- trip counts for which arrival is decided in R). Vessel, flag and gear come from the trips download (trip_id).
-- Positions: the AIS positions table, assigned to a trip as in the trips table (timestamp > departure and <= arrival,
-- and the shortest trip when one MMSI has overlapping trips, among all its trips), so no position counts twice.
-- Fishing as in the trip tables: nnet_score > {fishing_score_threshold}, hours of the position (gaps included), so the
-- cells of a trip add up to its fishing hours.
-- Grid: cells of {pixel_size} degree, lower-left corner (lon_bin, lat_bin), rounded as in sql/pihcmnm_effort_grid.sql.
--
-- Parameters: {bq_project}, {bq_dataset}, {trips_table}, {ais_messages_table}, {anchorages_table}, {port_label},
-- {pixel_size}, {fishing_score_threshold}
CREATE TEMP FUNCTION pixel_size() AS ({pixel_size});

WITH
  port_anchorages AS (
    SELECT
      s2id
    FROM
      `{anchorages_table}`
    WHERE
      label = '{port_label}'
  ),

  trips_seq AS (
    SELECT
      trip_id,
      ssvid,
      departure_time,
      arrival_time,
      duration_hours,
      arrival_anchorage_id IN (SELECT s2id FROM port_anchorages) AS is_port_arrival,
      LAG(trip_id) OVER (PARTITION BY ssvid, vessel_id ORDER BY arrival_time) AS prev_trip_id
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}`
  ),

  -- Trips arriving at the port, and the trip before each arrival
  port_trips AS (
    SELECT
      trip_id,
      ssvid
    FROM
      trips_seq
    WHERE
      is_port_arrival
      OR trip_id IN (SELECT prev_trip_id FROM trips_seq WHERE is_port_arrival AND prev_trip_id IS NOT NULL)
  ),

  -- All trips of those vessels (positions go to the shortest trip that contains them)
  vessel_trips AS (
    SELECT
      trip_id,
      ssvid,
      departure_time,
      arrival_time,
      duration_hours
    FROM
      trips_seq
    WHERE
      ssvid IN (SELECT DISTINCT ssvid FROM port_trips)
  ),

  fishing_positions AS (
    SELECT
      ssvid,
      timestamp,
      hours,
      ROUND(FLOOR(ROUND(lon / pixel_size(), 6)) * pixel_size(), 6) AS lon_bin,
      ROUND(FLOOR(ROUND(lat / pixel_size(), 6)) * pixel_size(), 6) AS lat_bin
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}`
    WHERE
      IFNULL(nnet_score > {fishing_score_threshold}, FALSE)
      AND ssvid IN (SELECT DISTINCT ssvid FROM port_trips)
  ),

  -- Each position in one trip: the shortest that contains it
  positions_trip AS (
    SELECT
      t.trip_id,
      p.*
    FROM
      fishing_positions p
    JOIN
      vessel_trips t
    ON
      p.ssvid = t.ssvid
      AND p.timestamp > t.departure_time
      AND p.timestamp <= t.arrival_time
    QUALIFY
      ROW_NUMBER() OVER (PARTITION BY p.ssvid, p.timestamp ORDER BY t.duration_hours, t.trip_id) = 1
  )

SELECT
  t.trip_id,
  FORMAT_TIMESTAMP('%Y-%m', t.timestamp) AS month,
  t.lon_bin,
  t.lat_bin,
  COUNT(*) AS fishing_pings,
  SUM(t.hours) AS fishing_hours
FROM
  positions_trip t
WHERE
  t.trip_id IN (SELECT trip_id FROM port_trips)
GROUP BY
  t.trip_id,
  month,
  t.lon_bin,
  t.lat_bin
ORDER BY
  t.trip_id,
  month,
  t.lon_bin,
  t.lat_bin
