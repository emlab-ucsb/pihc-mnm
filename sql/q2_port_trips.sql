-- Q2 PORT TRIPS: every trip of the fleet vessels that arrives at or departs from one port (Pago Pago)
--
-- One row per trip, from the trips table (sql/pihcmnm_trips.sql) as it is: no merging, chaining or other
-- classification here (done in R). Kept: trips arriving at the port, trips departing from it (so the stay in port
-- and the short port-to-port trips can be worked out downstream), and the trip before each arrival (so the fishing
-- of a trip that ended at another port shortly before can be linked to the arrival). Flags: is_port_arrival,
-- is_port_departure, is_prev_of_arrival.
--
-- Changes to the trips table columns:
--   - port names, iso3 and anchorage positions re-joined from named_anchorages_v20260302. The trips table used
--     the named_anchorages view, an older version that lacks ~300 anchorages of pipe v5 (their trips had no port)
--   - previous and next trip of the same vessel (same ssvid and GFW vessel_id, by arrival time): trip_id, ports,
--     departure / arrival times, duration and fishing hours
--
-- Parameters: {bq_project}, {bq_dataset}, {trips_table}, {anchorages_table}, {port_label}
WITH
  anchorages AS (
    SELECT
      s2id,
      label,
      iso3,
      lat,
      lon
    FROM
      `{anchorages_table}`
  ),

  -- All trips, with the port names of the current anchorage table
  trips AS (
    SELECT
      t.* REPLACE (
        dep.label AS departure_port,
        dep.iso3 AS departure_iso3,
        dep.lat AS departure_lat,
        dep.lon AS departure_lon,
        arr.label AS arrival_port,
        arr.iso3 AS arrival_iso3,
        arr.lat AS arrival_lat,
        arr.lon AS arrival_lon
      )
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}` t
    LEFT JOIN
      anchorages dep
    ON
      t.departure_anchorage_id = dep.s2id
    LEFT JOIN
      anchorages arr
    ON
      t.arrival_anchorage_id = arr.s2id
  ),

  -- Previous and next trip of the same vessel
  trips_seq AS (
    SELECT
      *,
      LAG(trip_id) OVER w AS prev_trip_id,
      LAG(departure_port) OVER w AS prev_departure_port,
      LAG(departure_time) OVER w AS prev_departure_time,
      LAG(arrival_port) OVER w AS prev_arrival_port,
      LAG(arrival_time) OVER w AS prev_arrival_time,
      LAG(duration_hours) OVER w AS prev_duration_hours,
      LAG(fishing_hours) OVER w AS prev_fishing_hours,
      LEAD(trip_id) OVER w AS next_trip_id,
      LEAD(departure_time) OVER w AS next_departure_time,
      LEAD(arrival_port) OVER w AS next_arrival_port,
      LEAD(arrival_time) OVER w AS next_arrival_time,
      LEAD(duration_hours) OVER w AS next_duration_hours,
      LEAD(fishing_hours) OVER w AS next_fishing_hours
    FROM
      trips
    WINDOW
      w AS (PARTITION BY ssvid, vessel_id ORDER BY arrival_time)
  )

SELECT
  *,
  IFNULL(arrival_port = '{port_label}', FALSE) AS is_port_arrival,
  IFNULL(departure_port = '{port_label}', FALSE) AS is_port_departure,
  trip_id IN (SELECT prev_trip_id FROM trips_seq WHERE arrival_port = '{port_label}' AND prev_trip_id IS NOT NULL)
    AS is_prev_of_arrival
FROM
  trips_seq
WHERE
  arrival_port = '{port_label}'
  OR departure_port = '{port_label}'
  OR trip_id IN (SELECT prev_trip_id FROM trips_seq WHERE arrival_port = '{port_label}' AND prev_trip_id IS NOT NULL)
ORDER BY
  ssvid,
  arrival_time
