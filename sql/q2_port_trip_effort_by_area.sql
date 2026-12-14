-- Q2 PORT TRIP EFFORT BY AREA: hours and fishing by analysis area for the trips of sql/q2_port_trips.sql
--
-- One row per trip x area x area status x reopening flag, the rows of the trip effort by area table
-- (sql/pihcmnm_trip_effort_by_area.sql) as they are, for the trips of sql/q2_port_trips.sql: arriving at or departing
-- from the port, and the trip before each arrival (same vessel: ssvid and GFW vessel_id, by arrival time).
-- Areas overlap across layers: only add up within one layer (the region layer adds up to the whole trip).
-- Trips without positions have no rows here.
--
-- Parameters: {bq_project}, {bq_dataset}, {trips_table}, {trip_effort_table}, {anchorages_table}, {port_label}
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
      arrival_anchorage_id IN (SELECT s2id FROM port_anchorages) AS is_port_arrival,
      departure_anchorage_id IN (SELECT s2id FROM port_anchorages) AS is_port_departure,
      LAG(trip_id) OVER (PARTITION BY ssvid, vessel_id ORDER BY arrival_time) AS prev_trip_id
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}`
  ),

  port_trips AS (
    SELECT trip_id FROM trips_seq WHERE is_port_arrival OR is_port_departure
    UNION DISTINCT
    SELECT prev_trip_id FROM trips_seq WHERE is_port_arrival AND prev_trip_id IS NOT NULL
  )

SELECT
  e.*
FROM
  `{bq_project}.{bq_dataset}.{trip_effort_table}` e
WHERE
  e.trip_id IN (SELECT trip_id FROM port_trips)
ORDER BY
  e.trip_id,
  e.layer,
  e.area_id
